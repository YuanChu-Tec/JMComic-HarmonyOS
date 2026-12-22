/** 通用封面显示：图片 + 自由覆盖层；圆角与外层裁切由宿主组件负责 */
@Reusable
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

  @State imageSrc: ResourceStr = $r('app.media.cover_default');
  @State usingFallback: boolean = true;

  aboutToAppear(): void {
    this.syncImageSrc();
  }

  aboutToReuse(params: ESObject): void {
    this.src = params.src as ResourceStr;
    this.viewWidth = params.viewWidth as Length;
    this.viewHeight = params.viewHeight as Length;
    this.imageAlt = params.imageAlt as string;
    this.onImageClick = params.onImageClick as (() => void) | undefined;
    this.coverOverlay = params.coverOverlay as () => void;
    this.syncImageSrc();
  }

  aboutToRecycle(): void {
    this.onImageClick = undefined;
    this.coverOverlay = this.EmptyOverlay;
    this.imageSrc = $r('app.media.cover_default');
    this.usingFallback = true;
  }

  build() {
    Stack() {
      Image(this.imageSrc)
        .alt(this.imageAlt)
        .width(this.viewWidth)
        .height(this.viewHeight)
        .objectFit(ImageFit.Cover)
        .onError(() => {
          if (!this.usingFallback) {
            this.usingFallback = true;
            this.imageSrc = $r('app.media.cover_default');
          }
        })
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

  private syncImageSrc(): void {
    if (typeof this.src === 'string' && this.src.trim().length === 0) {
      this.imageSrc = $r('app.media.cover_default');
      this.usingFallback = true;
      return;
    }
    this.imageSrc = this.src;
    this.usingFallback = false;
  }
}
