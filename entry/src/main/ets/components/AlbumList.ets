/**
 * 统一的漫画列表组件（对齐官方 ComicList / 模块 59491）。
 *
 * 页面只负责取数据并传入 items，标题行、卡片、角标、点击与分页/滚动都由这里决定：
 * - 标题行：官方 `flex justify-between items-center mt-3 p-2`（上 20、下 8、左右 8）
 * - 卡片：CoverInfoView（封面 + 标题 + 作者）
 * - 角标：收藏（右下）、更新（右上，id=26 分区）
 * - 变体：Grid（分页/滚动网格，走 PagedGridList）、Rail（横滑一行）
 */

import { AlbumViewModel } from '../models/Album';
import { CoverInfoView } from './CoverInfoView';
import { CoverContentCardView } from './CoverContentCardView';
import { PagedGridList } from './PagedGridList';

export enum AlbumListVariant {
  Grid = 0,
  Rail = 1
}

@Component
export struct AlbumList {
  /** 标题；空串则不渲染标题行 */
  @Prop title: ResourceStr = '';
  @Prop items: AlbumViewModel[] = [];
  @Prop variant: AlbumListVariant = AlbumListVariant.Grid;
  /** Grid 列数 */
  @Prop columns: number = 3;
  /** Rail 卡宽；0 表示按容器自适应 */
  @Prop cardWidth: number = 0;
  @Prop coverHeight: number = 171;
  /** 标题行右侧“查看更多” */
  @Prop showMore: boolean = false;
  /** 封面右下收藏角标 */
  @Prop showMark: boolean = false;
  @Prop favoritedIds: number[] = [];
  /** 封面左下点赞角标 */
  @Prop showLike: boolean = false;
  @Prop likedIds: number[] = [];
  /** 角标所需的状态（由页面以纯数据传入，避免 @BuilderParam 跨层丢 this） */
  @Prop showUpdate: boolean = false;
  @Prop updatedIds: number[] = [];
  /** 卡片形态：0 默认（封面+标题+作者）、1 搜索结果（封面+标题+作者/播放量） */
  @Prop cardKind: number = 0;
  /** 网格底部加载中（代替 footerBuilder，避免同样的 this 绑定问题） */
  @Prop footerLoading: boolean = false;

  // ── Grid 引擎参数 ──
  @Prop dataVersion: number = 0;
  @Prop useOwnScroll: boolean = false;
  @Prop scrollMode: boolean = true;
  @Prop currentPage: number = 1;
  @Prop totalPages: number = 1;
  @Prop loadMoreTrigger: number = 0;
  @Prop loadMoreLocked: boolean = false;
  @Prop scrollAtEnd: boolean = false;
  /** 列表块背景色（默认透明，由调用方按页面对应键主动传入） */
  @Prop sectionBg?: Resource;
  /** 逐项铺色相接；官方 ComicList 每排固定 my-3 排间距，可见性由调用方外层背景决定 */
  @Prop columnsGap: number = 0;
  private rowsGap: number = 10;
  @Prop contentLeft: number = 0;
  @Prop contentRight: number = 0;
  @Prop contentTop: number = 0;
  @Prop contentBottom: number = 0;
  /** 单卡内边距：色块铺满 GridItem 相接，封面在块内留白 */
  @Prop cardPaddingH: number = 4;
  @Prop cardPaddingTop: number = 8;
  @Prop cardPaddingBottom: number = 4;
  /** 数量增长时是否重映射旧槽位（向前插入旧页时为 true） */
  @Prop shiftOnCountChange: boolean = false;

  onLoadMore?: () => void;
  onPageChange?: (page: number) => void;
  onItemClick?: (album: AlbumViewModel) => void;
  onItemLongPress?: (album: AlbumViewModel) => void;
  onMoreClick?: () => void;
  onLikeClick?: (album: AlbumViewModel) => void;
  onFavoriteClick?: (album: AlbumViewModel) => void;

  @Builder
  EmptySlot() {
  }

