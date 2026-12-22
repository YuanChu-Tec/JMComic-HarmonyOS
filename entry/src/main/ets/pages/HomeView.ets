import { curves, display, uiMaterial } from '@kit.ArkUI';
import { motion } from '@kit.MultimodalAwarenessKit';
import { HoldingHandleUtil } from '../utils/HoldingHandleUtil';
import { getLightMaterial, HAIRLINE_BORDER } from '../utils/UiEffects';
import { ErrorCenter } from '../common/ErrorCenter';
import {
  FavoriteFolderDialog,
  FavoriteFolderManageDialog,
  loadLatestFavoriteFolders,
  normalizeFavoriteFolders
} from '../components/FavoriteFolderDialog';
import { HttpClient } from '../network/HttpClient';
import { ApiService } from '../network/ApiService';
import { albumToJmAlbumInfo, AlbumViewModel, JmAlbumInfo, respToJmAlbumInfo } from '../models/Album';
import {
  ComicAlbum,
  COMMENT_MODE_ALL,
  COMMENT_MODE_CHAT,
  COMMENT_MODE_MANHUA,
  COMMENT_MODE_NAME_MAP,
  CommentInfo,
  parseCommentRaw
} from '../models/ComicAlbum';
import { CommentInfoRaw, CommentPageData, FavoriteFolderItem } from '../models/dto/ApiDto';
import { CacheManager } from '../services/CacheManager';
import { DataEntry, DataPolicy, DataRepository } from '../repository/DataRepository';
import { HomeFeedSnapshot } from '../repository/HomeFeedProvider';
import { PagedFeedKey } from '../repository/PagedFeedProvider';
import { MoreFeedSnapshot } from '../repository/FeedUtil';
import { CommentPageProvider, CommentPageSnapshot, FORUM_OWNER_ID } from '../repository/CommentPageProvider';
import {
  CATEGORY_3D,
  CATEGORY_ALL,
  CATEGORY_ANOTHER,
  CATEGORY_DOUJIN,
  CATEGORY_DOUJIN_COSPLAY,
  CATEGORY_ENGLISH_SITE,
  CATEGORY_HANMAN,
  CATEGORY_MEIMAN,
  CATEGORY_NAME_MAP,
  CATEGORY_SHORT,
  CATEGORY_SINGLE,
  ORDER_BY_LATEST,
  ORDER_BY_LIKE,
  ORDER_DAY_RANKING,
  ORDER_MONTH_RANKING,
  ORDER_NAME_MAP,
  ORDER_WEEK_RANKING,
  PAGE_SIZE_FAVORITE,
  SECTION_SOURCE_PROMOTE,
} from '../common/Constants';
import { hdsMaterial, HdsTabs, HdsTabsController } from '@kit.UIDesignKit';
import { CommentItemComponent } from '../components/CommentItem';
import { DeviceUtils } from 'common';
import { AccountManager, ActiveCredentials } from '../services/AccountManager';
import { CleanupRule, ComicLibrary } from '../services/ComicLibrary';
import { FEED_HOME_PROMOTE } from '../models/AlbumFeed';
import { AlbumDao } from '../storage/AlbumDao';
import { CoverInfoView } from '../components/CoverInfoView';
import { PagedGridList } from '../components/PagedGridList';
import { navPush } from '../common/NavHelper';
import { AlbumDetailParams, SectionMoreParams } from '../common/RouteParams';


// ═══════════════════════════════════════════
// 首页 — 推荐分区横向滑动
// ═══════════════════════════════════════════

/** 官方 latest 每页 30 条；接口不返回 total 时官方按 9500 页显示 */
const LATEST_PAGE_SIZE: number = 30;
const LATEST_FALLBACK_PAGES: number = 9500;

interface CoverStateSnapshot {
  liked: Set<number>;
  favorited: Set<number>;
}
/** 首页一个推广分区：标题 + 卡片的显示数据（全部来自库） */
interface PromoteSectionVM {
  key: string;
  title: string;
  albums: JmAlbumInfo[];
}

