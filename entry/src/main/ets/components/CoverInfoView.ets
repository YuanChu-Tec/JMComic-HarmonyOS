import { CoverImageView } from './CoverImageView';

/** 封面 + 标题/作者：各区域点击自行绑定，封面圆角由本卡片控制 */
@Reusable
@Component
export struct CoverInfoView {
  @Require src: ResourceStr = '';
  @Require viewWidth: Length = '100%';
  @Require viewHeight: Length = '100%';
  @Require title: string = '';
  author: string = '';
  imageAlt: string = '';
  onCoverClick?: () => void;
  onTitleClick?: () => void;
  onAuthorClick?: () => void;

  @Builder
  EmptyOverlay() {
  }

  @BuilderParam coverOverlay: () => void = this.EmptyOverlay;

  aboutToReuse(params: ESObject): void {
    this.src = params.src as ResourceStr;
    this.viewWidth = params.viewWidth as Length;
    this.viewHeight = params.viewHeight as Length;
    this.title = params.title as string;
    this.author = params.author as string;
    this.imageAlt = params.imageAlt as string;
    this.onCoverClick = params.onCoverClick as (() => void) | undefined;
    this.onTitleClick = params.onTitleClick as (() => void) | undefined;
    this.onAuthorClick = params.onAuthorClick as (() => void) | undefined;
    this.coverOverlay = params.coverOverlay as () => void;
  }

  aboutToRecycle(): void {
    this.onCoverClick = undefined;
    this.onTitleClick = undefined;
    this.onAuthorClick = undefined;
    this.coverOverlay = this.EmptyOverlay;
  }

  build() {
    Column() {
      Stack() {
        CoverImageView({
          src: this.src,
          imageAlt: this.imageAlt,
          viewWidth: this.viewWidth,
          viewHeight: this.viewHeight,
          onImageClick: () => {
            if (this.onCoverClick !== undefined) {
              this.onCoverClick();
            }
          },
          coverOverlay: () => {
            this.coverOverlay()
          }
        })
      }
      .width(this.viewWidth)
      .height(this.viewHeight)
      .borderRadius(6) // 官方 rounded-md
      .clip(true)
      .backgroundColor($r('app.color.page_alt'))

      Text(this.title)
        .fontSize(14)
        .fontColor($r('app.color.fg'))
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxLines(1)
        .lineHeight(20)                    // 官方 body 14px/20px
        .padding({ top: 5, bottom: 5 })    // 官方 py-2（根字号 10px）
        .width('100%')
        .onClick(() => {
          if (this.onTitleClick !== undefined) {
            this.onTitleClick();
          }
        })

      Text(this.author)
        .fontSize(12.8)
        .fontColor($r('app.color.lgy'))
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxLines(1)
        .lineHeight(19.2)
        .height(19.2)
        .width('100%')
        .onClick(() => {
          if (this.onAuthorClick !== undefined) {
            this.onAuthorClick();
          }
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
  }
}
