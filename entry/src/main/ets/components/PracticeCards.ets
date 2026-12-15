import { Palette } from './PracticeNav';

@Builder
export function practiceOption(icon: Resource, title: string, hint: string, action: () => void) {
  Row({ space: 13 }) {
    Image(icon).width(44).height(44).padding(10).backgroundColor(Palette.tint).borderRadius(14)
    Column({ space: 5 }) {
      Text(title).fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text(hint).fontSize(13).fontColor(Palette.muted).lineHeight(19)
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    Text('›').fontSize(24).fontColor(Palette.strong)
  }.width('100%').padding(16).backgroundColor(Color.White).borderRadius(18)
  .shadow({ radius: 12, color: '#09154837', offsetY: 4 }).accessibilityGroup(true).onClick(action)
}

@Component
export struct ScoreHeading {
  @Prop title: string;
  @Prop bpm: number;
  @Prop duration: number;
  @Prop keyLabel: string;

  build() {
    Column({ space: 10 }) {
      Text(this.keyLabel).fontColor('#B5F6D9').fontSize(14).fontWeight(FontWeight.Medium)
      Text(this.title).fontColor(Color.White).fontSize(25).fontWeight(FontWeight.Bold)
      Text(this.bpm + ' BPM    ·    ' + this.duration.toFixed(2) + ' 秒').fontColor('#E1FFF0').fontSize(15)
    }.width('100%').padding(20).borderRadius(20).alignItems(HorizontalAlign.Start)
    .linearGradient({ angle: 115, colors: [['#093E36', 0], ['#11845E', 1]] })
  }
}
