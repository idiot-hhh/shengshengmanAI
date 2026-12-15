import { Palette } from '../components/PracticeNav';
import { RangeKeyboard } from '../components/RangeKeyboard';
import { practiceOption } from '../components/PracticeCards';
import { createScaleNotes, ReferenceNote, SCALE_DURATION_MS } from '../audio/PitchGameScore';
import { practiceRange } from '../model/Transposition';
import { PitchRange } from '../model/VocalRange';
import { SONGS, DemoSong } from '../model/DemoSong';
import { songScore } from '../model/FocusDrill';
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
  @State private message: string = '先听一遍，再跟着节拍从低到高唱。';
  @State private beat: number = 0;
  @State private beatPulse: boolean = false;
  @State private pitch: PitchResult | undefined = undefined;
  @State private pitchSource: string = '';
  @State private rangeTab: boolean = false;
  @State private range: PitchRange | undefined = undefined;
  @State private confirmStop: boolean = false;
  @State private activeNote: number = -1;
  private scaleNotes: ReferenceNote[] = createScaleNotes();
  private ascending: ReferenceNote[] = this.scaleNotes.slice(0, this.scaleNotes.length / 2);
  private bpm: number = Math.round(60000 / BEAT_MS);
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
    this.range = practiceRange.measured();
    if (AppStorage.get<boolean>('showScaleRange')) {
      AppStorage.delete('showScaleRange');
      this.rangeTab = true;
    }
  }

  onPageHide(): void {
    this.visible = false;
    this.confirmStop = false;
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
      this.confirmStop = false;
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
    this.activeNote = this.mode === 'recording' && elapsed >= 0 ? Math.floor(elapsed / BEAT_MS) : -1;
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
    this.confirmStop = false;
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
        if (this.pitchSource === '导入音频') {
          this.pitch = undefined;
        }
        this.message = '已选择音频，可以播放检查。';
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

  onBackPress(): boolean {
    if (this.mode === 'recording') {
      this.confirmStop = !this.confirmStop;
      return true;
    }
    if (this.mode === 'count-in') {
      this.cancelCountIn?.();
      return true;
    }
    return false;
  }

  private startScale(): void {
    if (this.busy || this.mode !== 'idle') return;
    this.getUIContext().getRouter().pushUrl({ url: 'pages/SingingGamePage', params: { fromScale: true } })
      .catch((error: Error) => this.report('无法打开跟唱页面。', error));
  }

  @Builder
  switcher(label: string, range: boolean) {
    Button(label).height(40).layoutWeight(1).fontSize(15)
      .fontColor(this.rangeTab === range ? Color.White : Palette.muted)
      .backgroundColor(this.rangeTab === range ? Palette.strong : Color.Transparent)
      .onClick(() => { this.rangeTab = range; })
  }

  @Builder
  melody() {
    Column({ space: 14 }) {
      Row() {
        Text('C 大调音阶').fontSize(20).fontWeight(FontWeight.Bold).fontColor(Color.White).layoutWeight(1)
        Text(this.bpm + ' BPM').fontSize(14).fontColor('#CCFEE1')
      }.width('100%')
      Row({ space: 5 }) {
        ForEach(this.ascending, (note: ReferenceNote, i: number) => {
          Column({ space: 7 }) {
            Text(note.lyric).fontSize(13).fontColor(Color.White).fontWeight(FontWeight.Medium)
            Column().width('100%').height(12 + (note.midiPitch - this.ascending[0].midiPitch) * 4)
              .borderRadius(7).backgroundColor(this.activeNote === i ? '#FFF5BD' : '#72DBB4')
            Text(noteName(note.midiPitch)).fontSize(11).fontColor('#E2FFF2')
          }.layoutWeight(1)
        }, (note: ReferenceNote) => note.id)
      }.width('100%').alignItems(VerticalAlign.Bottom)
      Row({ space: 7 }) {
        Text(this.mode === 'count-in' ? '预备拍' : '节拍器').fontSize(13).fontColor('#CEEFE0').layoutWeight(1)
        ForEach([1, 2, 3, 4], (n: number) => {
          Text(n.toString()).fontSize(14).textAlign(TextAlign.Center).width(30).height(30).borderRadius(15)
            .backgroundColor(this.beat === n ? (this.beatPulse ? '#FFF5BD' : '#ABF9D5') : '#30FFFFFF')
            .fontColor(this.beat === n ? Palette.ink : Color.White)
        })
      }.width('100%')
    }.width('100%').padding(18).borderRadius(20)
    .linearGradient({ angle: 115, colors: [['#093E36', 0], ['#11845E', 1]] })
  }

  @Builder
  recordingControls() {
    if (this.mode === 'recording') {
      Text('●  录音中    ' + (this.elapsedMs / 1000).toFixed(1) + ' / ' + MAX_RECORDING_MS / 1000 + ' 秒')
        .fontSize(18).fontWeight(FontWeight.Bold).fontColor('#A53E32')
      if (this.confirmStop) {
        Text('要结束并保存本次录音吗？').fontColor(Palette.ink)
        Button('继续录音').width('100%').backgroundColor(Color.White).fontColor(Palette.strong)
          .onClick(() => { this.confirmStop = false; })
      }
      Button('结束并保存').width('100%').height(48).backgroundColor('#A53E32')
        .enabled(!this.busy).onClick(() => this.finishRecording())
    } else if (this.mode === 'count-in') {
      Button('取消预备拍').width('100%').height(48).backgroundColor(Palette.strong)
        .onClick(() => this.cancelCountIn?.())
    } else if (this.mode === 'playing') {
      Button('停止播放').width('100%').height(48).backgroundColor(Palette.strong)
        .enabled(!this.busy).onClick(() => this.finishPlayback('已停止播放。'))
    } else {
      Row({ space: 10 }) {
        Button('试听示范').layoutWeight(1).height(48).fontSize(16).fontColor(Palette.strong)
          .backgroundColor('#DDF3E9').onClick(() => this.playAudio(DEMO_AUDIO, true))
        Button(this.hasRecording ? '重新录音' : '开始录音').layoutWeight(1).height(48).fontSize(16)
          .backgroundColor(Palette.strong).onClick(() => this.startRecording())
      }.width('100%').enabled(!this.busy)
      if (this.hasRecording) {
        this.audioActions('我的录音', this.latestTake?.path ?? '', this.latestTake?.firstBeatSeconds)
      }
      practiceOption($r('app.media.ui_scale'), '实时跟唱', '上下行音阶 · 跟随轨道测音域', () => this.startScale())
      practiceOption($r('app.media.ui_sheet'), this.importedPath ? '更换演唱音频' : '导入演唱音频',
        '选择约 60 秒以内的音阶录音', () => this.importAudio())
      if (this.importedPath) {
        this.audioActions('导入音频', this.importedPath)
      }
    }
  }

  @Builder
  audioActions(source: string, path: string, firstBeat?: number) {
    Column({ space: 10 }) {
      Text(source).fontSize(16).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Row({ space: 10 }) {
        Button('回放').fontColor(Palette.strong).backgroundColor(Palette.tint).layoutWeight(1)
          .onClick(() => this.playAudio(path))
        Button('分析音高').backgroundColor(Palette.strong).layoutWeight(1)
          .onClick(() => this.analyzePitch(path, source, firstBeat))
      }.width('100%')
    }.width('100%').padding(16).backgroundColor(Color.White).borderRadius(18)
    .alignItems(HorizontalAlign.Start).enabled(!this.busy)
  }

  @Builder
  rangePanel() {
    Column({ space: 14 }) {
      if (this.range) {
        Text('最近一次有效音域').fontSize(15).fontColor(Palette.muted)
        Text(noteName(this.range.lowMidi) + '  —  ' + noteName(this.range.highMidi))
          .fontSize(32).fontWeight(FontWeight.Bold).fontColor(Palette.strong)
        Text('稳定音跨度  ' + (this.range.highMidi - this.range.lowMidi) + ' 个半音').fontSize(15).fontColor(Palette.ink)
        RangeKeyboard({ low: this.range.lowMidi, high: this.range.highMidi, measured: true })
        Text('绿色标记本次测得的稳定音区。选曲后会据此推荐练唱调，重启应用后恢复原调。')
          .fontSize(14).lineHeight(22).fontColor(Palette.muted)
      } else {
        Text('完成有效音阶练习后查看本次音域').fontSize(18).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        RangeKeyboard()
        Text('示范音区 C4 – C5  ·  尚未测评').fontSize(14).fontColor(Palette.muted)
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(18).backgroundColor(Color.White).borderRadius(20)
    Column({ space: 10 }) {
      Text('上下行跟唱  ·  ' + this.scaleNotes.length + ' 拍  ·  ' + SCALE_DURATION_MS / 1000 + ' 秒')
        .fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text('从舒服的音高起唱，先上行再下行。唱不到的音可以留空。结果只反映这次练习中稳定唱到的区间。')
        .fontSize(14).lineHeight(22).fontColor('#34594B')
      Button(this.range ? '重新测评' : '开始音域测评').width('100%').height(46)
        .backgroundColor(Palette.strong).onClick(() => this.startScale())
    }.width('100%').padding(18).backgroundColor('#DEF3E9').borderRadius(18).alignItems(HorizontalAlign.Start)
    if (this.range) {
      Text('选择练唱曲目').fontWeight(FontWeight.Bold).fontSize(18).fontColor(Palette.ink)
      ForEach(SONGS, (song: DemoSong) => {
        practiceOption($r('app.media.ui_song'), song.title, song.focus, () => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/ScorePage',
            params: { presetJson: JSON.stringify(songScore(song)) } })
            .catch(() => { this.message = '无法打开曲谱，请重试。'; })
        })
      }, (song: DemoSong) => song.id)
    }
  }

  @Builder
  analysis(result: PitchResult) {
    Text(this.pitchSource + ' · 音高分析').fontSize(19).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
    CoachCard({ result: result })
    if (result.points.length > 0) {
      Column({ space: 10 }) {
        PitchChart({ result: result })
        Text('绿色为实唱，灰色为目标，橙色虚线为起音。').fontSize(13).fontColor(Palette.muted)
        Text(result.guided ? '以录音时的第 1 拍为起点。' : '以首个匹配音为起点。')
          .fontSize(13).fontColor(Palette.muted)
        ForEach(result.notes, (note: ScaleNote) => {
          Row({ space: 8 }) {
            Text(noteName(note.midi)).width(42).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
            Text(this.noteDetail(note)).layoutWeight(1).fontSize(14).fontColor(Palette.muted)
          }.width('100%')
        }, (note: ScaleNote) => note.midi.toString())
        if (result.unmatchedOnsets > 0) {
          Text('另有 ' + result.unmatchedOnsets + ' 个起音未匹配。').fontSize(13).fontColor(Palette.muted)
        }
      }.width('100%').padding(14).backgroundColor(Color.White).borderRadius(18).alignItems(HorizontalAlign.Start)
    } else {
      Text('未检测到稳定音高，请检查录音。').fontColor(Palette.muted)
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Text('‹  返回').height(44).fontSize(16).fontColor(Palette.strong)
          .onClick(() => { if (!this.onBackPress()) this.getUIContext().getRouter().back(); })
        Text('音阶训练').fontSize(26).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        Row() {
          this.switcher('音阶练习', false)
          this.switcher('音域测评', true)
        }.width('100%').padding(4).borderRadius(26).backgroundColor(Color.White)
        .enabled(this.mode === 'idle' && !this.busy)
        if (this.rangeTab) {
          this.rangePanel()
          if (this.message.startsWith('无法打开')) {
            Text(this.message).fontSize(14).fontColor('#8D343C')
          }
        } else {
          this.melody()
          Text(this.message).fontSize(14).lineHeight(21).fontColor(Palette.muted)
          this.recordingControls()
          if (this.pitch && this.mode === 'idle') {
            this.analysis(this.pitch)
          }
        }
      }.width('100%').constraintSize({ maxWidth: 520 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 10, bottom: 28 })
    }.height('100%').width('100%').align(Alignment.Top).backgroundColor(Palette.page).scrollBar(BarState.Off)
  }
}
