import { ImportedScore } from '../model/Score';
import { ScaleRangeAssessment } from '../model/VocalRange';
import { practiceRange } from '../model/Transposition';
import { CountIn, publishTake } from '../audio/LiveTake';
import { GameStats, LiveJudge } from '../audio/LiveJudge';
import { LiveBacking } from '../audio/LiveBacking';
import { gradeFlash } from '../audio/BeatGuide';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { gameEntry } from '../model/PracticeHistory';
import type { MeasuredRange } from '../model/VocalRange';
import { practiceHistory } from '../model/HistoryStore';
import { practiceClock } from '../audio/PracticeAudio';
import { noteName } from '../audio/PitchResult';
import { LivePitchCapture, LivePitchFrame } from '../audio/LivePitchCapture';
import {
  createScaleNotes, PitchGameFrame, PitchGamePoint, SCALE_DURATION_MS, scoreNotes, scaleFrame, scaleTargetAt
} from '../audio/PitchGameScore';
import { PitchGameTrack, PitchTrackFrame, TRACK_HISTORY_MS } from '../components/PitchGameTrack';

const BACKGROUND = '#0B1020';
const PRIMARY = '#F3F7FF';
const SECONDARY = '#ADBCD5';
const CYAN = '#38D9E6';
const PURPLE = '#C084FC';
const GREEN = '#4ADE80';
const ORANGE = '#FB923C';

interface GameParams {
  scoreJson?: string;
}
enum PracticeState {
  Ready,
  Starting,
  Playing,
  Paused,
  Finished
}

@Component
struct PitchGameStat {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop color: string = PRIMARY;

  build() {
    Column({ space: 4 }) {
      Text(this.label).fontSize(12).fontColor(SECONDARY)
      Text(this.value).fontSize(22).fontWeight(FontWeight.Bold).fontColor(this.color).maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }
}

@Entry
@Component
struct SingingGamePage {
  private notes = createScaleNotes();
  private judge = new LiveJudge(this.notes);
  @State private stats: GameStats = this.judge.advance(0);
  private capture = new LivePitchCapture();
  private backing = new LiveBacking();
  @State private sound: boolean = true;
  @State private backingMode: string = '自动伴奏';
  @State private returning: boolean = false;
  private flashStart: number = -1;
  private flashPitch: number = 0;
  private points: PitchGamePoint[] = [];
  private latest?: LivePitchFrame;
  @State private frame: PitchGameFrame = scaleFrame(0, this.notes);
  @State private track: PitchTrackFrame = { timeMs: 0, points: [] };
  @State private state: PracticeState = PracticeState.Ready;
  @State private message: string = '点击开始，倒数结束后跟着判定线唱。';
  @State private countdown: number = 0;
  private cue: CountIn = new CountIn(80);
  private timer: number = -1;
  private startupTimeout: number = -1;
  private clockStartMs: number = -1;
  private positionAtStartMs: number = 0;
  private requestId: number = 0;
  private visible: boolean = false;
  private openingCapture: boolean = false;

  private durationMs: number = SCALE_DURATION_MS;
  private imported?: ImportedScore;
  private assessment?: ScaleRangeAssessment;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as GameParams | undefined;
    if (params?.scoreJson) {
      const score = JSON.parse(params.scoreJson) as ImportedScore;
      this.imported = score;
      this.notes = scoreNotes(score);
      this.judge = new LiveJudge(this.notes);
      this.durationMs = score.duration * 1000;
      this.frame = scaleFrame(0, this.notes);
      this.track = { timeMs: 0, points: [], bpm: score.bpm };
    }
  }

  private settle(next: GameStats, timeMs: number): void {
    if (next.count > this.stats.count) {
      this.flashStart = timeMs;
      this.flashPitch = this.notes[next.count - 1].midiPitch;
      this.stats = next;
    }
  }

