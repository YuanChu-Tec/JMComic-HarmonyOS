/**
 * 统一的漫画列表组件（对齐官方 ComicList / 模块 59491）。
 *
 * 页面只负责取数据并传入 items，标题行、卡片、角标、点击与分页/滚动都由这里决定：
 * - 标题行：官方 `flex justify-between items-center mt-3 p-2`（上 20、下 8、左右 8）
 * - 卡片：CoverInfoView（封面 + 标题 + 作者），搜索结果用 CoverContentCardView
 * - 角标：点赞（左下）、收藏（右下）
 * - 布局：分页/滚动网格，走 PagedGridList
 */

import { AlbumViewModel } from '../models/Album';
import { CoverInfoView } from './CoverInfoView';
import { CoverContentCardView } from './CoverContentCardView';
import { PagedGridList } from './PagedGridList';

@Component
export struct AlbumList {
  /** 标题；空串则不渲染标题行 */
  @Prop title: ResourceStr = '';
  @Prop items: AlbumViewModel[] = [];
  @Prop coverHeight: number = 171;
  /** 封面右下收藏角标 */
  @Prop showMark: boolean = false;
  @Prop favoritedIds: number[] = [];
  /** 封面左下点赞角标 */
  @Prop showLike: boolean = false;
  @Prop likedIds: number[] = [];
  /** 卡片形态：0 默认（封面+标题+作者）、1 搜索结果（封面+标题+作者/播放量） */
  @Prop cardKind: number = 0;
  /** 网格底部加载中（代替 footerBuilder，避免同样的 this 绑定问题） */
  @Prop footerLoading: boolean = false;
  /** 网格底部加载失败：显示「加载失败 / 重新加载」重试行 */
  @Prop footerFailed: boolean = false;

  // ── Grid 引擎参数 ──
  @Prop dataVersion: number = 0;
  @Prop useOwnScroll: boolean = false;
  @Prop scrollMode: boolean = true;
  @Prop currentPage: number = 1;
  /** 0 = 调用方未声明总页数：滑动模式不显示「没有更多了」，避免误显；翻页模式由分页器承担 */
  @Prop totalPages: number = 0;
  @Prop loadMoreTrigger: number = 0;
  @Prop loadMoreLocked: boolean = false;
  @Prop scrollAtEnd: boolean = false;
  /** 列表块背景色（默认透明，由调用方按页面对应键主动传入） */
  @Prop sectionBg?: Resource;

  onLoadMore?: () => void;
  onPageChange?: (page: number) => void;
  onItemClick?: (album: AlbumViewModel) => void;
  onLikeClick?: (album: AlbumViewModel) => void;
  onFavoriteClick?: (album: AlbumViewModel) => void;
  /** 底部加载失败重试 */
  onFooterRetry?: () => void;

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

  /** 默认卡片：封面 + 标题 + 作者 + 角标 */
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
  }

  /** 覆盖层：点赞（左下）、收藏（右下） */
  @Builder
  CardOverlay(album: AlbumViewModel) {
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

  /** 官方列表块外底部：仅滑动模式显示加载按钮；翻页模式由 94544 分页器的 loading 承担 */
  @Builder
  FooterLoading() {
    if (this.scrollMode) {
      if (this.footerLoading) {
        Row() {
          LoadingProgress()
            .width(12)
            .height(12)
            .color($r('app.color.lgy'))
          Text($r('app.string.comic_pull_to_load'))
            .fontSize(12)
            .fontColor($r('app.color.lgy'))
            .margin({ left: 8 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 8, bottom: 8 })
      } else if (this.footerFailed) {
        Row() {
          Text('加载失败')
            .fontSize(12)
            .fontColor($r('app.color.gy'))
          Text($r('app.string.crash_reload'))
            .fontSize(12)
            .fontColor($r('app.color.og'))
            .margin({ left: 12 })
        }
        .width('100%')
        .height(48)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          if (this.onFooterRetry !== undefined) {
            this.onFooterRetry();
          }
        })
      } else if (this.totalPages > 0 && this.currentPage >= this.totalPages) {
        Text($r('app.string.comic_no_more'))
          .fontSize(12)
          .fontColor($r('app.color.fg'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 12, bottom: 12 })
      }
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
    // 色块铺满 GridItem 相接，封面在块内留白（维持原视觉参数）
    .padding({
      left: 4,
      right: 4,
      top: 8,
      bottom: 4
    })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      this.Header()

      PagedGridList({
        itemCount: this.items.length,
        dataVersion: this.dataVersion,
        useOwnScroll: this.useOwnScroll,
        scrollMode: this.scrollMode,
        gridBackgroundColor: this.sectionBg,
        currentPage: this.currentPage,
        totalPages: this.totalPages,
        columnsTemplate: '1fr 1fr 1fr',
        columnsGap: 0,
        rowsGap: 10,
        contentLeft: 0,
        contentRight: 0,
        contentTop: 0,
        contentBottom: 0,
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
    .width('100%')
  }

  private isFavorited(id: number): boolean {
    return this.favoritedIds.includes(id);
  }
}
