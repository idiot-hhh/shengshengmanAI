import { common } from '@kit.AbilityKit';
import { media } from '@kit.MediaKit';
import { DemoSong, SONGS, sampleFile } from '../model/DemoSong';
import { songScore } from '../model/FocusDrill';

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
          .fontColor('#5B398E')
        Column({ space: 4 }) {
          Text(song.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor('#241938')
          Text(song.focus).fontSize(13).fontColor('#62596B')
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
    .backgroundColor(index === this.selected ? '#EFE6FE' : '#FFFFFF')
    .border({ width: 1, color: index === this.selected ? '#B49AD9' : '#E8E0EB' })
    .accessibilityText(song.title + (index === this.selected ? '，已选中' : ''))
    .onClick(() => {
      if (index !== this.selected) {
        this.stopSample();
        this.selected = index;
        this.message = '';
      }
    })
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        Row() {
          Text('♪  声声慢 AI').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#5B398E')
          Blank()
          Button('练习历史  ›').fontSize(14).height(38).fontColor('#4D2C79').backgroundColor('#EDE3F9')
            .onClick(() => {
              this.stopSample();
              this.getUIContext().getRouter().pushUrl({ url: 'pages/HistoryPage' })
                .catch(() => { this.message = '无法打开练习历史，请重试。'; });
            })
        }.width('100%')
        Column({ space: 10 }) {
          Text('视唱练耳  ·  每日训练').fontSize(13).fontColor('#F5D99E')
          Text('听一句，唱一句')
            .fontSize(30).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          Text('先听标准音，再跟着曲线唱。唱完后，挑出最需要练的几个音慢练。')
            .fontSize(15).lineHeight(23).fontColor('#E9DDFB')
          Button('今日计划与成就  ›').height(40).fontSize(15).backgroundColor('#F5D99E').fontColor('#352064')
            .onClick(() => {
              this.stopSample();
              this.getUIContext().getRouter().pushUrl({ url: 'pages/DailyPage' })
                .catch(() => { this.message = '无法进入今日计划。'; });
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(22)
        .borderRadius(22)
        .backgroundColor('#352064')

        Column({ space: 10 }) {
          Text('选择曲目').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#241938')
          ForEach(SONGS, (song: DemoSong, index: number) => {
            this.songOption(song, index)
          }, (song: DemoSong) => song.id)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Button('试听与跟唱 · ' + SONGS[this.selected].title)
          .width('100%').height(52).backgroundColor('#563384')
          .onClick(() => {
            this.stopSample();
            this.getUIContext().getRouter().pushUrl({
              url: 'pages/ScorePage', params: { presetJson: JSON.stringify(songScore(SONGS[this.selected])) }
            }).catch(() => { this.message = '无法打开所选曲目。'; });
          })
        Button('音阶训练 · 录音与节拍器')
          .width('100%').height(48).backgroundColor('#155D56')
          .onClick(() => {
            this.stopSample();
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Index' })
              .catch(() => { this.message = '无法打开音阶练习'; });
          })
        Button('导入曲谱')
          .width('100%').height(48).fontSize(15).fontColor('#4D2C79')
          .backgroundColor('#EDE3F9')
          .onClick(() => {
            this.stopSample();
            this.getUIContext().getRouter().pushUrl({ url: 'pages/ScorePage' })
              .catch(() => { this.message = '暂时无法打开曲谱页，请重试。'; });
          })
        Text('体验逐音分析').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#241938')
        Text('使用合成音频，比较标准演唱和尾音偏低时的反馈。').fontSize(14).fontColor('#62596B')
        Row({ space: 8 }) {
          Button('标准音高')
            .layoutWeight(1).height(44)
            .fontColor(this.flatEnding ? '#4D2C79' : '#FFFFFF')
            .backgroundColor(this.flatEnding ? '#EDE3F9' : '#563384')
            .onClick(() => {
              this.stopSample();
              this.flatEnding = false;
              this.message = '';
            })
          Button('尾音偏低')
            .layoutWeight(1).height(44)
            .fontColor(this.flatEnding ? '#FFFFFF' : '#4D2C79')
            .backgroundColor(this.flatEnding ? '#563384' : '#EDE3F9')
            .onClick(() => {
              this.stopSample();
              this.flatEnding = true;
              this.message = '';
            })
        }
        .width('100%')
        Button(this.playing ? '停止播放' : '试听所选样本')
          .width('100%').height(48).fontSize(15).fontColor('#4D2C79')
          .backgroundColor('#EDE3F9')
          .onClick(() => { this.playSample(); })
        Button('分析测试样本  →')
          .width('100%').height(52).fontSize(16).fontWeight(FontWeight.Medium)
          .backgroundColor('#563384').fontColor('#FFFFFF')
          .onClick(() => {
            this.stopSample();
            this.getUIContext().getRouter().pushUrl({
              url: 'pages/ResultPage',
              params: { songId: SONGS[this.selected].id, flatEnding: this.flatEnding }
            }).catch(() => { this.message = '暂时无法打开结果页，请重试。'; });
          })
        if (this.message.length > 0) {
          Text(this.message).fontSize(13).fontColor('#8D343C')
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 480 })
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 22, right: 22, top: 26, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .backgroundColor('#F8F5EF')
    .scrollBar(BarState.Off)
  }
}