  private async archiveScale(measured?: MeasuredRange): Promise<void> {
    const request = this.requestId;
    try {
      const entry = gameEntry(util.generateRandomUUID(), Date.now(), this.stats,
        this.judge.history(), measured, this.durationMs);
      if (entry) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await practiceHistory.save(context, entry);
      }
    } catch (_) {
      if (this.visible && request === this.requestId) {
        this.message += ' · 历史保存失败';
      }
    }
  }

  private complete(): void {
    this.settle(this.judge.advance(this.durationMs), this.durationMs);
    this.stopInput();
    this.state = PracticeState.Finished;
    this.returning = this.imported !== undefined;
    this.message = '练习完成 · 最长连击 ' + this.stats.best + ' · 共 ' + this.stats.count + ' 个音';
    if (this.assessment && !this.imported && this.visible) {
      const measured = this.assessment.result();
      this.assessment = undefined;
      practiceRange.update(measured);
      this.message += measured ? ' · 实测 ' + noteName(measured.lowMidi) + '–' + noteName(measured.highMidi) :
        ' · 稳定音不足，未更新音域';
      this.archiveScale(measured);
    }
    // Freeze the playhead, release both audio devices and let the last grade fade.
    const finished = practiceClock();
    this.timer = setInterval(() => {
      const strength = gradeFlash(this.durationMs + practiceClock() - finished, this.flashStart, this.stats.grade);
      this.track = { timeMs: this.durationMs, points: this.points.slice(), bpm: this.imported?.bpm ?? 80,
        grade: this.stats.grade, hitMidi: this.flashPitch, strength: strength };
      if (strength === 0) {
        clearInterval(this.timer);
        this.timer = -1;
        this.returnReport();
      }
    }, 33);
  }

  private returnReport(): void {
    if (this.returning && this.visible && this.state === PracticeState.Finished) {
      this.returning = false;
      publishTake(this.capture.take.finish(this.durationMs), this.stats);
      this.getUIContext().getRouter().back();
    }
  }

  onPageShow(): void {
    this.visible = true;
    if (this.timer === -1) {
      this.returnReport();
    }
  }

  onPageHide(): void {
    this.visible = false;
    // A system permission prompt can hide the page before capture starts.
    if (this.state !== PracticeState.Starting || this.openingCapture) {
      this.pause();
    }
  }

  aboutToDisappear(): void {
    this.stopInput();
  }

  private stopInput(): void {
    this.backing.stop();
    this.countdown = 0;
    ++this.requestId;
    this.openingCapture = false;
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    this.clearStartupTimeout();
    this.capture.stop().catch((error: Error) => {
      console.error(`[LivePitch] release error: ${error.message}`);
    });
  }

  private clearStartupTimeout(): void {
    if (this.startupTimeout !== -1) {
      clearTimeout(this.startupTimeout);
      this.startupTimeout = -1;
    }
  }

  private updateFrame(): void {
    const now = practiceClock();
    if (now < this.clockStartMs) {
      this.countdown = this.cue.remaining(now);
      return;
    }
    if (this.countdown > 0) {
      this.countdown = 0;
      this.message = '跟着判定线唱，紫色轨迹显示你的音高。';
    }
    const timeMs = Math.min(this.durationMs, this.positionAtStartMs + now - this.clockStartMs);
    this.settle(this.judge.advance(timeMs - 120), timeMs);
    this.frame = scaleFrame(timeMs, this.notes);
    this.points = this.points.filter((point: PitchGamePoint): boolean => point.timeMs >= timeMs - TRACK_HISTORY_MS);
    const sample = this.latest && now - this.latest.timestampMs < 120 ? this.latest : undefined;
    const sampleTargetMidi = sample ?
      scaleTargetAt(this.positionAtStartMs + sample.timestampMs - this.clockStartMs, this.notes) : 0;
    this.track = { timeMs: timeMs, points: this.points.slice(), sample: sample, sampleTargetMidi: sampleTargetMidi,
      bpm: this.imported?.bpm ?? 80, playing: true, grade: this.stats.grade, hitMidi: this.flashPitch,
      strength: gradeFlash(timeMs, this.flashStart, this.stats.grade) };
    if (timeMs === this.durationMs) {
      this.complete();
    }
  }

  private acceptPitch(sample: LivePitchFrame): void {
    const timeMs = this.positionAtStartMs + sample.timestampMs - this.clockStartMs;
    if (timeMs < this.positionAtStartMs || timeMs > this.durationMs) {
      return;
    }
    this.latest = sample;
    this.assessment?.add(timeMs, sample.midiPitch, sample.confidence, sample.voiced);
    const settled = this.judge.add(timeMs, sample.voiced ? sample.midiPitch : 0);
    this.settle(settled, Math.max(timeMs, this.frame.timeMs));
    this.points.push({ timeMs: timeMs, midiPitch: sample.voiced ? sample.midiPitch : 0 });
    if (this.points.length > 40) {
      this.points.shift();
    }
  }

  private async start(positionMs: number): Promise<void> {
    this.stopInput();
    this.capture.take.beginSegment(positionMs);
    this.positionAtStartMs = positionMs;
    this.flashStart = -1;
    this.clockStartMs = -1;
    this.latest = undefined;
    if (positionMs === 0) {
      this.assessment = this.imported ? undefined : new ScaleRangeAssessment();
      this.points = [];
      this.judge = new LiveJudge(this.notes);
      this.stats = this.judge.advance(0);
    } else {
      this.assessment?.resume();
    }
    this.frame = scaleFrame(positionMs, this.notes);
    this.track = { timeMs: positionMs, points: this.points.slice(), bpm: this.imported?.bpm ?? 80 };
    this.state = PracticeState.Starting;
    this.message = '正在检查麦克风权限…';
    const requestId = this.requestId;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const permission = await abilityAccessCtrl.createAtManager()
        .requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
      if (requestId !== this.requestId) {
        return;
      }
      if (permission.authResults[0] !== 0) {
        this.pause('请在系统设置中允许「声声慢」使用麦克风。');
        return;
      }
      if (!this.visible) {
        this.pause('请回到跟唱页后再开始。');
        return;
      }
      this.openingCapture = true;
      const bpm = this.imported?.bpm ?? 80;
      this.cue = new CountIn(bpm);
      if (this.sound) {
        this.message = '正在准备伴奏…';
        this.startupTimeout = setTimeout(() => {
          this.sound = false;
          this.pause('伴奏启动超时，已切换为视觉节拍。请重新开始或继续。');
        }, 4000);
        await this.backing.start(this.notes, bpm, this.durationMs, (mode: string) => {
          if (requestId === this.requestId) {
            this.backingMode = mode;
          }
        });
        if (requestId !== this.requestId) {
          return;
        }
        this.clearStartupTimeout();
      }
      this.message = '正在启动麦克风…';
      this.startupTimeout = setTimeout(() => this.pause('没有收到麦克风数据，请检查录音设备。'), 3000);
      await this.capture.start((sample: LivePitchFrame) => {
        if (requestId === this.requestId) {
          this.acceptPitch(sample);
        }
      }, () => this.pause('麦克风采集已中断，点继续可重新连接。'), this.cue, (startMs: number) => {
        if (requestId !== this.requestId) {
          return;
        }
        this.clearStartupTimeout();
        this.clockStartMs = startMs;
        this.backing.arm(startMs, positionMs);
        this.state = PracticeState.Playing;
        this.message = '准备开唱 · 倒数期间不计分';
        this.countdown = 3;
        this.timer = setInterval(() => this.updateFrame(), 33);
      });
    } catch (error) {
      if (requestId === this.requestId) {
        console.error(`[LivePitch] start error: ${(error as Error).message}`);
        this.pause('无法启动麦克风，请检查权限或关闭正在录音的应用。');
      }
    }
  }

  private pause(message: string = '练习已暂停。'): void {
    if (this.state !== PracticeState.Playing && this.state !== PracticeState.Starting) {
      return;
    }
    if (this.state === PracticeState.Playing && this.clockStartMs >= 0) {
      this.updateFrame();
      if (this.frame.timeMs >= this.durationMs) {
        return;
      }
    }
    this.stopInput();
    this.latest = undefined;
    if (this.frame.timeMs < this.durationMs) {
      this.points.push({ timeMs: this.frame.timeMs, midiPitch: 0 });
      this.track = { timeMs: this.frame.timeMs, points: this.points.slice(), bpm: this.imported?.bpm ?? 80 };
      this.state = this.frame.timeMs > 0 ? PracticeState.Paused : PracticeState.Ready;
      this.message = message;
    }
  }

  private togglePractice(): void {
    if (this.state === PracticeState.Playing) {
      this.pause();
    } else if (this.state !== PracticeState.Starting) {
      this.start(this.state === PracticeState.Paused ? this.frame.timeMs : 0);
    }
  }

  private buttonLabel(): string {
    if (this.returning) {
      return '生成报告';
    }
    if (this.state === PracticeState.Playing) {
      return '暂停';
    }
    if (this.state === PracticeState.Paused) {
      return '继续';
    }
    if (this.state === PracticeState.Starting) {
      return '正在启动';
    }
    return this.state === PracticeState.Finished ? '再次跟唱' : '开始跟唱';
  }

  private leave(): void {
    this.stopInput();
    this.getUIContext().getRouter().back();
  }

  private pitchLabel(midi: number): string {
    return midi > 0 ? noteName(midi) : '—';
  }

  private cents(targetMidi: number, sample?: LivePitchFrame): number {
    return targetMidi > 0 && sample?.voiced ? Math.round(100 * (sample.midiPitch - targetMidi)) : 0;
  }

  private differenceLabel(targetMidi: number, sample?: LivePitchFrame): string {
    if (targetMidi <= 0 || !sample?.voiced) {
      return '—';
    }
    const cents = this.cents(targetMidi, sample);
    return (cents > 0 ? '+' : '') + cents + ' ¢';
  }

  private differenceColor(targetMidi: number, sample?: LivePitchFrame): string {
    if (targetMidi <= 0 || !sample?.voiced) {
      return SECONDARY;
    }
    return Math.abs(this.cents(targetMidi, sample)) <= 25 ? GREEN : ORANGE;
  }

  build() {
    Scroll() {
      Column({ space: 13 }) {
        Row({ space: 12 }) {
          Button('返回')
            .height(44)
            .fontSize(14)
            .fontColor(PRIMARY)
            .backgroundColor('#1A2540')
            .onClick(() => this.leave())
          Column({ space: 3 }) {
            Text(this.imported?.title ?? 'C 大调音阶').maxLines(1).fontSize(22).fontWeight(FontWeight.Bold).fontColor(PRIMARY)
            Text((this.imported?.bpm ?? 80) + ' BPM · 跟拍练唱').fontSize(12).fontColor(SECONDARY)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Button(this.sound ? this.backingMode : '仅视觉节拍')
            .fontSize(12).fontColor(CYAN).height(36).backgroundColor('#1A2540')
            .accessibilityText(this.sound ? '关闭伴奏' : '开启伴奏')
            .enabled(this.state !== PracticeState.Starting && this.state !== PracticeState.Playing)
            .onClick(() => {
              this.sound = !this.sound;
              this.backingMode = '自动伴奏';
            })
        }
        .width('100%')

        Text(this.message)
          .fontSize(13)
          .fontColor(SECONDARY)
          .width('100%')

        Row() {
          PitchGameStat({ label: '跟唱积分', value: this.stats.points.toString(), color: PRIMARY })
          PitchGameStat({ label: '逐音判定', value: this.stats.grade, color: this.stats.grade === 'Miss' ? ORANGE : GREEN })
          PitchGameStat({ label: 'Combo', value: this.stats.combo.toString(), color: CYAN })
        }
        .width('100%')
        .padding({ top: 10, bottom: 10 })
        .backgroundColor('#141E34')
        .borderRadius(14)

        Column({ space: 7 }) {
          Stack() {
            PitchGameTrack({ frame: this.track, notes: this.notes })
            if (this.countdown > 0) {
              Text(this.countdown.toString()).fontSize(44).fontWeight(FontWeight.Bold)
                .fontColor(CYAN).textAlign(TextAlign.Center).width(88).height(88)
                .borderRadius(44).backgroundColor('#ED141E34')
                .border({ width: 2, color: CYAN })
            }
          }.width('100%')
          Row({ space: 15 }) {
            Text('● 参考音符').fontSize(12).fontColor(CYAN)
            Text('● 麦克风音高').fontSize(12).fontColor(PURPLE)
            Text(this.track.sample?.voiced ? this.track.sample.frequencyHz.toFixed(0) + ' Hz · ' +
              Math.round(this.track.sample.confidence * 100) + '%' :
              (this.countdown > 0 ? '准备中' : this.state === PracticeState.Playing ? '未检出' : '待采集'))
              .fontSize(12).fontColor(SECONDARY)
          }
          .width('100%')
        }

        Row() {
          PitchGameStat({ label: '目标音高', value: this.pitchLabel(this.frame.targetMidi), color: CYAN })
          PitchGameStat({ label: '我的音高', value: this.pitchLabel(this.track.sample?.midiPitch ?? 0), color: PURPLE })
          PitchGameStat({
            label: '音高偏差',
            value: this.differenceLabel(this.track.sampleTargetMidi ?? 0, this.track.sample),
            color: this.differenceColor(this.track.sampleTargetMidi ?? 0, this.track.sample)
          })
        }
        .width('100%')
        .padding({ top: 9, bottom: 9 })
        .backgroundColor('#141E34')
        .borderRadius(14)

        Column({ space: 3 }) {
          Text(this.frame.currentLyric).fontSize(22).fontWeight(FontWeight.Medium).fontColor(CYAN)
          Text(this.frame.nextLyric ? '下一音  ' + this.frame.nextLyric : '没有下一音')
            .fontSize(13)
            .fontColor(SECONDARY)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)

        Column({ space: 8 }) {
          Row() {
            Text((this.frame.timeMs / 1000).toFixed(1) + ' 秒').fontSize(12).fontColor(SECONDARY)
            Blank()
            Text((this.durationMs / 1000).toFixed(1) + ' 秒').fontSize(12).fontColor(SECONDARY)
          }
          .width('100%')
          Progress({ value: this.frame.timeMs, total: this.durationMs, type: ProgressType.Linear })
            .width('100%')
            .color(CYAN)
            .backgroundColor('#23314A')
            .style({ strokeWidth: 5 })
          Row({ space: 8 }) {
            Button(this.buttonLabel())
              .layoutWeight(1)
              .height(44)
              .fontSize(13)
              .fontColor(BACKGROUND)
              .backgroundColor(CYAN)
              .enabled(this.state !== PracticeState.Starting && !this.returning)
              .onClick(() => this.togglePractice())
            Button('重新开始')
              .layoutWeight(1)
              .height(44)
              .fontSize(13)
              .fontColor(PRIMARY)
              .backgroundColor('#1A2540')
              .enabled(this.state !== PracticeState.Starting && !this.returning)
              .onClick(() => this.start(0))
            Button('退出练习')
              .layoutWeight(1)
              .height(44)
              .fontSize(13)
              .fontColor(PRIMARY)
              .backgroundColor('#1A2540')
              .onClick(() => this.leave())
          }
          .width('100%')
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 640 })
      .padding({ top: 14, bottom: 20, left: 16, right: 16 })
    }
    .align(Alignment.Top)
    .width('100%')
    .height('100%')
    .backgroundColor(BACKGROUND)
  }
}