  /** 搜索结果卡片：封面 + 标题 + 作者/播放量 */
  @Builder
  SearchCard(album: AlbumViewModel) {
    CoverContentCardView({
      src: album.coverUrl,
      viewWidth: '100%',
      viewHeight: this.coverHeight,
      title: album.name,
      description: '',
      imageAlt: `${album.id}`,
      onCoverClick: () => {
        if (this.onItemClick !== undefined) {
          this.onItemClick(album);
        }
      },
      onTitleClick: () => {
        if (this.onItemClick !== undefined) {
          this.onItemClick(album);
        }
      },
      meta: () => {
        this.SearchMeta(album)
      }
    })
      .reuseId('CoverContentCardView')
  }

  @Builder
  SearchMeta(album: AlbumViewModel) {
    Row() {
      Text(album.author)
        .fontSize(11)
        .fontColor($r('app.color.lgy'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (album.totalViews !== '0') {
        Text(`${album.totalViews} 次`)
          .fontSize(10)
          .fontColor($r('app.color.fg_disabled'))
      }
    }
    .width('100%')
    .margin({ top: 4 })
  }

  /** 默认卡片：封面 + 标题 + 作者 + 角标（点击由 GridCard/RailCard 统一处理） */
  @Builder
  DefaultCard(album: AlbumViewModel) {
    CoverInfoView({
      src: album.coverUrl,
      imageAlt: `${album.id}`,
      viewWidth: '100%',
      viewHeight: this.coverHeight,
      title: album.name,
      author: album.author,
      // CoverImageView 的 Image 自带 onClick 会消费点击，点击必须传到卡片内部
      onCoverClick: () => {
        if (this.onItemClick !== undefined) {
          this.onItemClick(album);
        }
      },
      onTitleClick: () => {
        if (this.onItemClick !== undefined) {
          this.onItemClick(album);
        }
      },
      coverOverlay: () => {
        this.CardOverlay(album);
      }
    })
      .reuseId('CoverInfoView')
  }

  /** 覆盖层：更新（左上）、分类（右上）、点赞（左下）、收藏（右下） */
  @Builder
  CardOverlay(album: AlbumViewModel) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.showUpdate && this.updatedIds.includes(album.id)) {
        Text($r('app.string.library_update'))
          .fontSize(13)
          .fontColor($r('app.color.on_og'))
          .backgroundColor($r('app.color.red_600'))
          .borderRadius(2)
          .padding({ left: 2, right: 2 })
          .margin({ left: 8, top: 8 })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)

    Stack({ alignContent: Alignment.TopEnd }) {
      if (album.category !== '') {
        Text(album.category)
          .fontSize(13)
          .fontColor($r('app.color.on_og'))
          .backgroundColor($r('app.color.og'))
          .borderRadius(2)
          .padding({ left: 2, right: 2 })
          .margin({ right: 8, top: 8 })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)

    if (this.showLike) {
      Stack({ alignContent: Alignment.BottomStart }) {
        Stack() {
          Image($r('app.media.cover_favorite'))
            .width(24)
            .height(24)
            .fillColor(this.likedIds.includes(album.id)
              ? $r('app.color.red_600') : $r('app.color.og'))
        }
        .padding(2)
        .borderRadius(2)
        .backgroundColor($r('app.color.cover_action_bg'))
        .margin({ left: 8, bottom: 8 })
        .onClick(() => {
          if (this.onLikeClick !== undefined) {
            this.onLikeClick(album);
          }
        })
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
    }

    if (this.showMark) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column() {
          SymbolGlyph(this.isFavorited(album.id)
            ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'))
            .fontSize(24)
            .fontColor([this.isFavorited(album.id) ? $r('app.color.og') : $r('app.color.on_og')])
        }
        .padding(2)
        .borderRadius(2)
        .backgroundColor($r('app.color.cover_action_bg'))
        .margin({ right: 8, bottom: 8 })
        .onClick(() => {
          if (this.onFavoriteClick !== undefined) {
            this.onFavoriteClick(album);
          }
        })
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
    }
  }

  /** 官方列表块外底部：加载中 / 没有更多了 */
  @Builder
  FooterLoading() {
    if (this.footerLoading) {
      Row() {
        LoadingProgress()
          .width(20)
          .height(20)
          .color($r('app.color.og'))
        Text($r('app.string.comic_loading'))
          .fontSize(12)
          .fontColor($r('app.color.lgy'))
          .margin({ left: 8 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 8, bottom: 8 })
    } else if (this.variant === AlbumListVariant.Grid
      && this.currentPage >= Math.max(1, this.totalPages)) {
      Text($r('app.string.comic_no_more'))
        .fontSize(12)
        .fontColor($r('app.color.fg'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 12, bottom: 12 })
    }
  }

  @Builder
  Header() {
    if (this.title !== '') {
      Row() {
        Text(this.title)
          .fontSize(14)
          .fontWeight(FontWeight.Normal)
          .lineHeight(20)
          .fontColor($r('app.color.fg'))
          .layoutWeight(1)

        if (this.showMore) {
          Text($r('app.string.comic_see_more'))
            .fontSize(14)
            .lineHeight(20)
            .fontColor($r('app.color.og'))
            .onClick(() => {
              if (this.onMoreClick !== undefined) {
                this.onMoreClick();
              }
            })
        }
      }
      .width('100%')
      .padding({
        left: 5,
        right: 5,
        // 官方 p-2：根字号 10px → 0.5rem = 5；下方略放宽，避免标题与封面贴太紧
        top: 5,
        bottom: 8
      })
      .backgroundColor(this.sectionBg ?? Color.Transparent)
    }
  }

  @Builder
  GridCard(index: number) {
    Column() {
      if (this.cardKind === 1) {
        this.SearchCard(this.items[index])
      } else {
        this.DefaultCard(this.items[index])
      }
    }
    .width('100%')
    .padding({
      left: this.cardPaddingH,
      right: this.cardPaddingH,
      top: this.cardPaddingTop,
      bottom: this.cardPaddingBottom
    })
    .alignItems(HorizontalAlign.Start)
    .gesture(LongPressGesture({ repeat: false, duration: 500 })
      .onAction(() => {
        if (this.onItemLongPress !== undefined) {
          this.onItemLongPress(this.items[index]);
        }
      }))
  }

  @Builder
  RailCard(index: number) {
    Column() {
      this.DefaultCard(this.items[index])
    }
    .width(this.cardWidth > 0 ? this.cardWidth + 10 : '33.3%')
    .padding(5)
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      this.Header()

      if (this.variant === AlbumListVariant.Rail) {
        Scroll() {
          Row() {
            ForEach(this.items, (_album: AlbumViewModel, index: number) => {
              this.RailCard(index)
            }, (album: AlbumViewModel) => `${album.id}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .backgroundColor(this.sectionBg ?? Color.Transparent)
      } else {
        PagedGridList({
          itemCount: this.items.length,
          dataVersion: this.dataVersion,
          useOwnScroll: this.useOwnScroll,
          scrollMode: this.scrollMode,
          gridBackgroundColor: this.sectionBg,
          currentPage: this.currentPage,
          totalPages: this.totalPages,
          columnsTemplate: this.columnsTemplate(),
          columnsGap: this.columnsGap,
          rowsGap: this.rowsGap,
          contentLeft: this.contentLeft,
          contentRight: this.contentRight,
          contentTop: this.contentTop,
          contentBottom: this.contentBottom,
          shiftOnCountChange: this.shiftOnCountChange,
          loadMoreTrigger: this.loadMoreTrigger,
          loadMoreLocked: this.loadMoreLocked,
          scrollAtEnd: this.scrollAtEnd,
          onLoadMore: () => {
            if (this.onLoadMore !== undefined) {
              this.onLoadMore();
            }
          },
          onPageChange: (page: number) => {
            if (this.onPageChange !== undefined) {
              this.onPageChange(page);
            }
          },
          itemBuilder: (index: number) => {
            this.GridCard(index)
          },
          keyBuilder: (index: number) => `${this.items[index].id}`,
          footerBuilder: () => {
            this.FooterLoading()
          }
        })
      }
    }
    .width('100%')
  }

  private isFavorited(id: number): boolean {
    return this.favoritedIds.includes(id);
  }

  private columnsTemplate(): string {
    let cols: number = Math.max(1, Math.min(4, Math.floor(this.columns)));
    let parts: string[] = [];
    for (let i = 0; i < cols; i++) {
      parts.push('1fr');
    }
    return parts.join(' ');
  }
}
