import { CoverImageView } from './CoverImageView';

/** 封面 + 标题/作者：各区域点击自行绑定，封面圆角由本卡片控制 */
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
        .fontColor($r('app.color.text_primary'))
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxLines(1)
        .lineHeight(24)
        .padding({ top: 8, bottom: 8 })
        .width('100%')
        .onClick(() => {
          if (this.onTitleClick !== undefined) {
            this.onTitleClick();
          }
        })

      if (this.author.length > 0) {
        Text(this.author)
          .fontSize(12.8)
          .fontColor($r('app.color.text_tertiary'))
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .maxLines(1)
          .lineHeight(19.2)
          .width('100%')
          .onClick(() => {
            if (this.onAuthorClick !== undefined) {
              this.onAuthorClick();
            }
          })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
  }
}