@Component
export struct HomeView {
  @State sections: PromoteSectionVM[] = [];
  @State latestAlbums: JmAlbumInfo[] = [];
  /** latestAlbums 内容版本：翻页时保持槽位 key 不变，只通知内容变化 */
  @State latestDataVersion: number = 0;
  @State latestLoadingMore: boolean = false;
  @State isLoading: boolean = true;
  @State loadFailed: boolean = false;
  /** 下拉刷新指示器：只表示用户手动拉取中，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @State likedIds: Set<number> = new Set<number>();
  @State favoritedIds: Set<number> = new Set<number>();
  /** Swiper 容器实测宽度，官方算法直接使用它 */
  @State swiperWidth: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 全局列表模式：false 翻页，true 滑动 */
  @StorageProp('pref_list_scroll_mode') @Watch('onListModeChanged') listScrollMode: boolean = false;
  /** 翻页模式下的服务端页码（0 基）与对外页数 */
  @State latestPage: number = 0;
  private repo: DataRepository = DataRepository.getInstance();
  private apiService: ApiService = ApiService.getInstance();
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  private slidePadding: number = 8;
  /** 本地数据的落库时间，用来判断要不要刷新 */
  private localUpdatedAt: number = 0;
  /** 最新上传分页游标 */
  private nextLatestPage: number = 0;
  @State latestTotalPages: number = 1;
  /** 翻页加载态：翻页模式需要显示加载中 */
  @State isPaging: boolean = false;
  private latestHasMore: boolean = true;
  private latestLoadFailed: boolean = false;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 触底加载交给 PagedGridList 防抖，这里只提供触发与加载状态 */
  @State homeLoadMoreTrigger: number = 0;
  @State homeLoadMoreLocked: boolean = false;
  @State homeScrollAtEnd: boolean = false;
  private mainScroller: Scroller = new Scroller();
  /** 正在加载的目标页，避免同一页重复请求，但不阻挡切换到其他页 */
  private pendingPages: Set<number> = new Set<number>();
  /** 已订阅后台刷新的 latest pageN */
  private subscribedLatestPages: Set<number> = new Set<number>();
  /** 用户已请求但还没本地数据的页：数据到达后允许切换 */
  private waitingLatestPage: number = -1;

  async aboutToAppear(): Promise<void> {
    console.info('[HomeView] aboutToAppear');
    AppStorage.setOrCreate('home_latest_page_loading', false);
    await this.loadData();
  }

  @Builder
  SectionMoreEntry(title: string, feedKey: string, sectionKey: string, source: string) {
    Text($r('app.string.comic_see_more'))
      .fontSize(16)
      .fontColor($r('app.color.brand'))
      .onClick(() => this.onSectionMore(title, feedKey, sectionKey, source))
  }

  /** 本地优先：有本地数据先渲染，缺失或过期才联网 */
  async loadData(): Promise<void> {
    this.loadFailed = false;
    try {
      let hasLocal = await this.renderFromStore();
      console.info(`[HomeView] hasLocal=${hasLocal}, updatedAt=${this.localUpdatedAt}, stale=${this.isStale()}`);
      this.isLoading = !hasLocal;
      if (hasLocal && !this.isStale() && this.latestAlbums.length > 0) {
        return;
      }
      await this.refresh();
    } catch (err) {
      // 读库本身出错时不会进 refresh，这里兜底，避免界面永远停在加载中
      console.error('[HomeView] loadData error:', JSON.stringify(err));
      this.isLoading = false;
      this.loadFailed = true;
    }
  }

  /** 本地是否过期：落库时间早于 TTL（间隔与开关都由设置页控制） */
  private isStale(): boolean {
    return Date.now() - this.localUpdatedAt > CacheManager.feedTtlMs();
  }

