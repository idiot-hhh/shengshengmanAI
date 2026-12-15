import { Palette } from '../components/PracticeNav';
import { common } from '@kit.AbilityKit';
import { noteName } from '../model/DemoSong';
import { practiceHistory, HistoryPageData } from '../model/HistoryStore';
import { ArchivedNote, PracticeEntry, PracticeSummary, primaryLabel, primaryValue } from '../model/PracticeHistory';
import { HistoryTrend } from '../components/HistoryTrend';

function pad(value: number): string {
  return value < 10 ? '0' + value : value.toString();
}

function dateLabel(at: number): string {
  const date = new Date(at);
  return date.getFullYear() + '.' + pad(date.getMonth() + 1) + '.' + pad(date.getDate()) +
    '  ' + pad(date.getHours()) + ':' + pad(date.getMinutes());
}

function groupDay(at: number): string {
  const day = dateLabel(at).slice(0, 10);
  const now = new Date();
  if (day === dateLabel(now.getTime()).slice(0, 10)) return '今天';
  now.setDate(now.getDate() - 1);
  return day === dateLabel(now.getTime()).slice(0, 10) ? '昨天' : day;
}

function elapsed(ms: number): string {
  const seconds = Math.round(ms / 1000);
  return seconds < 60 ? seconds + ' 秒' : Math.floor(seconds / 60) + ' 分 ' + seconds % 60 + ' 秒';
}

function metrics(item: PracticeSummary): string {
  const primary = primaryValue(item);
  const score = primary === null ? '—' : primary.toString() + (item.pitch === null ? '%' : '');
  return primaryLabel(item) + ' ' + score + (item.rhythm === null ? '' : '    节奏分 ' + item.rhythm);
}

function describe(note: ArchivedNote): string {
  if (note.grade) {
    return note.grade;
  }
  const parts: string[] = [];
  const cents = note.cents;
  parts.push(cents === null || cents === undefined ? '未检出音高' :
    cents === 0 ? '音高一致' : (cents > 0 ? '偏高 ' : '偏低 ') + Math.abs(cents) + ' 音分');
  const onset = note.onsetMs;
  if (onset !== undefined && onset !== null) {
    parts.push(onset === 0 ? '起音对齐' : (onset > 0 ? '晚 ' : '早 ') + Math.abs(onset) + ' ms');
  }
  const duration = note.durationMs;
  if (duration !== undefined && duration !== null) {
    parts.push(duration === 0 ? '时值一致' : (duration > 0 ? '长 ' : '短 ') + Math.abs(duration) + ' ms');
  }
  return parts.join(' · ');
}

