import { practiceOption, ScoreHeading } from '../components/PracticeCards';
import { Palette } from '../components/PracticeNav';
import { consumeSession } from '../audio/LiveTake';
import { GameStats } from '../audio/LiveJudge';
import { FocusDrill, compareFocus, createDrill } from '../model/FocusDrill';
import { CoachFeedback, scoreFeedback } from '../audio/CoachFeedback';
import { CoachCard } from '../components/CoachCard';
import { common } from '@kit.AbilityKit';
import { taskpool, util } from '@kit.ArkTS';
import { songEntry } from '../model/PracticeHistory';
import { practiceHistory } from '../model/HistoryStore';
import { fileIo, picker } from '@kit.CoreFileKit';
import { DemoSong, SONGS, noteName, sampleFile } from '../model/DemoSong';
import { AnalysisResult, NoteResult, analyze, decodeWav } from '../model/AudioAnalysis';
import { ImportedScore, ScoreEvent } from '../model/Score';
import { runLiveAnalysis, runPracticeAnalysis } from '../model/PracticeAnalysis';
import { AnalysisChart } from './AnalysisChart';
import { ReviewPlayer } from '../audio/ReviewPlayer';
import { alignedReference } from '../model/Replay';
import type { RhythmNote, RhythmReport } from '../model/RhythmAnalysis';

interface ResultParams {
  originalJson?: string;
  keyLabel?: string;
  lesson?: string;
  drillJson?: string;
  songId: string;
  flatEnding: boolean;
  practiceScore?: ImportedScore;
}

@Entry
@Component
struct ResultPage {
  private originalJson: string = '';
  private scroll: Scroller = new Scroller();
  @State private notesOpen: boolean = false;
  @State private expanded: boolean = false;
  @State private examples: boolean = false;
  @State private keyLabel: string = '练唱曲谱';
  @State song: DemoSong = SONGS[0];
  @State result: AnalysisResult | null = null;
  @State sampleLabel: string = '';
  @State status: string = '正在分析音频…';
  @State practiceScore: ImportedScore | null = null;
  @State busy: boolean = false;
  @State message: string = '';

  @State private coach: CoachFeedback | undefined = undefined;
  @State private drill: FocusDrill | undefined = undefined;
  @State private comparison: string = '';
  @State private game: GameStats | undefined = undefined;
  private source: string = '';
  @State private lesson: string = '';
  private player = new ReviewPlayer();
  private take?: ArrayBuffer;
  @State private playing: number = 0;
  @State private replayable: boolean = false;

  onPageHide(): void {
    this.player.stop();
    this.playing = 0;
  }

  aboutToDisappear(): void {
    this.player.stop();
    this.take = undefined;
  }

  private replay(mode: number): void {
    if (!this.take || !this.result || !this.practiceScore || this.busy) return;
    if (mode === this.playing) {
      this.player.stop();
      this.playing = 0;
      return;
    }
    const recording = this.source === '导入的录音';
    const result = this.result;
    const reference = recording ? alignedReference(this.practiceScore, result.notes.map(n => n.start),
      result.notes.map(n => n.end), result.leadingSilence, result.audioDuration) : this.practiceScore;
    this.playing = mode;
    this.message = '';
    this.player.play(this.take, recording, reference, mode, (failed: boolean) => {
      this.playing = 0;
      if (failed) this.message = '回放失败，请检查音频输出设备。';
    });
  }