  @Builder
  HomeCardOverlay(album: JmAlbumInfo, showUpdate: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (showUpdate && this.isRecentUpdate(album)) {
        Text($r('app.string.library_update'))
          .fontSize(10)
          .fontColor($r('app.color.text_on_accent'))
          .backgroundColor($r('app.color.cover_update_bg'))
          .borderRadius(2)
          .padding({ left: 2, right: 2, top: 1, bottom: 1 })
          .margin({ left: 8, top: 8 })
      }

      if (album.category !== '') {
        Stack({ alignContent: Alignment.TopEnd }) {
          Text(album.category)
            .fontSize(10)
            .fontColor($r('app.color.text_on_accent'))
            .backgroundColor($r('app.color.cover_category_bg'))
            .borderRadius(2)
            .padding({
              left: 2,
              right: 2,
              top: 1,
              bottom: 1
            })
            .margin({ right: 8, top: 8 })
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }

      Stack({ alignContent: Alignment.BottomStart }) {
        Stack() {
          Image($r('app.media.cover_favorite'))
            .width(16)
            .height(16)
            .fillColor(this.likedIds.has(album.id)
              ? $r('app.color.cover_update_bg') : $r('app.color.cover_category_bg'))
        }
        .padding(2)
        .borderRadius(2)
        .backgroundColor($r('app.color.cover_action_bg'))
        .margin({ left: 8, bottom: 8 })
        .onClick(() => this.onLikeClick(album))
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)

      Stack({ alignContent: Alignment.BottomEnd }) {
        Stack() {
          Image(this.favoritedIds.has(album.id)
            ? $r('app.media.cover_bookmark') : $r('app.media.cover_bookmark_border'))
            .width(16)
            .height(16)
            .fillColor(this.favoritedIds.has(album.id)
              ? $r('app.color.cover_category_bg') : $r('app.color.text_on_accent'))
        }
        .padding(2)
        .borderRadius(2)
        .backgroundColor($r('app.color.cover_action_bg'))
        .margin({ right: 8, bottom: 8 })
        .onClick(() => this.onFavoriteClick(album))
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  /** 从 repository 读并渲染，返回本地是否有可显示内容 */
  private async renderFromStore(): Promise<boolean> {
    let latestAt = await this.loadLatestFromStore();
    let promote = await this.repo.get<HomeFeedSnapshot>('homeFeed',
      FEED_HOME_PROMOTE, DataPolicy.LocalOnly);
    let hasData = this.applyPromote(promote, latestAt);
    await this.loadCoverStates();
    return hasData;
  }

  @Builder
  HomeAlbumRail(title: string, albums: JmAlbumInfo[], feedKey: string, sectionKey: string,
    source: string, showUpdate: boolean) {
    Column() {
      Row() {
        Text(title)
          .fontSize(16)
          .fontWeight(FontWeight.Normal)
          .lineHeight(24)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)

        this.SectionMoreEntry(title, feedKey, sectionKey, source)
      }
      .width('100%')
      .padding({
        left: 8,
        right: 8,
        top: 20,
        bottom: 8
      })

      Scroll() {
        Row() {
          ForEach(albums, (album: JmAlbumInfo) => {
            Column() {
              CoverInfoView({
                src: this.apiService.coverSource(album.id, '_3x4', album.image),
                imageAlt: `${album.id}`,
                viewWidth: this.getCardWidth(),
                viewHeight: this.getCoverHeight(),
                title: album.name,
                author: this.getAuthorText(album),
                onCoverClick: () => this.onAlbumClick(album),
                coverOverlay: () => {
                  this.HomeCardOverlay(album, showUpdate)
                }
              })
            }
            .width(this.getSlideWidth())
            .padding(this.slidePadding)
            .alignItems(HorizontalAlign.Start)
          }, (album: JmAlbumInfo) => {
            return `${album.id}`
          })
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        let w = Number(newArea.width);
        if (w > 0 && Math.abs(w - this.swiperWidth) > 0.5) {
          this.swiperWidth = w;
        }
      })
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .margin({ top: 12 })
  }

  @Builder
  LatestGridItem(index: number) {
    Column() {
      // 官方首行每个单元格都占一个标题槽，只有第一列显示文字，保证同行封面顶部对齐
      if (index < 3) {
        Row() {
          if (index === 0) {
            Text($r('app.string.comic_latest_uploads'))
              .fontSize(16)
              .fontWeight(FontWeight.Normal)
              .lineHeight(24)
              .fontColor($r('app.color.text_primary'))
              .padding({ left: 4 })
          }
        }
        .width('100%')
        .height(24)
        .margin({ bottom: 8 })
      }

      CoverInfoView({
        src: this.apiService.coverSource(this.latestAlbums[index].id, '_3x4', this.latestAlbums[index].image),
        imageAlt: `${this.latestAlbums[index].id}`,
        viewWidth: this.getGridCardWidth(),
        viewHeight: this.getCoverHeight(),
        title: this.latestAlbums[index].name,
        author: this.getAuthorText(this.latestAlbums[index]),
        onCoverClick: () => this.onAlbumClick(this.latestAlbums[index]),
        coverOverlay: () => {
          this.HomeCardOverlay(this.latestAlbums[index], false)
        }
      })
        .reuseId('CoverInfoView')
    }
    .width('100%')
    .padding({
      left: 4,
      right: 4,
      top: index < 3 ? 8 : 20,
      bottom: 8
    })
    .backgroundColor($r('app.color.bg_card'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  LatestGrid() {
    Column() {
      PagedGridList({
        itemCount: this.latestAlbums.length,
        dataVersion: this.latestDataVersion,
        useOwnScroll: false,
        scrollMode: this.listScrollMode,
        currentPage: this.latestPage + 1,
        totalPages: this.latestTotalPages,
        columnsGap: 0,
        rowsGap: 12,
        contentLeft: 0,
        contentRight: 0,
        contentTop: 0,
        contentBottom: 0,
        loadMoreTrigger: this.homeLoadMoreTrigger,
        loadMoreLocked: this.homeLoadMoreLocked,
        scrollAtEnd: this.homeScrollAtEnd,
        onLoadMore: () => {
          this.loadMoreLatest();
        },
        onPageChange: (page: number) => {
          this.goLatestPage(page);
        },
        itemBuilder: (index: number) => {
          this.LatestGridItem(index)
        }
      })
    }
    .width('100%')
    .backgroundColor(Color.Transparent)
    .margin({ top: 12 })
  }

  @Builder
  BannerCapsule(icon: Resource, label: ResourceStr, tint: ResourceColor) {
    Column() {
      Image(icon)
        .width(24)
        .height(24)
        .fillColor(tint)
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.text_primary'))
        .margin({ top: 6 })
    }
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  /** promote 快照 → 页面状态；latest 由分页读取单独维护 */
  private applyPromote(promote: HomeFeedSnapshot | null, latestAt: number): boolean {
    let sections: PromoteSectionVM[] = [];
    if (promote !== null) {
      for (let section of promote.sections) {
        if (section.albums.length === 0) continue;
        sections.push({
          key: section.key,
          title: section.title,
          albums: section.albums,
        } as PromoteSectionVM);
      }
    }
    this.sections = sections;
    let promoteAt = promote !== null ? promote.updatedAt : 0;
    this.localUpdatedAt = Math.max(latestAt, promoteAt);
    return this.latestAlbums.length > 0 || sections.length > 0;
  }

  @Builder
  BannerCapsules() {
    Column() {
      Row() {
        Row() {
          this.BannerCapsule($r('app.media.banner_latest_send'), $r('app.string.banner_latest'),
            $r('app.color.banner_orange_500'))
          this.BannerCapsule($r('app.media.banner_hot_whatshot'), $r('app.string.banner_hot_ranking'),
            $r('app.color.banner_red_500'))
          this.BannerCapsule($r('app.media.banner_hanman_aod'), $r('app.string.banner_hanman'),
            $r('app.color.banner_indigo_500'))
          this.BannerCapsule($r('app.media.banner_single_import_contacts'), $r('app.string.banner_single_book'),
            $r('app.color.banner_teal_500'))
          this.BannerCapsule($r('app.media.banner_novel_auto_stories'), $r('app.string.novel_novel'),
            $r('app.color.banner_orange_600'))
          this.BannerCapsule($r('app.media.banner_game_videogame_asset'), $r('app.string.banner_games'),
            $r('app.color.banner_blue_500'))
          this.BannerCapsule($r('app.media.banner_movie_videocam'), $r('app.string.banner_movies'),
            $r('app.color.banner_neutral_500'))
          Column() {
            Image($r('app.media.banner_sponsor_coin'))
              .width(24)
              .height(24)
            Text($r('app.string.banner_sponsor'))
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .margin({ top: 6 })
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }
        .width('92%')
        .padding({ left: 4, right: 4, top: 8, bottom: 8 })
        .justifyContent(FlexAlign.SpaceAround)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.bg_card'))
        .borderRadius(16)
        .shadow({
          radius: 12,
          color: $r('app.color.scrim'),
          offsetX: 0,
          offsetY: 6
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row() {
        Image($r('app.media.week'))
          .width('100%')
          .aspectRatio(728 / 90)
          .objectFit(ImageFit.Contain)
      }
      .width('100%')
      .margin({ top: 12 })
    }
    .width('100%')
    .margin({ top: 12 })
  }

  build() {
    Refresh({ refreshing: $$this.isRefreshing }) {
      List({ scroller: this.mainScroller }) {
          ListItem() {
            this.BannerCapsules()
          }
          .width('100%')
          ListItem() {
            Column() {
          if (this.isLoading) {
            Column() {
              LoadingProgress()
                .width(40)
                .height(40)
                .color($r('app.color.brand'))
              Text($r('app.string.comic_loading'))
                .fontSize(14)
                .fontColor($r('app.color.text_tertiary'))
                .margin({ top: 12 })
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else if (this.loadFailed && this.sections.length === 0 && this.latestAlbums.length === 0) {
            Column() {
              Text($r('app.string.crash_title'))
                .fontSize(16)
                .fontColor($r('app.color.text_tertiary'))
              Button($r('app.string.crash_reload'))
                .fontSize(14)
                .fontColor($r('app.color.text_on_accent'))
                .backgroundColor($r('app.color.brand'))
                .borderRadius(18)
                .padding({ left: 24, right: 24 })
                .height(36)
                .margin({ top: 16 })
                .onClick(() => this.loadData())
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else if (this.sections.length === 0 && this.latestAlbums.length === 0) {
            Column() {
              Text($r('app.string.movies_no_data'))
                .fontSize(16)
                .fontColor($r('app.color.text_tertiary'))
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else {
            // ── 官方 mainList：推广分区按服务端顺序，26 使用当日连载标题 ──
            ForEach(this.sections, (section: PromoteSectionVM) => {
              this.HomeAlbumRail(this.getSectionTitle(section), section.albums,
                FEED_HOME_PROMOTE, section.key, SECTION_SOURCE_PROMOTE, section.key === '26')
            }, (section: PromoteSectionVM) => section.key)
          }
            }
            .width('100%')
            .padding({ bottom: this.latestAlbums.length > 0 ? 0 : this.bottomSafeHeight + 100 })
          }

        if (this.latestAlbums.length > 0) {
          ListItem() {
            this.LatestGrid()
          }
          .width('100%')
          .padding({ bottom: this.bottomSafeHeight + 100 })
        }
      }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)
        .backgroundColor($r('app.color.bg_page'))
      .onDidScroll(() => {
        this.homeScrollAtEnd = this.mainScroller.isAtEnd();
      })
        .onReachEnd(() => {
          this.homeScrollAtEnd = true;
          this.homeLoadMoreTrigger++;
        })
        }
        .onRefreshing(() => {
          this.pullRefresh();
        })
        .width('100%')
        .height('100%')
    }

  private syncLatestPageLoadingState(): void {
    let loading = this.pendingPages.size > 0 || this.latestLoadingMore;
    this.isPaging = loading;
    AppStorage.setOrCreate('home_latest_page_loading', loading);
  }

  /** 设置页切换全局模式后，首页按新模式重铺当前页 */
  private onListModeChanged(): void {
    if (this.isLoading) {
      return;
    }
    this.latestPage = 0;
    this.latestTotalPages = 1;
    this.latestAlbums = [];
    this.latestDataVersion++;
    this.loadData();
  }

  /** 首屏只读第一页；后续页由触底或翻页按钮逐页加载 */
  private async loadLatestFromStore(): Promise<number> {
    let page = this.listScrollMode ? 0 : this.latestPage;
    let snapshot = await this.repo.get<MoreFeedSnapshot>('pagedFeed',
      PagedFeedKey.latest(page), DataPolicy.LocalOnly);
    let albums: JmAlbumInfo[] = [];
    let seen = new Set<number>();
    if (snapshot !== null) {
      for (let album of snapshot.albums) {
        if (album.id > 0 && !seen.has(album.id)) {
          seen.add(album.id);
          albums.push(album);
        }
      }
    }
    this.latestAlbums = albums;
    this.latestDataVersion++;
    this.nextLatestPage = page + 1;
    this.latestHasMore = true;
    this.latestLoadFailed = false;
    this.homeLoadMoreTrigger = 0;
    this.homeLoadMoreLocked = false;
    this.homeScrollAtEnd = false;
    this.latestTotalPages = this.latestPageLimit(snapshot !== null ? snapshot.total : -1);
    if (this.listScrollMode) {
      this.latestPage = 0;
    }
    return snapshot !== null ? snapshot.updatedAt : 0;
  }

  /** 官方规则：total 有效时按 30 条/页计算，否则显示 9500 页 */
  private latestPageLimit(total: number): number {
    if (total > 0) {
      return Math.max(1, Math.ceil(total / LATEST_PAGE_SIZE));
    }
    return LATEST_FALLBACK_PAGES;
  }

  /** 计算封面四角状态；翻页时先算完再一次性回填，避免多次重建卡片 */
  private async collectCoverStates(albums: JmAlbumInfo[]): Promise<CoverStateSnapshot> {
    let ids: number[] = [];
    let seen = new Set<number>();
    for (let album of albums) {
      if (!seen.has(album.id)) {
        seen.add(album.id);
        ids.push(album.id);
      }
    }
    for (let section of this.sections) {
      for (let album of section.albums) {
        if (!seen.has(album.id)) {
          seen.add(album.id);
          ids.push(album.id);
        }
      }
    }
    let liked = new Set<number>();
    let favorited = new Set<number>();
    if (ids.length > 0) {
      let dao = await AlbumDao.getInstance();
      let summaries = dao.getSummaries(ids);
      for (let album of summaries) {
        if (album.liked) {
          liked.add(album.id);
        }
        if (album.isFavorite) {
          favorited.add(album.id);
        }
      }
    }
    return { liked: liked, favorited: favorited } as CoverStateSnapshot;
  }

  /** 从本地专辑库恢复点赞/收藏状态，让首页四角与详情页一致 */
  private async loadCoverStates(): Promise<void> {
    let states = await this.collectCoverStates(this.latestAlbums);
    this.likedIds = states.liked;
    this.favoritedIds = states.favorited;
  }

  /** 联网刷新：repository 负责下载并落库，这里只读回渲染 */
  private async refresh(): Promise<void> {
    try {
      let results = await Promise.all([
        this.repo.get<MoreFeedSnapshot>('pagedFeed',
          PagedFeedKey.latest(0), DataPolicy.RefreshBlocking),
        this.repo.get<HomeFeedSnapshot>('homeFeed',
          FEED_HOME_PROMOTE, DataPolicy.RefreshBlocking)
      ]);
      let latestFirst = results[0];
      if (latestFirst !== null) {
        await this.dropLatestPagesAfterFirst();
      }
      this.latestPage = 0;
      this.latestTotalPages = 1;
      let latestAt = await this.loadLatestFromStore();
      if (!this.applyPromote(results[1], latestAt)) {
        this.loadFailed = true;
      }
      await this.loadCoverStates();
    } catch (err) {
      console.error('[HomeView] load error:', JSON.stringify(err));
      // 本地已有内容时不打扰用户，只有全空才提示加载失败
      this.loadFailed = this.latestAlbums.length === 0 && this.sections.length === 0;
    } finally {
      this.isLoading = false;
    }
  }

  private showToast(message: string): void {
    ErrorCenter.toast(message);
  }

  onSectionMore(title: string, feedKey: string, sectionKey: string, source: string): void {
    navPush('SectionMorePage', {
      sectionTitle: title, feedKey: feedKey, sectionKey: sectionKey, source: source
    } as SectionMoreParams);
  }

  /** 首页刷新后，旧的最新后续页不再对应当前第一页 */
  private async dropLatestPagesAfterFirst(): Promise<void> {
    let prefix = PagedFeedKey.latestPrefix();
    let pages = await AlbumDao.feedPageNumbers(prefix);
    for (let page of pages) {
      if (page > 0) {
        await AlbumDao.clearFeedPrefix(`${prefix}${page}`);
      }
    }
    this.repo.clearPrefix('pagedFeed', PagedFeedKey.latestPrefix());
  }

  private getSlideWidth(): number {
    // 官方 Swiper 使用容器 clientWidth / slidesPerView
    let width = this.swiperWidth > 0 ? this.swiperWidth : this.screenWidth;
    return width / 3;
  }

  private getCardWidth(): number {
    // 官方封面声明 128，且 max-width:100% 限制在 slide 内容区
    return Math.min(128, this.getSlideWidth() - this.slidePadding * 2);
  }

  private getCoverHeight(): number {
    return 171;
  }

  /** 最新上传三列网格：左右 padding 8 + 两道 8 间距 */
  private getGridCardWidth(): number {
    let width = this.swiperWidth > 0 ? this.swiperWidth : this.screenWidth;
    return Math.max(0, (width - 32) / 3);
  }

  /** 订阅 latest pageN：后台下载覆盖本地后，自然刷新当前页 */
  private subscribeLatestPage(page: number): void {
    if (this.subscribedLatestPages.has(page)) {
      return;
    }
    this.subscribedLatestPages.add(page);
    let key = PagedFeedKey.latest(page);
    this.repo.subscribe('pagedFeed', key, (data: DataEntry) => {
      if (this.listScrollMode) {
        return;
      }
      if (this.latestPage !== page && this.waitingLatestPage !== page) {
        return;
      }
      let snapshot = data as MoreFeedSnapshot;
      this.applyLatestPageSnapshot(page, snapshot);
    });
  }

  private getSectionTitle(section: PromoteSectionVM): string {
    return section.key === '26' ? this.getWeeklyUpdateTitle() : section.title;
  }

  private getAuthorText(album: JmAlbumInfo): string {
    if (album.author.length === 0) {
      return '';
    }
    return album.author.length === 1 ? album.author[0] : album.author.join(', ');
  }

  private onAlbumClick(album: JmAlbumInfo): void {
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  private isRecentUpdate(album: JmAlbumInfo): boolean {
    if (album.addtime === undefined || album.addtime === '') {
      return false;
    }
    let updatedAt = Number(album.addtime);
    if (!Number.isFinite(updatedAt) || updatedAt <= 0) {
      return false;
    }
    // 服务端时间戳为秒；官方首页「更新」角标只在 3 天内显示
    return Date.now() - updatedAt * 1000 <= 3 * 24 * 60 * 60 * 1000;
  }

  /** 后台拉取 pageN：不阻塞 UI，订阅回调会在数据到达后应用 */
  private fetchLatestPageInBackground(page: number): void {
    this.repo.get<MoreFeedSnapshot>('pagedFeed',
      PagedFeedKey.latest(page), DataPolicy.Refresh)
      .catch((err: Error) => {
        console.error('[HomeView] latest page background error:', JSON.stringify(err));
      })
      .finally(() => {
        this.pendingPages.delete(page);
        this.syncLatestPageLoadingState();
      });
  }

  /** 用快照替换当前页：翻页和订阅回调共用 */
  private async applyLatestPageSnapshot(page: number, snapshot: MoreFeedSnapshot | null): Promise<void> {
    if (snapshot === null || snapshot.albums.length === 0) {
      return;
    }
    if (page !== this.latestPage) {
      this.mainScroller.scrollToIndex(2, true, ScrollAlign.START);
    }
    let albums: JmAlbumInfo[] = [];
    let seen = new Set<number>();
    for (let album of snapshot.albums) {
      if (album.id > 0 && !seen.has(album.id)) {
        seen.add(album.id);
        albums.push(album);
      }
    }
    let states = await this.collectCoverStates(albums);
    this.likedIds = states.liked;
    this.favoritedIds = states.favorited;
    this.latestAlbums = albums;
    this.latestDataVersion++;
    this.latestPage = page;
    this.latestTotalPages = this.latestPageLimit(snapshot.total);
    this.nextLatestPage = page + 1;
    if (this.waitingLatestPage === page) {
      this.waitingLatestPage = -1;
    }
    this.pendingPages.delete(page);
    this.syncLatestPageLoadingState();
  }

  /** 翻页模式：本地页立即切换；没有本地页则保持当前页，等数据到达后由订阅回调切换 */
  private async goLatestPage(page: number): Promise<void> {
    let target = Math.max(0, page - 1);
    console.info(`[HomeView] goLatestPage page=${page}, target=${target}, latestPage=${this.latestPage}, ` +
      `scrollMode=${this.listScrollMode}, isLoading=${this.isLoading}, isPaging=${this.isPaging}`);
    if (this.listScrollMode || this.isLoading) {
      return;
    }
    if (target === this.latestPage || this.pendingPages.has(target)) {
      return;
    }
    this.pendingPages.add(target);
    this.syncLatestPageLoadingState();
    this.waitingLatestPage = target;
    this.subscribeLatestPage(target);

    // 只读本地：有本地页立即切换，没有就保持当前页
    let local = await this.repo.get<MoreFeedSnapshot>('pagedFeed',
      PagedFeedKey.latest(target), DataPolicy.LocalOnly);
    if (local !== null && local.albums.length > 0) {
      await this.applyLatestPageSnapshot(target, local);
    }

    // 后台下载；回调只更新当前页，不切换到未就绪的页
    this.fetchLatestPageInBackground(target);
  }

  /** 触底加载最新上传下一页 */
  private async loadMoreLatest(): Promise<void> {
    if (!this.listScrollMode) {
      return;
    }
    if (this.isLoading || this.latestAlbums.length === 0) {
      return;
    }
    if (this.homeLoadMoreLocked || !this.latestHasMore || this.latestLoadFailed) {
      return;
    }
    this.homeLoadMoreLocked = true;
    this.latestLoadingMore = true;
    this.syncLatestPageLoadingState();
    let page = this.nextLatestPage;
    try {
      let snapshot = await this.repo.get<MoreFeedSnapshot>('pagedFeed',
        PagedFeedKey.latest(page), DataPolicy.LoadIfMissing);
      if (snapshot === null || snapshot.albums.length === 0) {
        this.latestHasMore = false;
        return;
      }
      let before = this.latestAlbums.length;
      let albums = this.latestAlbums.slice();
      let seen = new Set<number>();
      for (let album of albums) {
        seen.add(album.id);
      }
      for (let album of snapshot.albums) {
        if (album.id > 0 && !seen.has(album.id)) {
          seen.add(album.id);
          albums.push(album);
        }
      }
      this.latestAlbums = albums;
      this.latestDataVersion++;
      this.nextLatestPage = page + 1;
      if (this.latestAlbums.length <= before) {
        this.latestHasMore = false;
      }
      await this.loadCoverStates();
    } catch (err) {
      console.error('[HomeView] latest load more error:', JSON.stringify(err));
      this.latestLoadFailed = true;
    } finally {
      this.latestLoadingMore = false;
      this.homeLoadMoreLocked = false;
      this.syncLatestPageLoadingState();
    }
  }

  /**
   * 下拉刷新：只重建列表成员与顺序，用来拉新漫画。
   * - 不走 TTL、不看「首页」范围开关：这是用户的显式动作
   * - 不覆盖已有作品的字段与封面：那是「刷新内容」与自动刷新的职责
   */
  private async pullRefresh(): Promise<void> {
    if (this.isLoading) {
      // 首屏还在加载，这次下拉不并发写库
      this.isRefreshing = false;
      return;
    }
    if (this.isPulling) {
      // 上一轮还没落库完：忽略这次触发，指示器跟着已在跑的那轮走
      return;
    }
    this.isPulling = true;
    try {
      let results = await Promise.all([
        this.repo.get<MoreFeedSnapshot>('pagedFeed',
          PagedFeedKey.latest(0), DataPolicy.RefreshBlocking),
        this.repo.get<HomeFeedSnapshot>('homeFeed',
          FEED_HOME_PROMOTE, DataPolicy.RefreshBlocking)
      ]);
      let latestFirst = results[0];
      let promote = results[1];
      if (latestFirst === null && promote === null) {
        this.showToast(this.resourceText($r('app.string.member_progress_err_failed')));
        return;
      }
      if (latestFirst !== null) {
        await this.dropLatestPagesAfterFirst();
      }
      this.latestPage = 0;
      this.latestTotalPages = 1;
      let latestAt = await this.loadLatestFromStore();
      this.applyPromote(promote, latestAt);
      await this.loadCoverStates();
    } catch (err) {
      console.error('[HomeView] pull refresh error:', JSON.stringify(err));
      this.showToast(this.resourceText($r('app.string.member_progress_err_failed')));
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  private resourceText(resource: Resource): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  private getWeeklyUpdateTitle(): string {
    let day = new Date().getDay();
    let weekday: Resource;
    if (day === 0) {
      weekday = $r('app.string.comic_weekDays_6');
    } else if (day === 1) {
      weekday = $r('app.string.comic_weekDays_0');
    } else if (day === 2) {
      weekday = $r('app.string.comic_weekDays_1');
    } else if (day === 3) {
      weekday = $r('app.string.comic_weekDays_2');
    } else if (day === 4) {
      weekday = $r('app.string.comic_weekDays_3');
    } else if (day === 5) {
      weekday = $r('app.string.comic_weekDays_4');
    } else {
      weekday = $r('app.string.comic_weekDays_5');
    }
    return this.resourceText(weekday) + this.resourceText($r('app.string.comic_seriesUpdate'));
  }

  private async onLikeClick(album: JmAlbumInfo): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    if (this.likedIds.has(album.id)) {
      this.showToast(this.resourceText($r('app.string.snack_already_rated')));
      return;
    }
    try {
      let resp = await this.apiService.addLike({ 'id': album.id.toString() });
      if (resp.code !== 200) {
        this.showToast(resp.message);
        return;
      }
      let next = new Set<number>(this.likedIds);
      next.add(album.id);
      this.likedIds = next;
      this.showToast(resp.message);
    } catch (err) {
      ErrorCenter.report(err, this.resourceText($r('app.string.member_progress_err_failed')));
    }
  }

  private async onFavoriteClick(album: JmAlbumInfo): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    try {
      let result = await this.apiService.addFavorite(album.id.toString());
      if (!ApiService.isFavoriteActionOk(result)) {
        this.showToast(result?.msg || this.resourceText($r('app.string.member_progress_err_failed')));
        return;
      }
      let next = new Set<number>(this.favoritedIds);
      if (next.has(album.id)) {
        next.delete(album.id);
        await AlbumDao.setFavorite(album.id, false);
      } else {
        next.add(album.id);
        await AlbumDao.setFavorite(album.id, true);
      }
      this.favoritedIds = next;
      this.showToast(result?.msg ?? '');
    } catch (err) {
      ErrorCenter.report(err, this.resourceText($r('app.string.member_progress_err_failed')));
    }
  }
  }

