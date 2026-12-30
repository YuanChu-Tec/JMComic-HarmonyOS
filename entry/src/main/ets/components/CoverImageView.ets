import { image } from '@kit.ImageKit';

/** 通用封面显示：图片 + 自由覆盖层；圆角与外层裁切由宿主组件负责 */
@Component
export struct CoverImageView {
  @Prop src: ResourceStr = '';
  @Require viewWidth: Length = '100%';
  @Require viewHeight: Length = '100%';
  imageAlt: string = '';
  onImageClick?: () => void;

  @Builder
  EmptyOverlay() {
  }

  @BuilderParam coverOverlay: () => void = this.EmptyOverlay;

  /** 本地 file:// 封面解码后的 PixelMap；网络 URL 直接交给 Image 加载 */
  @State localPixelMap: image.PixelMap | undefined = undefined;
  /** 仅记录加载失败的具体 src，换 src 后自动恢复 */
  @State failedSrc: string = '';
  private loadSeq: number = 0;

  aboutToAppear(): void {
    this.loadLocalCover();
  }

  build() {
    Stack() {
      if (this.isLocalSrc()) {
        // 本地封面必须走 PixelMap：file:// 字符串交给 Image 会被当成资源 ID 解析失败，
        // 且失败的 Image 节点会保留上一张位图。解码完成前只渲染占位块，避免复用同一 Image 节点。
        if (this.localPixelMap !== undefined) {
          Image(this.localPixelMap)
            .alt(this.imageAlt)
            .width(this.viewWidth)
            .height(this.viewHeight)
            .objectFit(ImageFit.Cover)
            .onClick(() => {
              if (this.onImageClick !== undefined) {
                this.onImageClick();
              }
            })
        } else if (this.src === this.failedSrc) {
          this.DefaultCover()
        } else {
          Column()
            .width(this.viewWidth)
            .height(this.viewHeight)
            .backgroundColor($r('app.color.page_alt'))
            .onClick(() => {
              if (this.onImageClick !== undefined) {
                this.onImageClick();
              }
            })
        }
      } else {
        Image(this.currentSrc())
          .alt(this.imageAlt)
          .width(this.viewWidth)
          .height(this.viewHeight)
          .objectFit(ImageFit.Cover)
          .onError(() => {
            if (typeof this.src === 'string' && this.src.length > 0) {
              this.failedSrc = this.src;
            }
          })
          .onClick(() => {
            if (this.onImageClick !== undefined) {
              this.onImageClick();
            }
          })
      }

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

  @Builder
  DefaultCover() {
    Image($r('app.media.cover_default'))
      .width(this.viewWidth)
      .height(this.viewHeight)
      .objectFit(ImageFit.Cover)
      .onClick(() => {
        if (this.onImageClick !== undefined) {
          this.onImageClick();
        }
      })
  }

  private isLocalSrc(): boolean {
    return typeof this.src === 'string' && this.src.startsWith('file://');
  }

  /**
   * ComicLibrary 返回的是应用沙箱内的 file:// 路径，ArkUI Image 直接传该字符串会
   * 被当成资源 ID 解析（GetAsset failed / No asset data），必须先解成 PixelMap。
   */
  private loadLocalCover(): void {
    let seq = ++this.loadSeq;
    this.localPixelMap = undefined;
    if (!this.isLocalSrc()) {
      return;
    }
    let srcStr = this.src as string;
    let path = srcStr.slice('file://'.length);
    try {
      image.createImageSource(path).createPixelMap()
        .then((pixelMap: image.PixelMap) => {
          if (seq === this.loadSeq) {
            this.localPixelMap = pixelMap;
          }
        })
        .catch((err: Error) => {
          console.warn(`[CoverImageView] decode local cover failed ${path}: ${JSON.stringify(err)}`);
          if (seq === this.loadSeq) {
            this.failedSrc = srcStr;
          }
        });
    } catch (err) {
      console.warn(`[CoverImageView] createImageSource failed ${path}: ${JSON.stringify(err)}`);
      this.failedSrc = srcStr;
    }
  }

  private currentSrc(): ResourceStr {
    if (typeof this.src === 'string') {
      if (this.src.trim().length === 0 || this.src === this.failedSrc) {
        return $r('app.media.cover_default');
      }
    }
    return this.src;
  }
}
