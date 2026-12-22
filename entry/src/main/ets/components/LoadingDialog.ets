/**
 * 官方加载覆盖层：80px loading.gif + 下方“加载中...”，无卡片背景。
 *
 * 放在页面内容层的 Stack 中；hitTestBehavior(None) 保证触摸穿透到下方滚动。
 */
@Component
export struct LoadingDialog {
  message: ResourceStr = $r('app.string.comic_loading');

  build() {
    Column({ space: 8 }) {
      Image($r('app.media.loading'))
        .width(80)
        .height(80)
        .objectFit(ImageFit.Contain)
        .draggable(false)
        .alt('loading')

      Text(this.message)
        .fontSize(16)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width(120)
    .padding(12)
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(Color.Transparent)
    .hitTestBehavior(HitTestMode.None)
  }
}
