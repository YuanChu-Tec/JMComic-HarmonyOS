import { display } from '@kit.ArkUI';
import { ErrorCenter } from '../common/ErrorCenter';
import { ApiService } from '../network/ApiService';
import { AlbumViewModel, JmAlbumInfo, respToJmAlbumInfo } from '../models/Album';
import { JmPromoteSection } from '../models/dto/ApiDto';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { AlbumPage, PromoteSnapshot } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { MemoryCache } from '../services/MemoryCache';
import { AlbumDao } from '../storage/AlbumDao';
import { CoverInfoView } from '../components/CoverInfoView';
import { AlbumList } from '../components/AlbumList';
import { LoadingDialog } from '../components/LoadingDialog';
import { navPush } from '../common/NavHelper';
import { AlbumDetailParams, SectionMoreParams } from '../common/RouteParams';
import { CacheManager } from '../services/CacheManager';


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

  /** 官方 /promote 分区类型与分类 slug：查看更多按官方规则分流 */
  type: string;
  slug: string;
  albums: JmAlbumInfo[];

  /** 统一列表组件使用的卡片模型 */
  cards: AlbumViewModel[];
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
  /** 26 分区里 3 天内更新的漫画：显示“更新”角标 */
  @State updatedIds: Set<number> = new Set<number>();
  /** Swiper 容器实测宽度，官方算法直接使用它 */
  @State swiperWidth: number = 0;
  /** 官方 5169 ie：滚动超过 100px 时右下角两按钮切换为收起 + 随机漫画 */
  @State homeScrolled: boolean = false;
  /** 智感握姿落位（Index 全局策略层写入）：2=左手 → 浮层按钮换到左侧；0=右手/未握持 → 右侧 */
  @StorageProp('gripBtnPos') gripBtnPos: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 全局列表模式：false 翻页，true 滑动 */
  @StorageProp('pref_list_scroll_mode') @Watch('onListModeChanged') listScrollMode: boolean = false;
  /** 翻页模式下的服务端页码（0 基）与对外页数 */
  @State latestPage: number = 0;
  private repo: DataRepository = DataRepository.getInstance();
  private apiService: ApiService = ApiService.getInstance();
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  /** 最新上传分页游标 */
  private nextLatestPage: number = 0;
  @State latestTotalPages: number = 1;
  /** 翻页加载态：翻页模式需要显示加载中 */
  @State isPaging: boolean = false;
  private latestHasMore: boolean = true;
  private latestLoadFailed: boolean = false;
  /** 是否已请求过“最新上架”（首屏不请求，触底或翻页模式才置位） */
  private latestRequested: boolean = false;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 触底加载交给 PagedGridList 防抖，这里只提供触发与加载状态 */
  @State homeLoadMoreTrigger: number = 0;
  @State homeLoadMoreLocked: boolean = false;
  @State homeScrollAtEnd: boolean = false;
  private mainScroller: Scroller = new Scroller();
  /** 正在加载的目标页，避免同一页重复请求，但不阻挡切换到其他页 */
  private pendingPages: Set<number> = new Set<number>();

  async aboutToAppear(): Promise<void> {
    console.info('[HomeView] aboutToAppear');
    AppStorage.setOrCreate('home_latest_page_loading', false);
    await this.loadData();
  }

  /** 首页数据全部实时拉取（列表不落库），只把漫画摘要写入 album 表 */
  async loadData(): Promise<void> {
    this.loadFailed = false;
    this.isLoading = this.latestAlbums.length === 0 && this.sections.length === 0;
    await this.refresh();
  }

  /** 首页卡片展示模型：列表组件（AlbumList）统一渲染，这里只做一次信息登记 */
  private albumById: Map<number, JmAlbumInfo> = new Map<number, JmAlbumInfo>();

  @Builder
  BannerCapsule(icon: Resource, label: ResourceStr, tint: ResourceColor, onTap: () => void) {
    Column() {
      Image(icon)
        .width(24)
        .height(24)
        .fillColor(tint)
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.fg'))
        .margin({ top: 6 })
    }
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .onClick(onTap)
  }

  /** 官方横滑区四角角标：更新（左上）、分类（右上）、点赞（左下）、收藏（右下） */
  @Builder
  SectionCardOverlay(album: AlbumViewModel, showUpdate: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (showUpdate && this.updatedIds.has(album.id)) {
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

    Stack({ alignContent: Alignment.BottomStart }) {
      Stack() {
        Image($r('app.media.cover_favorite'))
          .width(24)
          .height(24)
          .fillColor(this.likedIds.has(album.id)
            ? $r('app.color.red_600') : $r('app.color.og'))
      }
      .padding(2)
      .borderRadius(2)
      .backgroundColor($r('app.color.cover_action_bg'))
      .margin({ left: 8, bottom: 8 })
      .onClick(() => this.handleLike(album))
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)

    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        SymbolGlyph(this.favoritedIds.has(album.id)
          ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'))
          .fontSize(24)
          .fontColor([this.favoritedIds.has(album.id)
            ? $r('app.color.og') : $r('app.color.on_og')])
      }
      .padding(2)
      .borderRadius(2)
      .backgroundColor($r('app.color.cover_action_bg'))
      .margin({ right: 8, bottom: 8 })
      .onClick(() => this.handleFavorite(album))
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  /** 官方 slide：p-2 + 128×171 封面 + 标题/作者 */
  @Builder
  SectionSwiperCard(album: AlbumViewModel, showUpdate: boolean) {
    Column() {
      CoverInfoView({
        src: album.coverUrl,
        imageAlt: `${album.id}`,
        viewWidth: '100%',
        viewHeight: 171,
        title: album.name,
        author: album.author,
        onCoverClick: () => this.openAlbum(album),
        onTitleClick: () => this.openAlbum(album),
        coverOverlay: () => {
          this.SectionCardOverlay(album, showUpdate)
        }
      })
    }
    .width('100%')
    .padding(5)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  BannerCapsules() {
    Column() {
      Row() {
        Row() {
          this.BannerCapsule($r('app.media.banner_latest_send'), $r('app.string.banner_latest'),
            $r('app.color.orange_500'), () => this.jumpCategory('', 'mr'))
          this.BannerCapsule($r('app.media.banner_hot_whatshot'), $r('app.string.banner_hot_ranking'),
            $r('app.color.red_500'), () => this.jumpCategory('doujin', 'mv'))
          this.BannerCapsule($r('app.media.banner_hanman_aod'), $r('app.string.banner_hanman'),
            $r('app.color.indigo_500'), () => this.jumpCategory('hanman', 'mr'))
          this.BannerCapsule($r('app.media.banner_single_import_contacts'), $r('app.string.banner_single_book'),
            $r('app.color.teal_500'), () => this.jumpCategory('single', 'mr'))
          this.BannerCapsule($r('app.media.banner_novel_auto_stories'), $r('app.string.novel_novel'),
            $r('app.color.orange_600'), () => AppStorage.setOrCreate('tabJumpTo', 2))
          Column() {
            Image($r('app.media.banner_sponsor_coin'))
              .width(24)
              .height(24)
            Text($r('app.string.banner_sponsor'))
              .fontSize(12)
              .fontColor($r('app.color.fg'))
              .margin({ top: 6 })
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .onClick(() => ErrorCenter.toast('赞助功能未接入'))
        }
        .width('92%')
        .padding({
          left: 4,
          right: 4,
          top: 8,
          bottom: 8
        })
        .justifyContent(FlexAlign.SpaceAround)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.white_bbk'))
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
      .onClick(() => navPush('WeekPage'))
    }
    .width('100%')
    .margin({ top: 12 })
  }

  /** 官方 5169 ie：右下角两个圆形浮层按钮，按滚动位置切换两组 */
  @Builder
  FloatingButtons() {
    if (this.homeScrolled) {
      Column() {
        Image($r('app.media.float_expand_less'))
          .width(24)
          .height(24)
      }
      .width(45)
      .height(45)
      .borderRadius(23)
      .backgroundColor($r('app.color.nbk'))
      .justifyContent(FlexAlign.Center)
      .position(this.floatingPosition(230))
      .onClick(() => {
        // 官方 ie：bs() = window.scrollTo({ top: 0, behavior: 'smooth' })
        this.mainScroller.scrollTo({
          xOffset: 0,
          yOffset: 0,
          animation: { duration: 300, curve: Curve.EaseInOut }
        });
      })

      Column() {
        Image($r('app.media.float_casino'))
          .width(24)
          .height(24)
      }
      .width(45)
      .height(45)
      .borderRadius(23)
      .backgroundColor($r('app.color.nbk'))
      .justifyContent(FlexAlign.Center)
      .position(this.floatingPosition(179))
      .onClick(() => this.openRandomAlbum())
    } else {
      Column() {
        Image($r('app.media.float_coffee'))
          .width(24)
          .height(24)
      }
      .width(45)
      .height(45)
      .borderRadius(23)
      .backgroundColor($r('app.color.og'))
      .justifyContent(FlexAlign.Center)
      .position(this.floatingPosition(230))
      .onClick(() => ErrorCenter.toast('赞助功能未接入'))

      Column() {
        Image($r('app.media.top_icon_calendar'))
          .width(24)
          .height(24)
      }
      .width(45)
      .height(45)
      .borderRadius(23)
      .backgroundColor($r('app.color.og'))
      .justifyContent(FlexAlign.Center)
      .position(this.floatingPosition(179))
      .onClick(() => ErrorCenter.toast('每日签到未接入'))
    }
  }

  build() {
    Stack() {
      Refresh({ refreshing: $$this.isRefreshing }) {
        List({ scroller: this.mainScroller }) {
          ListItem() {
            this.BannerCapsules()
          }
          .width('100%')

          ListItem() {
            Column() {
              if (this.isLoading) {
                // 整页首屏加载由外层 LoadingDialog 覆盖层承担，这里仅占位避免列表跳动
                Column()
                  .width('100%')
                  .height(300)
              } else if (this.loadFailed && this.sections.length === 0 && this.latestAlbums.length === 0) {
                Column() {
                  Text($r('app.string.crash_title'))
                    .fontSize(16)
                    .fontColor($r('app.color.lgy'))
                  Button($r('app.string.crash_reload'))
                    .fontSize(14)
                    .fontColor($r('app.color.on_og'))
                    .backgroundColor($r('app.color.og'))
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
                    .fontColor($r('app.color.lgy'))
                }
                .width('100%')
                .height(300)
                .justifyContent(FlexAlign.Center)
              } else {
                // ── 官方 mainList：推广分区按服务端顺序，Swiper 横滑（slidesPerView 3） ──
                ForEach(this.sections, (section: PromoteSectionVM) => {
                  Column() {
                    Row() {
                      Text(this.getSectionTitle(section))
                        .fontSize(14)
                        .fontWeight(FontWeight.Normal)
                        .lineHeight(20)
                        .fontColor($r('app.color.fg'))
                        .layoutWeight(1)

                      Text($r('app.string.comic_see_more'))
                        .fontSize(14)
                        .lineHeight(20)
                        .fontColor($r('app.color.og'))
                        .onClick(() => this.onSectionMore(this.getSectionTitle(section),
                          section.key, section.type, section.slug))
                    }
                    .width('100%')
                    .padding({
                      left: 8,
                      right: 8,
                      top: 12,
                      bottom: 8
                    })

                    List() {
                      ForEach(section.cards, (album: AlbumViewModel) => {
                        ListItem() {
                          this.SectionSwiperCard(album, section.key === '26')
                        }
                        .width('33.33%')
                      }, (album: AlbumViewModel) => `${album.id}`)
                    }
                    .listDirection(Axis.Horizontal)
                    .scrollBar(BarState.Off)
                    .width('100%')
                  }
                  .width('100%')
                  .backgroundColor($r('app.color.white_nbk'))
                  .margin({ top: 10 })
                }, (section: PromoteSectionVM) => section.key)

                if (this.latestAlbums.length > 0) {
                  AlbumList({
                    items: this.cardsOf(this.latestAlbums),
                    sectionBg: $r('app.color.white_nbk'),
                    title: $r('app.string.comic_latest_uploads'),
                    dataVersion: this.latestDataVersion,
                    useOwnScroll: false,
                    scrollMode: this.listScrollMode,
                    currentPage: this.latestPage + 1,
                    totalPages: this.latestTotalPages,
                    loadMoreTrigger: this.homeLoadMoreTrigger,
                    loadMoreLocked: this.homeLoadMoreLocked,
                    scrollAtEnd: this.homeScrollAtEnd,
                    onLoadMore: () => {
                      this.loadMoreLatest();
                    },
                    onPageChange: (page: number) => {
                      this.goLatestPage(page);
                    },
                    onItemClick: (album: AlbumViewModel) => this.openAlbum(album),
                    showMark: true,
                    favoritedIds: Array.from(this.favoritedIds),
                    showLike: true,
                    likedIds: Array.from(this.likedIds),
                    onLikeClick: (album: AlbumViewModel) => this.handleLike(album),
                    onFavoriteClick: (album: AlbumViewModel) => this.handleFavorite(album)
                  })
                    .margin({ top: 10 })
                }
              }
            }
            .width('100%')
            .padding({ bottom: this.bottomSafeHeight + 100 })
          }
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
        .backgroundColor($r('app.color.default_bg'))
      .onDidScroll(() => {
        this.homeScrollAtEnd = this.mainScroller.isAtEnd();
        this.homeScrolled = this.mainScroller.currentOffset().yOffset > 100;
      })
        .onScrollStop(() => {
          this.homeScrolled = this.mainScroller.currentOffset().yOffset > 100;
      })
        .onReachEnd(() => {
          this.homeScrollAtEnd = true;
          // 首屏不加载“最新上架”，触底才拉第一页（官方行为）
          if (this.latestAlbums.length === 0 && !this.latestRequested && !this.isLoading) {
            this.loadFirstLatest();
            return;
          }
          this.homeLoadMoreTrigger++;
        })
      }
      .onRefreshing(() => {
        this.pullRefresh();
      })
      .width('100%')
      .height('100%')

      this.FloatingButtons()

      // 官方 5169 首屏/整页加载：复用 LoadingDialog（对应模块 25764 覆盖层）
      if (this.isLoading) {
        Column() {
          LoadingDialog()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .zIndex(40)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
  }

  /** 浮层按钮落位：默认右下；智感握姿左手握持（gripBtnPos=2）时换到左下 */
  private floatingPosition(bottomValue: number): Edges {
    if (this.gripBtnPos === 2) {
      return { left: 10, bottom: bottomValue } as Edges;
    }
    return { right: 10, bottom: bottomValue } as Edges;
  }

  private cardsOf(list: JmAlbumInfo[]): AlbumViewModel[] {
    let cards: AlbumViewModel[] = [];
    for (let info of list) {
      this.albumById.set(info.id, info);
      cards.push(AlbumViewModel.fromJmAlbumInfo(info,
        this.apiService.coverSource(info.id, '_3x4', info.image)));
    }
    return cards;
  }

  private infoOf(albumId: number): JmAlbumInfo {
    return this.albumById.get(albumId) as JmAlbumInfo;
  }

  /** promote 快照 → 页面状态；latest 由分页读取单独维护 */

  /** 角标回调：AlbumList 只用 id，这里换回 JmAlbumInfo 走原有逻辑 */
  private handleLike(album: AlbumViewModel): void {
    if (this.albumById.has(album.id)) {
      this.onLikeClick(this.infoOf(album.id));
    }
  }

  private handleFavorite(album: AlbumViewModel): void {
    if (this.albumById.has(album.id)) {
      this.onFavoriteClick(this.infoOf(album.id));
    }
  }

  /**
   * 官方 comic.see_more 分流（同步决策，不阻塞跳转）：
   * - category_id 类型 → /categories?slug= → 切分类 Tab
   * - promote 类型（含 id=26 连载更新）→ /comic?id={id}&title= → SectionMorePage
   *
   * 依据 5169.f3744612.chunk.js：
   *   "promote"===e.type && /comic?id=
   *   e.type?.includes("category_id") && /categories?slug=
   *
   * 分区 title/type/slug 来自 /promote 响应，首页渲染时已持有，这里不再二次请求。
   */
  onSectionMore(title: string, sectionId: string,
    sectionType: string, sectionSlug: string): void {
    let isCategory: boolean = sectionType.includes('category_id') || sectionSlug.length > 0;
    console.info(`[HomeView] see_more id=${sectionId} type=${sectionType} slug=${sectionSlug}`);
    if (isCategory) {
      if (sectionSlug.length > 0) {
        this.jumpCategory(sectionSlug, '');
      } else {
        AppStorage.setOrCreate('tabJumpTo', 1);
      }
      return;
    }
    let params: SectionMoreParams = {
      id: sectionId,
      title: title
    } as SectionMoreParams;
    navPush('SectionMorePage', params);
  }

  /** 官方首页胶囊链接：/categories?slug=xxx&sort=xxx 等价跳分类页并指定分类与排序 */
  private jumpCategory(slug: string, order: string): void {
    AppStorage.setOrCreate('categoryJumpSlug', slug);
    AppStorage.setOrCreate('categoryJumpOrder', order);
    AppStorage.setOrCreate('categoryJumpTick', Date.now());
    AppStorage.setOrCreate('tabJumpTo', 1);
  }

  private syncLatestPageLoadingState(): void {
    let loading = this.pendingPages.size > 0 || this.latestLoadingMore;
    this.isPaging = loading;
    AppStorage.setOrCreate('home_latest_page_loading', loading);
  }

  /**
   * 设置页切换全局模式：官方（8346）会清空 latestList 等列表缓存，再由页面重新拉取。
   */
  private onListModeChanged(): void {
    if (this.isLoading) {
      return;
    }
    this.latestRequested = false;
    this.latestPage = 0;
    this.latestTotalPages = 1;
    this.latestAlbums = [];
    this.latestDataVersion++;
    this.latestHasMore = true;
    this.homeLoadMoreTrigger = 0;
    this.homeLoadMoreLocked = false;
    this.loadData();
  }

  /** 首屏只读第一页；后续页由触底或翻页按钮逐页加载 */

  /** 网络分区 → 页面状态（列表不落库） */
  private applyPromote(sectionsData: JmPromoteSection[]): boolean {
    let sections: PromoteSectionVM[] = [];
    let updated: Set<number> = new Set<number>();
    for (let i = 0; i < sectionsData.length; i++) {
      let section = sectionsData[i];
      let albums: JmAlbumInfo[] = [];
      for (let raw of section.content ?? []) {
        albums.push(respToJmAlbumInfo(raw));
      }
      if (albums.length === 0) {
        continue;
      }
      let key: string = section.id !== undefined && section.id !== null ? String(section.id) : `promote-${i}`;
      if (key === '26') {
        for (let album of albums) {
          if (this.isRecentUpdate(album)) {
            updated.add(album.id);
          }
        }
      }
      sections.push({
        key: key,
        title: section.title || '',
        type: section.type ?? '',
        slug: section.slug ?? '',
        albums: albums,
        cards: this.cardsOf(albums),
      } as PromoteSectionVM);
    }
    this.updatedIds = updated;
    this.sections = sections;
    return this.latestAlbums.length > 0 || sections.length > 0;
  }

  /** 官方规则：total 有效时按 30 条/页计算，否则显示 9500 页 */
  private latestPageLimit(total: number): number {
    if (total > 0) {
      return Math.max(1, Math.ceil(total / LATEST_PAGE_SIZE));
    }
    return LATEST_FALLBACK_PAGES;
  }

  /** 拉取指定页最新上传（列表不落库），返回该页漫画 */
  private async loadLatestPage(page: number, force: boolean = false): Promise<JmAlbumInfo[]> {
    let result = await this.repo.get<AlbumPage>(DataResource.feedLatest(page),
      force ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
    if (result === null) {
      return [];
    }
    let albums: JmAlbumInfo[] = [];
    let seen = new Set<number>();
    for (let raw of result.list) {
      let album = respToJmAlbumInfo(raw);
      if (album.id > 0 && !seen.has(album.id)) {
        seen.add(album.id);
        albums.push(album);
      }
    }
    this.latestTotalPages = this.latestPageLimit(result.total);
    return albums;
  }

  /** 从本地专辑库恢复点赞/收藏状态，让首页四角与详情页一致 */
  private async loadCoverStates(): Promise<void> {
    let states = await this.collectCoverStates(this.latestAlbums);
    this.likedIds = states.liked;
    this.favoritedIds = states.favorited;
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
    let cache = await CacheManager.getInstance();
    for (let id of cache.getLikedItems()) {
      liked.add(id);
    }
    if (ids.length > 0) {
      let summaries = await MemoryCache.getInstance().summaries(ids);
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

  private showToast(message: string): void {
    ErrorCenter.toast(message);
  }

  /**
   * 联网刷新：官方行为是首屏只拉 /promote（mainList），底部“最新上架”不随启动加载，
   * 触底后才拉第一页；翻页模式没有触底，因此在首屏加载。
   */
  private async refresh(force: boolean = false): Promise<void> {
    try {
      let needLatest: boolean = this.latestRequested || !this.listScrollMode;
      if (needLatest) {
        this.latestRequested = true;
      }
      let albums: JmAlbumInfo[] = needLatest
        ? await this.loadLatestPage(0, force)
        : this.latestAlbums;
      let promote = await this.repo.get<PromoteSnapshot>(DataResource.feedPromote(),
        force ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
      let sectionsData: JmPromoteSection[] = promote !== null ? promote.sections : [];
      this.latestAlbums = albums;
      this.latestDataVersion++;
      this.latestPage = 0;
      this.nextLatestPage = 1;
      this.latestHasMore = needLatest;
      this.latestLoadFailed = false;
      this.homeLoadMoreTrigger = 0;
      this.homeLoadMoreLocked = false;
      this.homeScrollAtEnd = false;
      if (!this.applyPromote(sectionsData)) {
        this.loadFailed = true;
      }
      await this.loadCoverStates();
    } catch (err) {
      console.error('[HomeView] load error:', JSON.stringify(err));
      // 已有内容时不打扰用户，只有全空才提示加载失败
      this.loadFailed = this.latestAlbums.length === 0 && this.sections.length === 0;
    } finally {
      this.isLoading = false;
    }
  }

  private getCoverHeight(): number {
    return 171;
  }

  /** 最新上传三列网格：左右 padding 8 + 两道 8 间距 */
  private getGridCardWidth(): number {
    let width = this.swiperWidth > 0 ? this.swiperWidth : this.screenWidth;
    return Math.max(0, (width - 32) / 3);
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

  /** 统一列表组件回调：卡片模型 → 详情页 */
  private openAlbum(album: AlbumViewModel): void {
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  /** 官方 5169 ie：randomItem = g9(ge[0].content, 1)，从首分区随机取一本跳详情 */
  private openRandomAlbum(): void {
    if (this.sections.length === 0 || this.sections[0].albums.length === 0) {
      ErrorCenter.toast('暂无随机漫画');
      return;
    }
    let albums: JmAlbumInfo[] = this.sections[0].albums;
    let album: JmAlbumInfo = albums[Math.floor(Math.random() * albums.length)];
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  private isRecentUpdate(album: JmAlbumInfo): boolean {
    // 官方用 update_at 判断（"26"===id && days(update_at) <= 3），没有时退回 addtime
    let raw: string = album.update_at !== undefined && album.update_at !== ''
      ? album.update_at
      : (album.addtime ?? '');
    if (raw === '') {
      return false;
    }
    let updatedAt = Number(raw);
    if (!Number.isFinite(updatedAt) || updatedAt <= 0) {
      return false;
    }
    // 服务端时间戳为秒；官方首页「更新」角标只在 3 天内显示
    return Date.now() - updatedAt * 1000 <= 3 * 24 * 60 * 60 * 1000;
  }

  /** 翻页模式：直接向服务器请求目标页并替换列表 */
  private async goLatestPage(page: number): Promise<void> {
    let target = Math.max(0, page - 1);
    if (this.listScrollMode || this.isLoading) {
      return;
    }
    if (target === this.latestPage || this.pendingPages.has(target)) {
      return;
    }
    this.pendingPages.add(target);
    this.isPaging = true;
    this.syncLatestPageLoadingState();
    try {
      let albums = await this.loadLatestPage(target);
      if (albums.length > 0) {
        if (target !== this.latestPage) {
          this.mainScroller.scrollToIndex(2, true, ScrollAlign.START);
        }
        let states = await this.collectCoverStates(albums);
        this.likedIds = states.liked;
        this.favoritedIds = states.favorited;
        this.latestAlbums = albums;
        this.latestDataVersion++;
        this.latestPage = target;
        this.nextLatestPage = target + 1;
      }
    } catch (err) {
      console.error('[HomeView] latest page error:', JSON.stringify(err));
      this.latestLoadFailed = true;
    } finally {
      this.pendingPages.delete(target);
      this.isPaging = false;
      this.syncLatestPageLoadingState();
    }
  }

  /** 触底后首次加载“最新上架”第一页 */
  private async loadFirstLatest(): Promise<void> {
    this.latestRequested = true;
    this.latestLoadingMore = true;
    this.latestLoadFailed = false;
    this.syncLatestPageLoadingState();
    try {
      let albums = await this.loadLatestPage(0);
      this.latestAlbums = albums;
      this.latestDataVersion++;
      this.latestPage = 0;
      this.nextLatestPage = 1;
      this.latestHasMore = albums.length > 0;
      await this.loadCoverStates();
    } catch (err) {
      console.error('[HomeView] first latest load error:', JSON.stringify(err));
      this.latestLoadFailed = true;
      this.latestRequested = false;
    } finally {
      this.latestLoadingMore = false;
      this.syncLatestPageLoadingState();
      this.homeLoadMoreLocked = false;
    }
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
      let nextPage = await this.loadLatestPage(page);
      if (nextPage.length === 0) {
        this.latestHasMore = false;
        return;
      }
      let before = this.latestAlbums.length;
      let albums = this.latestAlbums.slice();
      let seen = new Set<number>();
      for (let album of albums) {
        seen.add(album.id);
      }
      for (let album of nextPage) {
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

  /** 下拉刷新：重新拉 /promote 与 latest 第一页（列表不落库） */
  private async pullRefresh(): Promise<void> {
    if (this.isLoading) {
      this.isRefreshing = false;
      return;
    }
    if (this.isPulling) {
      return;
    }
    this.isPulling = true;
    try {
      await this.refresh(true);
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
    let cache = await CacheManager.getInstance();
    // 官方：先写本地 likedItems，再请求服务端
    cache.addLikedItem(album.id);
    let next = new Set<number>(this.likedIds);
    next.add(album.id);
    this.likedIds = next;
    try {
      let resp = await this.apiService.addLike({ 'id': album.id.toString() });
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

