import { CoverImageView } from './CoverImageView';

/** 竖版内容卡：封面 + 标题 + 简介 + 自定义信息区；封面圆角由本卡片控制 */
@Reusable
@Component
export struct CoverContentCardView {
  @Require src: ResourceStr = '';
  @Require viewWidth: Length = '100%';
  @Require viewHeight: Length = '100%';
  @Require title: string = '';
  description: string = '';
  imageAlt: string = '';
  onCoverClick?: () => void;
  onTitleClick?: () => void;
  onDescriptionClick?: () => void;

  @Builder
  EmptyBuilder() {
  }

  @BuilderParam meta: () => void = this.EmptyBuilder;
  @BuilderParam coverOverlay: () => void = this.EmptyBuilder;

  aboutToReuse(params: ESObject): void {
    this.src = params.src as ResourceStr;
    this.viewWidth = params.viewWidth as Length;
    this.viewHeight = params.viewHeight as Length;
    this.title = params.title as string;
    this.description = params.description as string;
    this.imageAlt = params.imageAlt as string;
    this.onCoverClick = params.onCoverClick as (() => void) | undefined;
    this.onTitleClick = params.onTitleClick as (() => void) | undefined;
    this.onDescriptionClick = params.onDescriptionClick as (() => void) | undefined;
    this.meta = params.meta as () => void;
    this.coverOverlay = params.coverOverlay as () => void;
  }

  aboutToRecycle(): void {
    this.onCoverClick = undefined;
    this.onTitleClick = undefined;
    this.onDescriptionClick = undefined;
    this.meta = this.EmptyBuilder;
    this.coverOverlay = this.EmptyBuilder;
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
      .borderRadius(8)
      .clip(true)
      .backgroundColor($r('app.color.bg_secondary'))

      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxLines(2)
        .lineHeight(24)
        .margin({ top: 8 })
        .width(this.viewWidth)
        .constraintSize({ minHeight: 48 })
        .onClick(() => {
          if (this.onTitleClick !== undefined) {
            this.onTitleClick();
          }
        })

      if (this.description.length > 0) {
        Text(this.description)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .maxLines(2)
          .lineHeight(20)
          .margin({ top: 4 })
          .width(this.viewWidth)
          .onClick(() => {
            if (this.onDescriptionClick !== undefined) {
              this.onDescriptionClick();
            }
          })
      }

      this.meta()
    }
    .width(this.viewWidth)
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
  }
}