@Component
export struct HistoryPage {
  @Link @Watch('reload') entryId: string;
  @Prop @Watch('reload') epoch: number;
  @Link imported: boolean;
  practice: () => void = () => {};
  @State private page: HistoryPageData = { rows: [], total: 0, days: 0, durationMs: 0 };
  @State private selected: PracticeEntry | undefined = undefined;
  @State private trend: PracticeSummary[] = [];
  @State private busy: boolean = false;
  @State private confirming: boolean = false;
  @State private message: string = '';
  private revision: number = 0;
  private scroller: Scroller = new Scroller();

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    if (this.entryId) {
      this.open(this.entryId);
    } else {
      this.refresh(this.imported);
    }
  }

  aboutToDisappear(): void {
    this.revision++;
  }

  private async refresh(imported: boolean, more: boolean = false): Promise<void> {
    const request = ++this.revision;
    this.busy = true;
    this.message = '';
    this.confirming = false;
    this.selected = undefined;
    this.imported = imported;
    if (!more) {
      this.trend = [];
      this.page = { rows: [], total: 0, days: 0, durationMs: 0 };
      this.scroller.scrollEdge(Edge.Top);
    }
    try {
      const next = await practiceHistory.page(this.host(), imported, this.page.rows.length);
      if (request === this.revision) {
        if (more) {
          next.rows = this.page.rows.concat(next.rows);
        }
        this.page = next;
        if (!more && next.rows.length > 0) {
          const series = await practiceHistory.trend(this.host(), next.rows[0].id);
          if (request === this.revision) this.trend = series;
        }
      }
    } catch (_) {
      if (request === this.revision) {
        this.message = '暂时无法读取练习历史，请稍后重试。';
      }
    } finally {
      if (request === this.revision) {
        this.busy = false;
      }
    }
  }

  private async open(id: string): Promise<void> {
    const request = ++this.revision;
    this.busy = true;
    this.trend = [];
    this.confirming = false;
    this.message = '';
    try {
      const context = this.host();
      const entry = await practiceHistory.load(context, id);
      const trend = await practiceHistory.trend(context, id);
      if (request === this.revision) {
        this.selected = entry;
        this.trend = trend;
        if (!entry) {
          this.message = '记录已不存在。';
        }
        this.scroller.scrollEdge(Edge.Top);
      }
    } catch (_) {
      if (request === this.revision) {
        this.message = '读取记录失败，请稍后重试。';
      }
    } finally {
      if (request === this.revision) {
        this.busy = false;
      }
    }
  }

  private async remove(id: string): Promise<void> {
    const request = ++this.revision;
    this.busy = true;
    try {
      await practiceHistory.remove(this.host(), id);
      if (request === this.revision) {
        this.entryId = '';
      }
    } catch (_) {
      if (request === this.revision) {
        this.message = '未能删除记录，请重试。';
        this.busy = false;
      }
    }
  }

  private async repeat(entry: PracticeEntry): Promise<void> {
    const router = this.getUIContext().getRouter();
    try {
      if (entry.drill) {
        await router.pushUrl({ url: 'pages/ResultPage', params: { drillJson: JSON.stringify(entry.drill) } });
      } else if (entry.score) {
        // The archived score already includes the key used in that performance.
        await router.pushUrl({ url: 'pages/ResultPage', params: { practiceScore: entry.score } });
      } else {
        await router.pushUrl({ url: entry.summary.game ? 'pages/SingingGamePage' : 'pages/Index' });
      }
    } catch (_) {
      this.message = '未能打开这次练习。';
    }
  }

  @Builder
  stat(value: string, title: string) {
    Column({ space: 6 }) {
      Text(value).fontSize(19).fontWeight(FontWeight.Bold).fontColor(Color.White).textAlign(TextAlign.Center)
      Text(title).fontSize(13).fontColor('#C4EFDA')
    }.layoutWeight(1)
  }

  @Builder
  listContent() {
    Row({ space: 10 }) {
      Button('我的练习').layoutWeight(1).height(42).fontSize(15)
        .fontColor(this.imported ? Palette.strong : '#FFFFFF').backgroundColor(this.imported ? Palette.tint : Palette.strong)
        .onClick(() => this.refresh(false))
      Button('导入分析').layoutWeight(1).height(42).fontSize(15)
        .fontColor(this.imported ? '#FFFFFF' : Palette.strong).backgroundColor(this.imported ? Palette.strong : Palette.tint)
        .onClick(() => this.refresh(true))
    }.width('100%')
    if (this.page.total > 0) {
      Row({ space: 6 }) {
        this.stat(this.page.days + ' 天', this.imported ? '分析天数' : '练习天数')
        this.stat(this.page.total + ' 次', this.imported ? '导入次数' : '练习次数')
        this.stat(elapsed(this.page.durationMs), '累计时长')
      }.width('100%').padding({ top: 20, bottom: 20, left: 8, right: 8 })
      .linearGradient({ angle: 120, colors: [['#093E36', 0], ['#087657', 1]] }).borderRadius(18)
      if (this.trend.length > 0) {
        HistoryTrend({ items: this.trend })
      }
      ForEach(this.page.rows, (item: PracticeSummary, i: number) => {
        if (i === 0 || groupDay(item.atMs) !== groupDay(this.page.rows[i - 1].atMs)) {
          Text(groupDay(item.atMs)).fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        }
        Row({ space: 10 }) {
          Column({ space: 5 }) {
            Text(item.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
            Text(dateLabel(item.atMs).slice(-5) + '  ·  ' + item.kind + '  ·  ' + elapsed(item.durationMs))
              .fontSize(13).fontColor(Palette.muted)
            Text(metrics(item)).fontSize(15).fontColor(Palette.strong)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Text('›').fontSize(24).fontColor(Palette.strong)
        }.width('100%').padding(16).backgroundColor(Color.White).borderRadius(16)
        .onClick(() => { this.entryId = item.id; })
      }, (item: PracticeSummary) => item.id)
      if (this.page.rows.length < this.page.total) {
        Button('查看更多').enabled(!this.busy).onClick(() => this.refresh(this.imported, true))
          .width('100%').fontColor(Palette.strong).backgroundColor(Palette.tint)
      }
    } else if (!this.busy && !this.message) {
      Column({ space: 12 }) {
        Image($r('app.media.ui_record')).width(60).height(60).padding(16)
          .backgroundColor(Color.White).borderRadius(22)
        Text(this.imported ? '暂无导入记录' : '还没有练习记录').fontSize(20).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        Text(this.imported ? '导入 WAV 并完成分析后，在这里回看结果。' : '完成一次跟唱或音阶录音分析，就能在这里看到自己的进步。')
          .fontSize(15).lineHeight(23).fontColor(Palette.muted).textAlign(TextAlign.Center)
        Button('去练习  →').backgroundColor(Palette.strong).padding({ left: 22, right: 22 }).onClick(() => this.practice())
      }.width('100%').padding(28).borderRadius(20)
      .linearGradient({ angle: 145, colors: [['#D7F3E6', 0], ['#FFFFFF', 1]] })
    }
    Text(this.imported ? '导入分析单独统计，不计入计划和成就。' : '仅在本机保存摘要和逐音结果。内置合成测试不会入档。')
      .fontSize(13).lineHeight(20).fontColor(Palette.muted)
  }

  @Builder
  detail(entry: PracticeEntry) {
    Column({ space: 8 }) {
      Text(dateLabel(entry.summary.atMs) + '  ·  ' + (entry.summary.imported ? '导入分析' : entry.summary.kind))
        .fontSize(13).fontColor(Palette.tint)
      Text(entry.summary.title).fontSize(23).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
      Text(metrics(entry.summary)).fontSize(18).fontColor('#F5D99E')
      Text(entry.summary.bpm + ' BPM  ·  ' + elapsed(entry.summary.durationMs))
        .fontSize(14).fontColor(Palette.tint)
      if (entry.summary.coverage !== undefined) {
        Text('覆盖率 ' + entry.summary.coverage + '%').fontSize(14).fontColor(Color.White)
      }
      if (entry.summary.game) {
        Text('积分 ' + entry.summary.game.points + ' / ' + entry.summary.game.count * 100 +
          '  ·  最长连击 ' + entry.summary.game.best).fontSize(14).fontColor('#FFFFFF')
      }
      if (entry.summary.range) {
        Text('实测音域 ' + noteName(entry.summary.range.lowMidi) + '–' + noteName(entry.summary.range.highMidi))
          .fontSize(15).fontColor('#FFFFFF')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(18).backgroundColor('#104E3B').borderRadius(18)
    HistoryTrend({ items: this.trend })
    Column({ space: 6 }) {
      Text('练习反馈').fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text(entry.observation).fontSize(16).lineHeight(23).fontColor('#15372D')
      if (entry.exercise) {
        Text(entry.exercise).fontSize(14).lineHeight(22).fontColor('#31554A')
      }
      if (entry.comparison) {
        Text(entry.comparison).fontSize(14).lineHeight(22).fontColor('#155D56')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16).backgroundColor('#E1F2EB').borderRadius(16)
    Button('再练一次').width('100%').backgroundColor(Palette.strong).enabled(!this.busy)
      .onClick(() => this.repeat(entry))
    Column({ space: 10 }) {
      Text('逐音记录').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      ForEach(entry.notes, (note: ArchivedNote, index: number) => {
        Row({ space: 8 }) {
          Text((index + 1) + '  ' + noteName(note.midi)).fontSize(14).fontWeight(FontWeight.Bold)
            .fontColor(Palette.strong).width(70)
          Text(describe(note)).layoutWeight(1).fontSize(14).lineHeight(21).fontColor(Palette.ink)
        }.width('100%')
      }, (_note: ArchivedNote, index: number) => entry.summary.id + '-' + index)
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16).backgroundColor('#FFFFFF').borderRadius(16)
    if (this.confirming) {
      Text('删除后这条记录将从统计中移除，无法恢复。原录音不受影响。').fontSize(14).fontColor('#8D343C')
      Row({ space: 10 }) {
        Button('取消').layoutWeight(1).backgroundColor(Palette.tint).fontColor(Palette.strong)
          .onClick(() => { this.confirming = false; })
        Button('确认删除').layoutWeight(1).backgroundColor('#8D343C').enabled(!this.busy)
          .onClick(() => this.remove(entry.summary.id))
      }
    } else {
      Button('删除本条记录').fontColor('#8D343C').backgroundColor('#F5F5F7')
        .onClick(() => { this.confirming = true; })
    }
  }

  build() {
    Column() {
      Column({ space: 12 }) {
        Row({ space: 12 }) {
          if (this.entryId) {
            Button('‹ 返回').height(40).fontSize(15).backgroundColor(Palette.tint).fontColor(Palette.strong)
              .onClick(() => { this.entryId = ''; })
          }
          Text(this.entryId ? '练习详情' : '记录').fontSize(this.entryId ? 22 : 28).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        }.width('100%')
        if (this.message) {
          Text(this.message).fontSize(14).fontColor('#8D343C')
          Button('重新加载').backgroundColor(Palette.strong).onClick(() => this.reload())
        }
        if (this.busy) {
          Text('正在读取记录…').fontSize(14).fontColor(Palette.muted)
        }
        Scroll(this.scroller) {
          Column({ space: 14 }) {
            if (this.selected) {
              this.detail(this.selected)
            } else if (!this.entryId) {
              this.listContent()
            }
          }.width('100%').padding({ bottom: 26 }).alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }
      .width('100%').layoutWeight(1).constraintSize({ maxWidth: 520 })
      .padding({ left: 16, right: 16, top: 18 })
    }.width('100%').height('100%').backgroundColor(Palette.page)
  }
}