  private openDrill(scope: string, percent: number): void {
    const finding = this.coach?.finding;
    const score = this.practiceScore;
    const result = this.result;
    if (this.busy || !score || !finding || !result || this.drill) {
      return;
    }
    const note = result.notes[finding.noteIndex - 1];
    if (!note) {
      return;
    }
    const timed = finding.kind === 'rhythm' || finding.kind === 'duration';
    const drill = createDrill(score, finding.noteIndex, timed ? finding.delta : note.cents, this.source,
      finding.kind === 'rhythm' ? 'context' : scope, percent);
    if (drill) {
      if (timed) {
        drill.timingKind = finding.kind;
        drill.beforeBeatMs = 60000 / score.bpm * (result.rhythm?.tempoRatio ?? 1);
      }
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/ScorePage', params: { drillJson: JSON.stringify(drill),
          originalJson: JSON.stringify(score), keyLabel: this.keyLabel }
      }).catch(() => { this.message = '无法打开专项练习。'; });
    }
  }

  onPageShow(): void {
    const session = consumeSession();
    if (session && this.practiceScore) {
      this.evaluate(false, false, session.pcm, session.stats);
    }
  }

  private sing(): void {
    if (this.practiceScore && !this.busy) {
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/SingingGamePage', params: { scoreJson: JSON.stringify(this.practiceScore),
          keyLabel: this.drill ? '专项慢练' : this.keyLabel }
      }).catch(() => { this.message = '无法打开实时跟唱页。'; });
    }
  }

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as ResultParams | undefined;
    if (params?.drillJson) {
      const drill = JSON.parse(params.drillJson) as FocusDrill;
      this.originalJson = params.originalJson ?? '';
      this.keyLabel = params.keyLabel ?? '原曲';
      this.drill = drill;
      this.practiceScore = drill.score;
      this.status = '唱完片段后，对比同一个音的两次偏差。';
      return;
    }
    if (params?.practiceScore) {
      this.lesson = params.lesson ?? '';
      this.keyLabel = params.keyLabel ?? (this.lesson ? '今日计划' : '练唱曲谱');
      this.practiceScore = params.practiceScore;
      this.status = '选择一段录音开始分析';
      return;
    }
    this.song = SONGS.find((item: DemoSong) => item.id === params?.songId) ?? SONGS[0];
    const flatEnding = params?.flatEnding === true;
    this.sampleLabel = flatEnding ? '合成示例 · 尾音偏低' : '合成示例 · 标准音高';
    this.loadSample(flatEnding);
  }

  private async selectWav(): Promise<Uint8Array | null> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['WAV 音频|.wav'];
    const selection = await new picker.DocumentViewPicker(context).select(options);
    if (selection.length === 0) {
      return null;
    }
    const file = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
    try {
      const size = (await fileIo.stat(file.fd)).size;
      if (size < 44 || size > 18 * 1024 * 1024) {
        throw new Error('请选择不超过 18 MB 的完整 WAV 文件。');
      }
      const bytes = new Uint8Array(size);
      let filled = 0;
      while (filled < size) {
        const chunk = new ArrayBuffer(Math.min(65536, size - filled));
        const count = await fileIo.read(file.fd, chunk);
        if (count <= 0) {
          throw new Error('录音文件读取不完整。');
        }
        bytes.set(new Uint8Array(chunk, 0, count), filled);
        filled += count;
      }
      return bytes;
    } finally {
      await fileIo.close(file);
    }
  }

  private async evaluate(useFile: boolean, lowerSecondNote: boolean = false, pcm?: ArrayBuffer,
    stats?: GameStats): Promise<void> {
    const score = this.practiceScore;
    if (!score || this.busy) {
      return;
    }
    this.busy = true;
    this.player.stop();
    this.playing = 0;
    this.message = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const bytes = useFile ? await this.selectWav() : null;
      if (useFile && !bytes) {
        return;
      }
      const source = pcm ? '麦克风跟唱' : useFile ? '导入的录音' : '合成测试';
      this.game = stats;
      this.replayable = false;
      this.take = pcm?.slice(0) ?? bytes?.buffer.slice(0);
      this.comparison = '';
      this.result = null;
      this.notesOpen = false;
      this.expanded = false;
      this.examples = false;
      this.coach = undefined;
      this.sampleLabel = pcm ? '麦克风跟唱' : useFile ? '导入的录音' : lowerSecondNote ? '合成测试 · 第 2 个音偏低' : '合成测试 · 标准音高';
      this.status = '正在比对录音和曲谱…';
      // ArkUI observes score objects through proxies, which TaskPool cannot serialize.
      const task = pcm ? new taskpool.Task(runLiveAnalysis, JSON.stringify(score), pcm) :
        new taskpool.Task(runPracticeAnalysis, JSON.stringify(score),
        bytes?.buffer ?? new ArrayBuffer(0), lowerSecondNote);
      const analyzed = await taskpool.execute(task) as AnalysisResult;
      this.source = source;
      this.result = analyzed;
      this.scroll.scrollEdge(Edge.Top);
      this.replayable = this.take !== undefined;
      this.coach = scoreFeedback(analyzed, score.bpm);
      if (this.drill) {
        this.comparison = compareFocus(this.drill, analyzed, source);
      }
      if (pcm || bytes) {
        try {
          const entry = songEntry(util.generateRandomUUID(), Date.now(), source, score, analyzed,
            this.coach, stats, this.drill, this.comparison);
          if (entry) {
            if (pcm && this.lesson) {
              entry.summary.assignment = this.lesson;
              if (this.lesson.endsWith('/0')) {
                entry.summary.kind = '计划热身';
              } else if (this.lesson.endsWith('/1')) {
                entry.summary.kind = '计划慢练';
              }
            }
            await practiceHistory.save(context, entry);
            if (pcm && this.lesson) {
              this.sampleLabel += analyzed.coverage >= 60 ? ' · 已完成本次练习' : ' · 覆盖率达到 60% 后计入任务';
            }
          }
        } catch (_) {
          this.message = '分析已完成，本次记录未能保存到练习历史。';
        }
      }
    } catch (error) {
      this.message = error instanceof Error && error.message ?
        error.message : '分析失败。请检查录音是否为 45 秒以内的 16 位 PCM WAV。';
      this.status = '请选择录音或重试合成测试';
    } finally {
      this.busy = false;
    }
  }

  private hasSecondNote(): boolean {
    return (this.practiceScore?.events.filter((event: ScoreEvent) => event.midi !== null).length ?? 0) >= 2;
  }

  private async loadSample(flatEnding: boolean): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const bytes = await context.resourceManager.getRawFileContent(sampleFile(this.song, flatEnding));
      this.result = analyze(decodeWav(bytes), this.song.notes);
    } catch (_) {
      this.status = '无法分析内置音频，请返回练习页重试。';
    }
  }

  private rhythmLabel(report: RhythmReport): string {
    const mode = report.guided ? '按节拍计时' : !report.estimatedTempo ? '按原谱时值参考' : '自由速度 · 约 ' +
      Math.round((this.practiceScore?.bpm ?? 120) / report.tempoRatio) + ' BPM';
    return '节奏分 ' + (report.score === null ? '—' : report.score + ' / 100') +
      ' · 起音 ' + report.matched + '/' + report.notes.length + ' · ' + mode;
  }

  private timingLabel(timing: RhythmNote): string {
    if (timing.startMs === null) {
      return '未分辨出独立起音';
    }
    const offset = timing.onsetMs;
    const length = timing.durationMs;
    const start = offset === null ? '首音基准' : Math.abs(offset) <= timing.onsetLimit ? '起音合拍' :
      (offset < 0 ? '抢拍 ' : '拖拍 ') + Math.abs(offset) + ' 毫秒';
    const hold = length === null ? '时值未测出' : Math.abs(length) <= timing.durationLimit ? '时值合适' :
      (length < 0 ? '唱短 ' : '唱长 ') + Math.abs(length) + ' 毫秒';
    return start + ' · ' + hold;
  }

  private describe(note: NoteResult): string {
    if (note.cents === null) {
      return '未检测到稳定发声';
    }
    if (Math.abs(note.cents) < 3) {
      return '接近标准';
    }
    return (note.cents < 0 ? '偏低 ' : '偏高 ') + Math.abs(note.cents) + ' 音分';
  }

  private advice(result: AnalysisResult): string {
    let largest = 0;
    let index = -1;
    for (let i = 0; i < result.notes.length; i++) {
      const cents = result.notes[i].cents;
      if (cents !== null && Math.abs(cents) > largest) {
        largest = Math.abs(cents);
        index = i;
      }
    }
    if (result.coverage < 100) {
      const missing = result.notes.findIndex((item: NoteResult) => item.cents === null);
      return '第 ' + (missing + 1) + ' 个音没有检测到稳定音高，可能漏唱或声音太轻。';
    }
    if (index < 0 || largest <= 50) {
      return '所有音的中位音高都在 ±50 音分范围内。';
    }
    const note = result.notes[index];
    return '第 ' + (index + 1) + ' 个音（' + noteName(note.midi) + '）' + this.describe(note) +
      '。先单独听这个音，再放慢速度跟唱。';
  }

  @Builder
  summary(result: AnalysisResult) {
    Column({ space: 9 }) {
      Text(this.practiceScore?.title ?? this.song.title).fontSize(21).fontWeight(FontWeight.Bold).fontColor(Color.White)
      Text(this.sampleLabel + '  ·  ' + result.audioDuration.toFixed(2) + ' 秒').fontSize(13).fontColor('#D1F4E5')
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text('音准分').fontSize(14).fontColor('#C6F3E0')
          Row({ space: 4 }) {
            Text(result.score === null ? '—' : result.score.toString()).fontSize(52)
              .fontWeight(FontWeight.Bold).fontColor(Color.White)
            Text('/ 100').fontSize(13).fontColor('#D1F4E5').margin({ bottom: 10 })
          }.alignItems(VerticalAlign.Bottom)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: 10 }) {
          if (result.rhythm && result.rhythm.score !== null) {
            Text('节奏分   ' + result.rhythm.score).fontSize(16).fontWeight(FontWeight.Medium).fontColor(Color.White)
          } else {
            Text('暂无有效节奏数据').fontSize(13).fontColor('#D1F4E5')
          }
          Text('有效音覆盖率   ' + result.coverage + '%').fontSize(14).fontColor(Color.White)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
      if (result.score === null) {
        Text('未检测到稳定发声，暂时无法评分。').fontColor('#FFF2C5').fontSize(14)
      } else if (this.coach) {
        Text(this.coach.observation).fontColor('#E6FFCC').fontSize(15).lineHeight(22)
      } else {
        Text(this.advice(result)).fontColor('#E6FFCC').fontSize(15).lineHeight(22)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(18).borderRadius(20)
    .linearGradient({ angle: 115, colors: [['#093E36', 0], ['#11845E', 1]] })
  }

  @Builder
  noteList(result: AnalysisResult) {
    Column({ space: 12 }) {
      Row() {
        Text('逐音分析').fontSize(18).fontWeight(FontWeight.Bold).fontColor(Palette.ink).layoutWeight(1)
        Text(this.notesOpen ? '收起  ∧' : '共 ' + result.notes.length + ' 音  ›').fontSize(14).fontColor(Palette.strong)
      }.width('100%').constraintSize({ minHeight: 32 }).onClick(() => { this.notesOpen = !this.notesOpen; })
      if (this.notesOpen) {
        ForEach(result.notes, (note: NoteResult, index: number) => {
          Column({ space: 5 }) {
            Row({ space: 8 }) {
              Text((index + 1).toString()).fontSize(13).fontColor(Palette.muted).width(22)
              Text(noteName(note.midi)).fontSize(16).fontWeight(FontWeight.Bold).fontColor(Palette.ink).layoutWeight(1)
              Text(this.describe(note)).fontSize(14).fontColor(note.cents === null ? Palette.muted :
                Math.abs(note.cents) > 50 ? '#AD501A' : Palette.strong)
            }.width('100%')
            if (result.rhythm?.notes[index]) {
              Text(this.timingLabel(result.rhythm.notes[index])).fontSize(13).fontColor(Palette.muted)
                .padding({ left: 30 })
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (note: NoteResult, index: number) => index + ':' + note.start + ':' + note.midi + ':' + note.cents)
      }
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start).backgroundColor(Color.White).borderRadius(18)
  }

  @Builder
  details(result: AnalysisResult) {
    Column({ space: 9 }) {
      Text('有效音覆盖率是检测到稳定音高的音符占比，休止不计入。')
      if (result.hitRate !== null) {
        Text('音高命中率  ' + result.hitRate + '%（±50 音分）')
      }
      if (result.rhythm) {
        Text(this.rhythmLabel(result.rhythm))
      }
      if (result.aligned) {
        Text('标准曲线已按演唱时间对齐')
      }
      if (result.leadingSilence > 0) {
        Text('已跳过录音开头 ' + result.leadingSilence.toFixed(2) + ' 秒')
      }
      if (this.game) {
        Text('跟唱积分 ' + this.game.points + ' / ' + this.game.count * 100 + ' · 最长连击 ' + this.game.best)
      }
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start).backgroundColor(Color.White).borderRadius(18)
  }

  @Builder
  drillCard(drill: FocusDrill) {
    Column({ space: 8 }) {
      Text(drill.score.title + '  ·  ' + drill.score.bpm + ' BPM').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text('上次（' + drill.source + '）' + (drill.before === null ? '未检出' : drill.timingKind ?
        (drill.timingKind === 'rhythm' ? '起音 ' : '时值 ') + drill.before + ' 毫秒' :
        (drill.before < 0 ? '偏低 ' : drill.before > 0 ? '偏高 ' : '') + Math.abs(drill.before) + ' 音分'))
        .fontSize(15).fontColor('#31554A')
      if (this.comparison) {
        Text(this.comparison).fontSize(16).lineHeight(24).fontColor(Palette.strong)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(16).backgroundColor('#DEF3EA')
  }

  @Builder
  inputs() {
    Column({ space: 12 }) {
      if (!this.result) {
        practiceOption($r('app.media.ui_scale'), '实时跟唱', '倒数后跟随节拍演唱，结束时自动评分', () => this.sing())
      }
      practiceOption($r('app.media.ui_sheet'), '导入练唱 WAV', '自由速度 · 16 位 PCM · ≤45 秒', () => this.evaluate(true))
    }.width('100%').enabled(!this.busy)
    if (!this.drill || this.drill.source === '合成测试') {
      Text(this.examples ? '收起示例  ∧' : '体验示例  ›').height(40).fontSize(15).fontColor(Palette.strong)
        .onClick(() => { this.examples = !this.examples; })
      if (this.examples) {
        Row({ space: 8 }) {
          Button('测试标准音').layoutWeight(1).height(44).fontSize(13)
            .fontColor('#007A4B').backgroundColor('#E0F5EB').enabled(!this.busy)
            .onClick(() => { this.evaluate(false); })
          if (this.hasSecondNote()) {
            Button('测试第二音偏低').layoutWeight(1).height(44).fontSize(13)
              .fontColor('#007A4B').backgroundColor('#E0F5EB').enabled(!this.busy)
              .onClick(() => { this.evaluate(false, true); })
          }
        }
        .width('100%')
      }
    }
  }

  build() {
    Scroll(this.scroll) {
      Column({ space: 14 }) {
        Text(this.lesson ? '‹  返回今日计划' : this.originalJson ? '‹  返回原曲报告' : '‹  返回')
          .height(44).fontSize(16).fontColor(Palette.strong)
          .onClick(() => { this.getUIContext().getRouter().back(); })
        Text(this.result ? (this.drill ? '慢练对比' : '练习报告') : this.drill ? '专项慢练' : this.practiceScore ? '练唱准备' : '练习报告')
          .fontSize(26).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        if (this.message) { Text(this.message).fontSize(14).fontColor('#8D343C') }
        if (this.busy) { Text('正在处理录音…').fontColor(Palette.muted).fontSize(14) }
        if (this.drill) { this.drillCard(this.drill) }
        if (this.result) {
          this.summary(this.result)
          AnalysisChart({ result: this.result, details: this.expanded, sample: !this.replayable })
          Text(this.expanded ? '收起详细分析  ∧' : '详细分析 · 波形、频谱与命中率  ›')
            .fontSize(14).height(36).fontColor(Palette.strong).onClick(() => { this.expanded = !this.expanded; })
          if (this.expanded) { this.details(this.result) }
          this.noteList(this.result)
          if (this.replayable) {
            Column({ space: 10 }) {
              Text(this.source === '导入的录音' ? '对比回放 · 标准音按演唱时间对齐' : '对比回放 · 标准音按谱面节拍播放')
                .fontSize(14).fontColor('#34544A')
              Row({ space: 6 }) {
                ForEach(['我的录音', '标准音', '同步合听'], (label: string, i: number) => {
                  Button(this.playing === i + 1 ? '停止' : label).layoutWeight(1).height(42).fontSize(13)
                    .backgroundColor(this.playing === i + 1 ? '#155D56' : '#007A4B')
                    .onClick(() => this.replay(i + 1))
                })
              }.width('100%')
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
          if (this.coach) {
            if (this.drill) {
              CoachCard({ custom: this.coach })
            } else {
              CoachCard({ custom: this.coach,
                onDrill: (scope: string, percent: number) => { this.openDrill(scope, percent); } })
            }
          }
          Button(this.practiceScore ? (this.drill ? '继续慢练' : '再练一次') : '返回选择示例')
            .width('100%').height(48).fontSize(16).backgroundColor(Palette.strong).enabled(!this.busy)
            .onClick(() => {
              if (this.practiceScore) this.sing();
              else this.getUIContext().getRouter().back();
            })
          if (this.originalJson) {
            Button('原速复唱').width('100%').height(46).backgroundColor(Color.White).fontColor(Palette.strong)
              .enabled(!this.busy).onClick(() => {
                // The original report remains below this route and consumes the full take.
                this.getUIContext().getRouter().replaceUrl({ url: 'pages/SingingGamePage',
                  params: { scoreJson: this.originalJson, keyLabel: this.keyLabel }
                }).catch(() => { this.message = '无法进入原曲跟唱，请重试。'; });
              })
          }
          if (!this.replayable || this.source === '导入的录音') {
            Text(this.replayable ? '导入分析单独统计，不计入成就。' : '合成示例不计入练习历史和成就。')
              .fontSize(13).fontColor(Palette.muted)
          }
          if (this.practiceScore) { this.inputs() }
        } else if (this.practiceScore) {
          if (!this.drill) {
            ScoreHeading({ title: this.practiceScore.title, bpm: this.practiceScore.bpm,
              duration: this.practiceScore.duration, keyLabel: this.keyLabel })
          }
          this.inputs()
        } else {
          Text(this.status).fontColor(Palette.muted).fontSize(15)
        }
      }.width('100%').constraintSize({ maxWidth: 520 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 10, bottom: 28 })
    }.width('100%').height('100%').align(Alignment.Top)
    .backgroundColor(Palette.page).scrollBar(BarState.Off)
  }
}
