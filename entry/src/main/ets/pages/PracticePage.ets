import { practiceOption } from '../components/PracticeCards';
import { DailyPage } from './DailyPage';
import { HistoryPage } from './HistoryPage';
import { Palette, PracticeNav } from '../components/PracticeNav';
import { loadToday } from '../model/Today';
import { PracticeSummary } from '../model/PracticeHistory';
import { common } from '@kit.AbilityKit';
import { media } from '@kit.MediaKit';
import { DemoSong, SONGS, sampleFile } from '../model/DemoSong';
import { songScore } from '../model/FocusDrill';

interface PracticeRoute {
  presetJson?: string;
}

@Entry
@Component
struct PracticePage {
  @State selected: number = 0;
  @State flatEnding: boolean = false;
  @State playing: boolean = false;
  @State message: string = '';
  private player?: media.AVPlayer;
  private playbackRequest: number = 0;
  private audioFile: string = '';
  private releasePending: Promise<void> = Promise.resolve();

  aboutToDisappear(): void {
    this.stopSample();
  }

  onPageHide(): void {
    this.revision++;
    this.stopSample();
  }

  private stopSample(): void {
    this.playbackRequest++;
    const player = this.player;
    const audioFile = this.audioFile;
    this.player = undefined;
    this.audioFile = '';
    this.playing = false;
    if (player) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.releasePending = player.release().finally(() => {
        if (audioFile) {
          context.resourceManager.closeRawFdSync(audioFile);
        }
      }).catch(() => {});
    }
  }

  private async playSample(): Promise<void> {
    if (this.playing) {
      this.stopSample();
      return;
    }
    const request = ++this.playbackRequest;
    const file = sampleFile(SONGS[this.selected], this.flatEnding);
    this.message = '';
    this.playing = true;
    try {
      await this.releasePending;
      if (request !== this.playbackRequest) {
        return;
      }
      const player = await media.createAVPlayer();
      if (request !== this.playbackRequest) {
        await player.release();
        return;
      }
      this.player = player;
      player.on('stateChange', (state) => {
        if (request !== this.playbackRequest) {
          return;
        }
        if (state === 'initialized') {
          player.prepare().catch(() => this.failPlayback(request));
        } else if (state === 'prepared') {
          player.play().catch(() => this.failPlayback(request));
        } else if (state === 'completed') {
          this.stopSample();
        }
      });
      player.on('error', () => this.failPlayback(request));
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const source = context.resourceManager.getRawFdSync(file);
      this.audioFile = file;
      player.fdSrc = { fd: source.fd, offset: source.offset, length: source.length };
    } catch (_) {
      this.failPlayback(request);
    }
  }

  private failPlayback(request: number): void {
    if (request === this.playbackRequest) {
      this.stopSample();
      this.message = '示例音频播放失败，仍可查看练习结果。';
    }
  }

  @Builder
  songOption(song: DemoSong, index: number) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Text(index === this.selected ? '●' : '○')
          .fontSize(18)
          .fontColor('#007A4B')
        Column({ space: 4 }) {
          Text(song.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor('#1D1D1F')
          Text(song.focus).fontSize(13).fontColor('#686C73')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    }
    .width('100%')
    .height(66)
    .borderRadius(16)
    .backgroundColor(index === this.selected ? '#EAF7F0' : '#FFFFFF')
    .border({ width: 1, color: index === this.selected ? '#009D60' : '#E5E5EA' })
    .accessibilityText(song.title + (index === this.selected ? '，已选中' : ''))
    .onClick(() => {
      if (index !== this.selected) {
        this.stopSample();
        this.selected = index;
        this.message = '';
      }
    })
  }

  @State private panel: string = 'home';
  @State private done: number = 0;
  @State private total: number = 0;
  @State private latest?: PracticeSummary = undefined;
  @State private loading: boolean = true;
  @State private failed: boolean = false;
  @State private narrow: boolean = false;
  private revision: number = 0;
  @State private tab: number = 0;
  @State private epoch: number = 0;
  @State private entryId: string = '';
  @State private imported: boolean = false;
  private resumePlan: boolean = false;

  private switchTab(index: number, resume: boolean = false, id: string = ''): void {
    if (index === this.tab) return;
    this.stopSample();
    this.revision++;
    this.resumePlan = resume;
    this.entryId = id;
    if (id) this.imported = false;
    this.tab = index;
    if (index === 0) this.refresh();
  }

  onPageShow(): void {
    if (this.tab === 0) this.refresh();
    else this.epoch++;
  }

  private async refresh(): Promise<void> {
    const rev = ++this.revision;
    this.loading = true;
    this.failed = false;
    try {
      const data = await loadToday(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (rev !== this.revision) return;
      this.done = data.done.filter(v => v).length;
      this.total = data.done.length;
      let newest: PracticeSummary | undefined = undefined;
      for (const item of data.all) {
        if (!newest || item.atMs > newest.atMs) newest = item;
      }
      this.latest = newest;
    } catch (_) {
      this.failed = true;
    } finally {
      if (rev === this.revision) this.loading = false;
    }
  }

  private go(url: string, params?: PracticeRoute): void {
    this.stopSample();
    this.message = '';
    this.getUIContext().getRouter().pushUrl({ url: url, params: params })
      .catch(() => { this.message = '页面打开失败，请重试。'; });
  }

  private showPanel(panel: string): void {
    this.stopSample();
    this.message = '';
    this.panel = panel;
  }

  onBackPress(): boolean {
    if (this.entryId) {
      this.entryId = '';
      return true;
    }
    if (this.panel === 'home') return false;
    this.showPanel('home');
    return true;
  }

  @Builder
  shortcut(label: string, icon: Resource, action: () => void) {
    Row({ space: 8 }) {
      Image(icon).width(34).height(34).padding(6).borderRadius(11).backgroundColor(Palette.tint)
      Text(label).layoutWeight(1).fontSize(15).fontColor(Palette.ink).fontWeight(FontWeight.Medium)
      Text('›').fontSize(22).fontColor(Palette.ink)
    }.width('100%').constraintSize({ minHeight: 58 }).padding({ left: 11, right: 12, top: 8, bottom: 8 })
    .backgroundColor(Color.White).borderRadius(16).shadow({ radius: 12, color: '#09154837', offsetY: 4 })
    .onClick(action).accessibilityGroup(true)
  }

  @Builder
  heading(title: string, link: string, index: number) {
    Row() {
      Text(title).layoutWeight(1).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text(link + '  ›').fontSize(14).fontColor(Palette.muted).height(44).onClick(() => this.switchTab(index))
    }.width('100%').margin({ top: 10 })
  }

  @Builder
  planCard() {
    Row({ space: 12 }) {
      Stack() {
        Progress({ value: this.done, total: this.total, type: ProgressType.Ring })
          .color(Palette.green).backgroundColor('#EBEEEE').width(58).height(58).style({ strokeWidth: 5 })
        Text(this.done + '/' + this.total).fontSize(14).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      }
      Column({ space: 4 }) {
        Text('今日训练进度').fontSize(15).fontColor(Palette.ink).fontWeight(FontWeight.Bold)
        Text(this.narrow ? '已完成 ' + this.done + ' 项' : '完成 ' + this.done + ' 项，共 ' + this.total + ' 项').fontSize(13).fontColor(Palette.muted)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(this.done === this.total ? '已完成' : this.done ? '继续练习' : '开始练习')
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor(Palette.strong)
        .padding({ top: 10, bottom: 10, left: 12, right: 12 }).backgroundColor(Palette.tint).borderRadius(22)
    }.width('100%').padding(12).backgroundColor(Color.White).borderRadius(16)
    .accessibilityGroup(true).onClick(() => this.switchTab(1, this.done < this.total))
  }

  private detail(item: PracticeSummary): string {
    const date = new Date(item.atMs);
    const time = (date.getMonth() + 1) + '月' + date.getDate() + '日 ' +
      date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
    return (item.pitch === null ? item.kind : '音准 ' + item.pitch + ' 分') + ' · ' + time;
  }

  @Builder
  recent(item: PracticeSummary) {
    Row({ space: 12 }) {
      Image($r('app.media.ui_song')).width(44).height(44).padding(10).backgroundColor(Palette.tint).borderRadius(11)
      Column({ space: 5 }) {
        Text(item.title).fontSize(16).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        Text(this.detail(item)).fontSize(13).fontColor(Palette.muted)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(22).fontColor(Palette.ink)
    }.width('100%').padding(15).borderRadius(16).backgroundColor(Color.White).accessibilityGroup(true)
    .onClick(() => this.switchTab(2, false, item.id))
  }

  @Builder
  home() {
    Text('练习').fontSize(28).fontWeight(FontWeight.Bold).fontColor(Palette.ink).margin({ bottom: 16 })
    Stack({ alignContent: Alignment.Start }) {
      Image($r('app.media.ui_wave')).width('100%').height(156).objectFit(ImageFit.Fill)
      Column({ space: 8 }) {
      Text('开始练习').fontSize(26).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text('选择曲目，开始练唱').fontSize(15).fontColor('#346655')
      Button('选择曲目  →').backgroundColor(Palette.strong).fontColor(Color.White)
        .fontSize(15).height(40).padding({ left: 22, right: 22 }).margin({ top: 6 })
        .onClick(() => this.showPanel('songs'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(19)
    }.width('100%').borderRadius(21).clip(true)
    .linearGradient({ angle: 110, colors: [['#E0F7EA', 0], ['#8FE3C1', 1]] })

    Text('训练方式').fontSize(18).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      .margin({ top: 22, bottom: 10 })
    if (this.narrow) {
      this.shortcut('练唱曲目', $r('app.media.ui_song'), () => this.showPanel('songs'))
      Column().height(9)
      this.shortcut('音阶训练', $r('app.media.ui_scale'), () => this.go('pages/Index'))
    } else {
      Row({ space: 10 }) {
        Column() {
          this.shortcut('练唱曲目', $r('app.media.ui_song'), () => this.showPanel('songs'))
        }.layoutWeight(1)
        Column() {
          this.shortcut('音阶训练', $r('app.media.ui_scale'), () => this.go('pages/Index'))
        }.layoutWeight(1)
      }.width('100%')
    }
    Column() {
      this.shortcut('导入曲谱', $r('app.media.ui_sheet'), () => this.go('pages/ScorePage'))
    }.width('100%').margin({ top: 9 })

    this.heading('今日计划', '查看全部', 1)
    if (this.loading || this.failed) {
      this.placeholder()
    } else if (this.total > 0) {
      this.planCard()
    } else {
      Text('暂无训练任务').fontColor(Palette.muted)
    }
    this.heading('最近练习', '查看更多', 2)
    if (this.loading || this.failed) {
      this.placeholder()
    } else if (this.latest) {
      this.recent(this.latest)
    } else {
      this.shortcut('暂无记录，去练第一首歌', $r('app.media.ui_record'), () => this.showPanel('songs'))
    }
    Text('体验示例  ›').fontColor(Palette.muted).fontSize(14).height(48)
      .onClick(() => this.showPanel('samples'))
  }

  @Builder
  placeholder() {
    Text(this.loading ? '正在读取…' : '暂时无法读取，点击重试').width('100%').padding(18)
      .fontSize(14).fontColor(Palette.muted).backgroundColor(Color.White).borderRadius(14)
      .onClick(() => { if (!this.loading) this.refresh(); })
  }

  @Builder
  selection() {
    Text('‹  返回').height(44).fontSize(16).fontColor(Palette.strong).onClick(() => this.showPanel('home'))
    Text(this.panel === 'songs' ? '选择曲目' : '体验示例').fontColor(Palette.ink)
      .fontSize(26).fontWeight(FontWeight.Bold).margin({ bottom: 12 })
    Column({ space: 12 }) {
      if (this.panel === 'songs') {
        Text('内置曲目').fontColor(Palette.muted).fontSize(14)
        ForEach(SONGS, (song: DemoSong) => {
          practiceOption($r('app.media.ui_song'), song.title,
            song.focus + ' · ' + songScore(song).bpm + ' BPM', () =>
            this.go('pages/ScorePage', { presetJson: JSON.stringify(songScore(song)) }))
        }, (song: DemoSong) => song.id)
        Button('＋ 导入曲谱').width('100%').height(48).backgroundColor(Palette.strong)
          .onClick(() => this.go('pages/ScorePage'))
      } else {
        Text('合成音频仅供体验，不计入练习记录和成就。').fontColor(Palette.muted).fontSize(14)
        ForEach(SONGS, (song: DemoSong, index: number) => {
          this.songOption(song, index)
        }, (song: DemoSong) => song.id)
        Row({ space: 8 }) {
          Button('标准音高')
            .layoutWeight(1).height(44)
            .fontColor(this.flatEnding ? '#007A4B' : '#FFFFFF')
            .backgroundColor(this.flatEnding ? '#EAF7F0' : '#007A4B')
            .onClick(() => {
              this.stopSample();
              this.flatEnding = false;
              this.message = '';
            })
          Button('尾音偏低')
            .layoutWeight(1).height(44)
            .fontColor(this.flatEnding ? '#FFFFFF' : '#007A4B')
            .backgroundColor(this.flatEnding ? '#007A4B' : '#EAF7F0')
            .onClick(() => {
              this.stopSample();
              this.flatEnding = true;
              this.message = '';
            })
        }
        .width('100%')
        Button(this.playing ? '停止播放' : '试听所选样本')
          .width('100%').height(48).fontSize(15).fontColor('#007A4B')
          .backgroundColor('#EAF7F0')
          .onClick(() => { this.playSample(); })
        Button('分析测试样本  →')
          .width('100%').height(52).fontSize(16).fontWeight(FontWeight.Medium)
          .backgroundColor('#007A4B').fontColor('#FFFFFF')
          .onClick(() => {
            this.stopSample();
            this.getUIContext().getRouter().pushUrl({
              url: 'pages/ResultPage',
              params: { songId: SONGS[this.selected].id, flatEnding: this.flatEnding }
            }).catch(() => { this.message = '暂时无法打开结果页，请重试。'; });
          })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.tab === 1) {
        DailyPage({ epoch: this.epoch, resumePlan: this.resumePlan }).layoutWeight(1)
      } else if (this.tab === 2) {
        HistoryPage({ epoch: this.epoch, imported: $imported, entryId: $entryId,
          practice: () => this.switchTab(0) }).layoutWeight(1)
      } else {
        Scroll() {
          Column() {
            if (this.panel === 'home') {
              this.home()
            } else {
              this.selection()
            }
            if (this.message) {
              Text(this.message).fontSize(14).fontColor('#963D3D')
            }
          }.width('100%').constraintSize({ maxWidth: 520 }).alignItems(HorizontalAlign.Start)
          .padding({ left: 16, right: 16, top: 18, bottom: 16 })
          .onAreaChange((_, area) => { this.narrow = Number(area.width) < 352; })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }
      if (this.panel === 'home' && !this.entryId) {
        PracticeNav({ active: this.tab, select: (index: number) => this.switchTab(index) })
      }
    }.height('100%').width('100%').backgroundColor(Palette.page)
  }
}
