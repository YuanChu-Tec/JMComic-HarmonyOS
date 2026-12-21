/** 通用封面显示：图片 + 自由覆盖层；圆角与外层裁切由宿主组件负责 */
@Component
export struct CoverImageView {
  @Require src: ResourceStr = '';
  @Require viewWidth: Length = '100%';
  @Require viewHeight: Length = '100%';
  imageAlt: string = '';
  onImageClick?: () => void;

  @Builder
  EmptyOverlay() {
  }

  @BuilderParam coverOverlay: () => void = this.EmptyOverlay;

  build() {
    Stack() {
      Image(this.src)
        .alt(this.imageAlt)
        .width(this.viewWidth)
        .height(this.viewHeight)
        .objectFit(ImageFit.Cover)
        .onClick(() => {
          if (this.onImageClick !== undefined) {
            this.onImageClick();
          }
        })

      Stack() {
        this.coverOverlay()
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width(this.viewWidth)
    .height(this.viewHeight)
  }
}
