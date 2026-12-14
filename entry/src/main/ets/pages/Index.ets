import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { BEAT_MS, COUNT_IN_AUDIO, COUNT_IN_BEATS, DEMO_AUDIO, PracticeAudio, PracticeTake,
  RecordingQualityError, practiceClock } from '../audio/PracticeAudio';
import { PitchResult, ScaleNote, noteName, readPitch } from '../audio/PitchResult';
import { PitchChart } from '../components/PitchChart';
import { CoachCard } from '../components/CoachCard';
import { buildCoachFeedback } from '../audio/CoachFeedback';
import { scaleEntry } from '../model/PracticeHistory';
import { practiceHistory } from '../model/HistoryStore';

const MAX_RECORDING_MS = 60000;

@Entry
@Component
struct Index {
  @State private mode: string = 'idle';
  @State private busy: boolean = false;
  @State private hasRecording: boolean = false;
  @State private importedPath: string = '';
  @State private elapsedMs: number = 0;
  @State private message: string = '先听示范，准备好后按「开始录音」。';
  @State private beat: number = 0;
  @State private beatPulse: boolean = false;
  @State private pitch: PitchResult | undefined = undefined;
  @State private pitchSource: string = '';
  private audio: PracticeAudio = new PracticeAudio();
  private latestTake?: PracticeTake;
  private startedAt: number = 0;
  private downbeatAt: number = 0;
  private timer: number = -1;
  private visible: boolean = false;
  private cancelCountIn?: () => void;
  private playbackEndMessage: string = '';

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    try {
      this.latestTake = this.audio.latestTake(this.context());
      this.hasRecording = this.latestTake !== undefined;
    } catch (error) {
      console.warn(`Could not check for a previous recording: ${(error as Error).message}`);
    }
  }

  onPageShow(): void {
    this.visible = true;
  }

  onPageHide(): void {
    this.visible = false;
    if (this.mode === 'count-in') {
      this.cancelCountIn?.();
    } else if (this.mode === 'recording') {
      this.finishRecording();
    } else if (this.mode === 'playing') {
      this.finishPlayback('已停止播放。');
    }
  }

  private async startRecording(): Promise<void> {
    if (this.busy || this.mode !== 'idle') {
      return;
    }
    this.busy = true;
    this.message = '正在检查麦克风权限…';
    try {
      const context = this.context();
      const result = await abilityAccessCtrl.createAtManager()
        .requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
      if (result.authResults[0] !== 0) {
        this.message = '请在系统设置中允许「声声慢」使用麦克风。';
        return;
      }
      if (!this.visible) {
        this.message = '请回到练习页，再点一次开始录音。';
        return;
      }

      this.message = '正在准备麦克风…';
      await this.audio.prepareRecording(context);
      if (!this.visible) {
        await this.audio.discardRecording();
        this.message = '录音准备已取消。';
        return;
      }
      const plannedDownbeat = await this.playCountIn(context);
      if (plannedDownbeat === undefined || !this.visible) {
        await this.audio.discardRecording();
        this.message = '预备拍已取消。';
        return;
      }

      this.startedAt = await this.audio.startPreparedRecording();
      if (!this.visible) {
        await this.audio.discardRecording();
        this.message = '录音准备已取消。';
        return;
      }
      // Wait for the displayed first beat if the recorder needed longer to start.
      this.downbeatAt = Math.max(plannedDownbeat, this.startedAt + 80);
      this.elapsedMs = 0;
      this.mode = 'recording';
      this.message = '看屏幕拍点，从第 1 拍开始唱。';
      let lastPeakAt = this.startedAt;
      this.timer = setInterval(() => {
        const now = practiceClock();
        this.elapsedMs = now - this.startedAt;
        this.showBeat(now - this.downbeatAt);
        if (this.elapsedMs >= MAX_RECORDING_MS) {
          this.finishRecording();
        } else if (now - lastPeakAt >= 200) {
          lastPeakAt = now;
          this.audio.samplePeak();
        }
      }, 40);
    } catch (error) {
      this.report('录音启动失败，请检查麦克风和音频输出后重试。', error as Error);
      try {
        await this.audio.discardRecording();
      } catch (cleanupError) {
        console.warn(`Could not clean up recording: ${(cleanupError as Error).message}`);
      }
    } finally {
      if (this.mode !== 'recording') {
        this.mode = 'idle';
      }
      this.busy = false;
    }
  }

  private showBeat(elapsed: number): void {
    this.beat = elapsed < 0 ? 0 : Math.floor(elapsed / BEAT_MS) % COUNT_IN_BEATS + 1;
    this.beatPulse = elapsed >= 0 && elapsed % BEAT_MS < 150;
  }

  private async playCountIn(context: common.UIAbilityContext): Promise<number | undefined> {
    this.mode = 'count-in';
    this.message = '预备四拍，录音开始后跟着第 1 拍唱。';
    this.beat = 0;
    let complete: (finished: boolean) => void = () => {};
    const ended = new Promise<boolean>((resolve) => {
      complete = resolve;
    });
    this.cancelCountIn = () => complete(false);
    let tick = -1;
    let timeout = -1;
    try {
      const started = await this.audio.playAsset(context, COUNT_IN_AUDIO, complete);
      this.showBeat(0);
      tick = setInterval(() => this.showBeat(practiceClock() - started), 40);
      timeout = setTimeout(() => complete(false), COUNT_IN_BEATS * BEAT_MS + 1000);
      if (await ended) {
        return started + COUNT_IN_BEATS * BEAT_MS;
      }
      return undefined;
    } finally {
      clearTimeout(timeout);
      clearInterval(tick);
      this.cancelCountIn = undefined;
      this.showBeat(-1);
      await this.audio.stopPlayback();
    }
  }

  private async finishRecording(): Promise<void> {
    if (this.busy || this.mode !== 'recording') {
      return;
    }
    this.busy = true;
    clearInterval(this.timer);
    this.timer = -1;
    this.elapsedMs = practiceClock() - this.startedAt;
    this.showBeat(-1);
    try {
      this.latestTake = await this.audio.finishRecording(this.context(), this.elapsedMs,
        this.downbeatAt - this.startedAt, this.latestTake);
      this.hasRecording = true;
      if (this.pitchSource === '我的录音') {
        this.pitch = undefined;
      }
      this.message = '录音已保存，可以回放或重录。';
    } catch (error) {
      this.report('录音未保存，请重试。', error as Error);
    } finally {
      this.mode = 'idle';
      this.busy = false;
    }
  }

  private async importAudio(): Promise<void> {
    if (this.busy || this.mode !== 'idle') {
      return;
    }
    this.busy = true;
    try {
      const path = await this.audio.pickAudio(this.context());
      if (path) {
        this.importedPath = path;
        if (this.pitchSource === '测试音频') {
          this.pitch = undefined;
        }
        this.message = '已选中测试音频，可以播放检查。';
      }
    } catch (error) {
      this.report('选择音频失败，请重试。', error as Error);
    } finally {
      this.busy = false;
    }
  }

  private async playAudio(path: string, demo: boolean = false): Promise<void> {
    if (!path || this.busy || this.mode !== 'idle') {
      return;
    }
    this.busy = true;
    this.playbackEndMessage = '';
    try {
      const onEnd = (completed: boolean): void => {
        const message = completed ? '播放结束。' : '无法播放这段音频。';
        if (this.busy) {
          this.playbackEndMessage = message;
        } else {
          this.finishPlayback(message);
        }
      };
      if (demo) {
        await this.audio.playAsset(this.context(), path, onEnd);
      } else {
        await this.audio.play(path, onEnd);
      }
      this.mode = 'playing';
      this.message = demo ? '正在播放 80 BPM 的 C 大调示范。' : '正在播放。';
    } catch (error) {
      this.report('无法播放这段音频，请检查文件。', error as Error);
    } finally {
      this.busy = false;
    }
    if (this.playbackEndMessage || !this.visible) {
      await this.finishPlayback(this.playbackEndMessage || '已停止播放。');
    }
  }

  private async analyzePitch(path: string, source: string, firstBeat?: number): Promise<void> {
    if (!path || this.busy || this.mode !== 'idle') {
      return;
    }
    this.busy = true;
    this.pitch = undefined;
    this.pitchSource = source;
    this.message = '正在分析音高和起音…';
    try {
      const context = this.context();
      const pitch = await readPitch(path, firstBeat);
      this.pitch = pitch;
      this.message = this.pitch.points.length === 0 ? '未检测到有效音高，请检查录音。' : '音高曲线已生成。';
      if (source === '我的录音' && this.latestTake && path === this.latestTake.path) {
        try {
          const entry = scaleEntry(this.latestTake.id, pitch, buildCoachFeedback(pitch));
          if (entry) {
            await practiceHistory.save(context, entry);
          }
        } catch (_) {
          this.message = '音高曲线已生成，本次记录未能保存到练习历史。';
        }
      }
    } catch (error) {
      const issue = error as Error;
      this.report(issue.message === 'AUDIO_TOO_LONG' ? '请选择约 60 秒以内的音频。' :
        '无法分析音频，请检查文件格式。', issue);
    } finally {
      this.busy = false;
    }
  }

  private noteDetail(note: ScaleNote): string {
    if (note.actual === undefined || note.hz === undefined || note.cents === undefined) {
      return '未匹配到音符';
    }
    const delta = Math.round((note.actual - note.expected) * 1000);
    const cents = Math.round(note.cents);
    const pitch = cents === 0 ? '音高一致' : (cents > 0 ? '偏高 ' : '偏低 ') + Math.abs(cents) + ' 音分';
    const rhythm = delta === 0 ? '对齐' : (delta > 0 ? '晚 ' : '早 ') + Math.abs(delta) + ' ms';
    return `${note.hz.toFixed(1)} Hz · ${pitch} · ${rhythm}`;
  }

  private async finishPlayback(message: string): Promise<void> {
    if (this.busy || this.mode !== 'playing') {
      return;
    }
    this.busy = true;
    try {
      await this.audio.stopPlayback();
      this.message = message;
    } catch (error) {
      this.report('播放器关闭失败，请重试。', error as Error);
    } finally {
      this.mode = 'idle';
      this.busy = false;
    }
  }

  private report(fallback: string, error: Error): void {
    console.error(`Practice audio: ${error.message}`);
    this.message = error instanceof RecordingQualityError ? error.message : fallback;
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 12 }) {
          Button('‹ 返回').height(40).fontSize(15).fontColor('#4D2C79').backgroundColor('#EDE3F9')
            .onClick(() => this.getUIContext().getRouter().back())
          Text('音阶训练').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#241938')
        }.width('100%')

        Button('游戏化跟唱 · 实时音准')
          .width('100%')
          .height(48).backgroundColor('#563384')
          .enabled(!this.busy && this.mode === 'idle')
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/SingingGamePage' }).catch((error: Error) => {
              this.report('无法打开跟唱页面。', error);
            });
          })

        Column({ space: 12 }) {
          Text('C 大调音阶 · 80 BPM')
            .fontSize(16)
            .fontColor('#405951')
          Text('1  2  3  4  5  6  7  1̇')
            .fontSize(26)
            .fontWeight(FontWeight.Medium)
            .fontColor('#15372D')
          if (this.mode === 'count-in' || this.mode === 'recording') {
            Row({ space: 8 }) {
              ForEach([1, 2, 3, 4], (beat: number) => {
                Text(beat.toString())
                  .width(35)
                  .height(35)
                  .textAlign(TextAlign.Center)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.beat === beat ? '#FFFFFF' : '#245744')
                  .backgroundColor(this.beat === beat ? (this.beatPulse ? '#146C53' : '#406658') : '#F5F8F5')
                  .borderRadius(18)
              }, (beat: number) => beat.toString())
            }
          }
          if (this.mode === 'recording') {
            Text(`录音中 · ${(this.elapsedMs / 1000).toFixed(1)} 秒`)
              .fontColor('#A2342A')
          }
          Text(this.message)
            .fontSize(16)
            .fontColor('#405951')
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(22)
        .backgroundColor('#DCEDE4')
        .borderRadius(18)

        if (this.mode === 'idle') {
          Button('听示范')
            .width('100%').height(46).backgroundColor('#EDE3F9').fontColor('#4D2C79')
            .enabled(!this.busy)
            .onClick(() => this.playAudio(DEMO_AUDIO, true))
        }
        Button(this.mode === 'count-in' ? '取消预备拍' : this.mode === 'recording' ? '结束录音' :
          this.hasRecording ? '重新录音' : '开始录音')
          .width('100%')
          .backgroundColor('#245744')
          .enabled(this.mode === 'count-in' || (!this.busy && this.mode !== 'playing'))
          .onClick(() => {
            if (this.mode === 'count-in') {
              this.cancelCountIn?.();
            } else if (this.mode === 'recording') {
              this.finishRecording();
            } else {
              this.startRecording();
            }
          })
        if (this.mode === 'playing') {
          Button('停止播放')
            .width('100%').height(46).backgroundColor('#8D343C')
            .enabled(!this.busy)
            .onClick(() => this.finishPlayback('已停止播放。'))
        } else {
          Button('回放我的录音')
            .width('100%').height(46).backgroundColor('#EDE3F9').fontColor('#4D2C79')
            .enabled(this.hasRecording && !this.busy && this.mode === 'idle')
            .onClick(() => this.playAudio(this.latestTake?.path ?? ''))
        }
        if (this.hasRecording && this.mode === 'idle') {
          Button('分析我的录音')
            .width('100%').height(46).backgroundColor('#563384')
            .enabled(!this.busy)
            .onClick(() => this.analyzePitch(this.latestTake?.path ?? '', '我的录音', this.latestTake?.firstBeatSeconds))
        }
        Button(this.importedPath ? '更换测试音频' : '导入测试音频')
          .width('100%').height(46).backgroundColor('#EDE3F9').fontColor('#4D2C79')
          .enabled(!this.busy && this.mode === 'idle')
          .onClick(() => this.importAudio())
        if (this.importedPath) {
          Button('播放测试音频')
            .width('100%').height(46).backgroundColor('#EDE3F9').fontColor('#4D2C79')
            .enabled(!this.busy && this.mode === 'idle')
            .onClick(() => this.playAudio(this.importedPath))
          Button('分析测试音频')
            .width('100%').height(46).backgroundColor('#563384')
            .enabled(!this.busy && this.mode === 'idle')
            .onClick(() => this.analyzePitch(this.importedPath, '测试音频'))
        }
        if (this.pitch) {
          Column({ space: 9 }) {
            Text(this.pitchSource + ' · 音高曲线')
              .fontSize(20)
              .fontWeight(FontWeight.Medium)
              .fontColor('#15372D')
            CoachCard({ result: this.pitch })
            if (this.pitch.points.length > 0) {
              PitchChart({ result: this.pitch })
              Text('绿线：实测音高　紫线：参考音符　橙色虚线：实测起音')
                .fontSize(12)
                .fontColor('#405951')
              Text(this.pitch.guided ? '以录音时屏幕提示的第 1 拍为起点，每拍 0.75 秒。' :
                '以首个匹配音为节拍起点，每拍 0.75 秒。')
                .fontSize(12)
                .fontColor('#405951')
              ForEach(this.pitch.notes, (note: ScaleNote, index: number) => {
                Row({ space: 12 }) {
                  Text(`${index + 1}. ${noteName(note.midi)}`)
                    .width(64)
                    .fontWeight(FontWeight.Medium)
                  Text(this.noteDetail(note))
                    .layoutWeight(1)
                    .fontSize(14)
                }
                .width('100%')
              }, (note: ScaleNote) => String(note.midi))
              if (this.pitch.unmatchedOnsets > 0) {
                Text(`另有 ${this.pitch.unmatchedOnsets} 个起音未匹配。`).fontSize(13)
              }
            } else {
              Text('未检测到有效音符。')
                .fontSize(15)
                .fontColor('#405951')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(15)
          .backgroundColor('#E8F2EC')
          .borderRadius(16)
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 480 }).padding({ left: 22, right: 22, top: 22, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8F5EF').align(Alignment.Top)
  }
}
