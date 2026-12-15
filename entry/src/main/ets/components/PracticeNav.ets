export class Palette {
  static readonly page: string = '#F4F7F6';
  static readonly ink: string = '#122C26';
  static readonly muted: string = '#686C73';
  static readonly green: string = '#009D60';
  static readonly strong: string = '#007A4B';
  static readonly tint: string = '#EAF7F0';
}

@Component
export struct PracticeNav {
  @Prop active: number;
  select: (index: number) => void = () => {};

  @Builder
  tab(index: number, label: string, icon: Resource, muted: Resource) {
    Column({ space: 4 }) {
      Image(this.active === index ? icon : muted).width(23).height(23)
      Text(label).fontSize(12).fontWeight(FontWeight.Medium)
        .fontColor(this.active === index ? Palette.strong : Palette.muted)
    }.layoutWeight(1).padding({ top: 10, bottom: 9 })
    .accessibilityGroup(true).accessibilityText(label + (this.active === index ? '，已选中' : ''))
    .onClick(() => this.select(index))
  }

  build() {
    Column() {
      Divider().color('#E5E5EA')
      Row() {
        this.tab(0, '练习', $r('app.media.ui_practice'), $r('app.media.ui_practice_muted'))
        this.tab(1, '计划', $r('app.media.ui_plan'), $r('app.media.ui_plan_muted'))
        this.tab(2, '记录', $r('app.media.ui_record'), $r('app.media.ui_record_muted'))
      }.width('100%').constraintSize({ maxWidth: 520 })
    }.width('100%').backgroundColor(Color.White)
  }
}
