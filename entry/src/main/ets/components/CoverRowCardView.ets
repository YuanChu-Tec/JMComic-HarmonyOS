import { CoverImageView } from './CoverImageView';

/** 横版列表卡：左侧封面 + 右侧文本/操作区；封面圆角由本卡片控制 */
@Reusable
@Component
export struct CoverRowCardView {
  @Require src: ResourceStr = '';
  @Require coverWidth: Length = 104;
  @Require coverHeight: Length = 139;
  @Require title: string = '';
  subtitle: string = '';
  cardWidth: Length = '100%';
  imageAlt: string = '';
  onCoverClick?: () => void;
  onTitleClick?: () => void;
  onSubtitleClick?: () => void;

  @Builder
  EmptyBuilder() {
  }

  @BuilderParam actions: () => void = this.EmptyBuilder;
  @BuilderParam coverOverlay: () => void = this.EmptyBuilder;

  aboutToReuse(params: ESObject): void {
    this.src = params.src as ResourceStr;
    this.coverWidth = params.coverWidth as Length;
    this.coverHeight = params.coverHeight as Length;
    this.title = params.title as string;
    this.subtitle = params.subtitle as string;
    this.cardWidth = params.cardWidth as Length;
    this.imageAlt = params.imageAlt as string;
    this.onCoverClick = params.onCoverClick as (() => void) | undefined;
    this.onTitleClick = params.onTitleClick as (() => void) | undefined;
    this.onSubtitleClick = params.onSubtitleClick as (() => void) | undefined;
    this.actions = params.actions as () => void;
    this.coverOverlay = params.coverOverlay as () => void;
  }

  aboutToRecycle(): void {
    this.onCoverClick = undefined;
    this.onTitleClick = undefined;
    this.onSubtitleClick = undefined;
    this.actions = this.EmptyBuilder;
    this.coverOverlay = this.EmptyBuilder;
  }

  build() {
    Row() {
      Stack() {
        CoverImageView({
          src: this.src,
          imageAlt: this.imageAlt,
          viewWidth: this.coverWidth,
          viewHeight: this.coverHeight,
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
      .width(this.coverWidth)
      .height(this.coverHeight)
      .borderRadius(8)
      .clip(true)
      .backgroundColor($r('app.color.bg_secondary'))

      Column() {
        Column() {
          Text(this.title)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .maxLines(2)
            .lineHeight(20)
            .width('100%')
            .onClick(() => {
              if (this.onTitleClick !== undefined) {
                this.onTitleClick();
              }
            })

          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(14)
              .fontColor($r('app.color.text_tertiary'))
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .maxLines(1)
              .lineHeight(18)
              .margin({ top: 4 })
              .width('100%')
              .onClick(() => {
                if (this.onSubtitleClick !== undefined) {
                  this.onSubtitleClick();
                }
              })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        this.actions()
      }
      .height(this.coverHeight)
      .layoutWeight(1)
      .margin({ left: 12 })
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth)
    .alignItems(VerticalAlign.Top)
  }
}
