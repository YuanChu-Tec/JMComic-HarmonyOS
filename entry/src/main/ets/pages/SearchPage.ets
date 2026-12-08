import { display, curves } from '@kit.ArkUI';
import { ApiService } from '../network/ApiService';
import { AlbumViewModel } from '../models/Album';
import { AlbumDao } from '../storage/AlbumDao';
import { CacheManager } from '../common/CacheManager';
import { DataRepository, DataPolicy, DataChangeCallback } from '../repository/DataRepository';
import { FeedSnapshot } from '../repository/FeedSnapshot';
import { SearchFeedProvider } from '../repository/SearchFeedProvider';
import { ORDER_NAME_MAP, TIME_NAME_MAP, PAGE_SIZE_SEARCH } from '../common/Constants';
import { navPush, navPop } from '../common/NavHelper';
import { AlbumDetailParams } from '../common/RouteParams';
import { HAIRLINE_BORDER } from '../common/UiEffects';
import { SmartSideBar, SideBarItemData } from '../common/SmartSideBar';
import { PageGroup, AlbumGroupView, AlbumRowDataSource } from '../common/AlbumGroupList';

/** 距列表尾部还剩多少组时开始预加载下一页 */
const PRELOAD_GROUPS: number = 1;

const SEARCH_ORDER_OPTIONS: string[] = ['mr', 'mv', 'tf', 'mp', 'mv_t', 'mv_w', 'mv_m'];
const SEARCH_TIME_OPTIONS: string[] = ['a', 't', 'w', 'm'];
/** 每页条数可选项 */
const SEARCH_PAGE_SIZE_OPTIONS: number[] = [20, 40, 60, 80];

/** 一个 UI 页对应的服务端页范围与条索引范围 */
interface PageRange {
  startIdx: number;
  endIdx: number;
  spStart: number;
  spEnd: number;
}



@Component
struct SearchPage {
  @State keyword: string = '';
  /** 按页分组的唯一数据容器：翻页只看当前组，滑动按页号顺序渲染全部组 */
  @State pageGroups: PageGroup[] = [];
  @State isLoading: boolean = false;
  @State hasSearched: boolean = false;
  @State currentPage: number = 1;
  @State totalCount: number = 0;
  @State totalPages: number = 1;
  @State searchHistory: string[] = [];
  /** 关键词 → 上次阅读的绝对条索引，仅用于历史项展示 */
  @State historyAnchors: Map<string, number> = new Map<string, number>();
  /** 关键词 → 服务端 total，用于历史项算 N */
  @State historyTotals: Map<string, number> = new Map<string, number>();
  @State historyEditMode: boolean = false;
  @State searchFailed: boolean = false;
  /** 本页是否已经拉过结果：避免加载中误判为"未找到" */
  @State resultLoaded: boolean = false;
  @State filterOrder: string = 'mr';
  @State filterTime: string = 'a';
  /** 搜索结果排序方向：false 正序（API 原始顺序），true 倒序（本地反转显示） */
  @State sortDescending: boolean = false;
  @State showFilterSheet: boolean = false;
  /** 下拉刷新指示器：只有搜索态下才会亮起 */
  @State isRefreshing: boolean = false;
  /** 翻页模式 false / 滑动模式 true */
  @State scrollMode: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;

  private apiService: ApiService = ApiService.getInstance();
  private cache: CacheManager | null = null;
  private repo: DataRepository = DataRepository.getInstance();
  private isPulling: boolean = false;
  private isSearching: boolean = false;
  /** 用户设置的每页条数，两种模式都生效 */
  private displayPageSize: number = PAGE_SIZE_SEARCH;
  private serverPageSize: number = PAGE_SIZE_SEARCH;
  /** 滑动模式列表里已加载的最小/最大页码；触顶触底按它们加载 */
  private loadedMinPage: number = 0;
  private loadedMaxPage: number = 0;
  /** 滑动模式触顶/触底加载锁 */
  private isLoadingEdge: boolean = false;
  /** 上一展示页已经用到的 sp；不在这个集合里的 sp 才下载，避免重复请求 */
  private shownSps: Set<number> = new Set<number>();
  /** 已订阅刷新回调的 feedKey → 回调引用，页面销毁时逐个反订阅 */
  private subscribedCallbacks: Map<string, DataChangeCallback> = new Map<string, DataChangeCallback>();

  private resultScroller: Scroller = new Scroller();
  private pageJumpDialog: CustomDialogController | null = null;
  private isTablet: boolean = (display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels) >= 600;

  // NavDestination 标准入口：参数与数据加载移入 onReady
  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    this.cache = await CacheManager.getInstance();
    this.searchHistory = this.cache.getSearchHistory();
    await this.refreshHistoryPages();
    this.displayPageSize = this.cache.getSearchPageSize();
    this.scrollMode = this.cache.isSearchScrollMode();
    let params = ctx.pathInfo.param as Record<string, string> | null;
    if (params && params.keyword) {
      this.keyword = params.keyword;
      // 用断点的绝对条索引按当前模式反算上次页，重启后回到上次位置
      let targetPage = 1;
      let flash = this.cache.loadSearchAnchor(this.keyword.trim());
      if (flash >= 0) {
        targetPage = Math.floor(flash / Math.max(1, this.displayPageSize)) + 1;
      }
      this.doSearch(true, targetPage);
    }
  }

  private async onPageShown(): Promise<void> {
    if (!this.cache) {
      this.cache = await CacheManager.getInstance();
    }
    // 重进页面：清掉 sp 范围，进入当前页时必然与 -1 不同，立即刷新列表
    if (this.hasSearched && this.keyword.trim().length > 0
      && !/^\d+$/.test(this.keyword.trim()) && !this.isSearching) {
      this.repo.clearType('searchFeed');
      this.shownSps.clear();
      await this.loadPage(this.currentPage);
    }
  }

  aboutToDisappear(): void {
    // 反订阅全部刷新回调：repo 是单例，页面销毁后回调仍持有本页实例会造成泄漏
    this.subscribedCallbacks.forEach((cb: DataChangeCallback, key: string) => {
      this.repo.unsubscribe('searchFeed', key, cb);
    });
    this.subscribedCallbacks.clear();
  }

  /** 从缓存里把每个历史关键词的绝对索引与 total 读出来 */
  private async refreshHistoryPages(): Promise<void> {
    let anchors = new Map<string, number>();
    let totals = new Map<string, number>();
    if (this.cache) {
      for (let kw of this.searchHistory) {
        let flash = this.cache.loadSearchAnchor(kw);
        if (flash >= 0) {
          anchors.set(kw, flash);
        }
        let feed = await AlbumDao.loadFeed(this.searchServerKey(kw, 1));
        if (feed.total > 0) {
          totals.set(kw, feed.total);
        }
      }
    }
    this.historyAnchors = anchors;
    this.historyTotals = totals;
  }

  /** 历史项显示：把绝对索引按当前每页条数反算成 n/N */
  private historyPageText(kw: string): string {
    let index = this.historyAnchors.get(kw);
    if (index === undefined) {
      return '';
    }
    let size = Math.max(1, this.displayPageSize);
    let n = Math.floor(index / size) + 1;
    let total = this.historyTotals.get(kw) ?? 0;
    let nPages = total > 0 ? Math.ceil(total / size) : n;
    return `${n}/${nPages}`;
  }

  /** 清空搜索历史：历史块淡出上移、芯片缩小淡出、空态延迟淡入（transition 驱动） */
  private clearHistoryAnimated(): void {
    if (this.searchHistory.length === 0) {
      return;
    }
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      if (this.cache) {
        this.cache.clearSearchHistory();
        this.searchHistory = [];
        this.historyEditMode = false;
      }
    });
  }

  private isFilterActive(): boolean {
    return this.filterOrder !== 'mr' || this.filterTime !== 'a';
  }

  private isFixedRankOrder(order: string): boolean {
    return order === 'mv_t' || order === 'mv_w' || order === 'mv_m';
  }

  private filterSummaryText(): string {
    let orderLabel = ORDER_NAME_MAP[this.filterOrder] ?? '最新';
    let parts: string[] = [orderLabel];
    if (!this.isFixedRankOrder(this.filterOrder) && this.filterTime !== 'a') {
      parts.push(TIME_NAME_MAP[this.filterTime] ?? '全部');
    }
    if (this.totalCount > 0) {
      parts.push(`共 ${this.totalCount} 部`);
    }
    return parts.join(' · ');
  }

  private searchServerKey(kw: string, serverPage: number): string {
    return `search:${kw}:${this.filterOrder}:${this.filterTime}:sp${serverPage}`;
  }

  /** UI 页 → 服务端页范围 + 条索引范围，所有分页换算的唯一入口 */
  private pageRange(target: number, size: number): PageRange {
    let startIdx = (target - 1) * size;
    let endIdx = target * size;
    return {
      startIdx: startIdx,
      endIdx: endIdx,
      spStart: Math.floor(startIdx / this.serverPageSize) + 1,
      spEnd: Math.floor((endIdx - 1) / this.serverPageSize) + 1
    } as PageRange;
  }

  /**
   * 写入某一页：有则替换该组，无则按页号插入。
   * 翻页 / 触顶 / 触底 / 跳转 / 刷新都是这一个动作，不再区分追加与替换。
   */
  private upsertPage(page: number, albums: AlbumViewModel[]): void {
    let groups = this.pageGroups.slice();
    let idx = -1;
    for (let i = 0; i < groups.length; i++) {
      if (groups[i].page === page) {
        idx = i;
        break;
      }
    }
    // 数据源跟随数据：同一页复用已有数据源，只换内容；新页才建新的
    let source = idx >= 0 ? groups[idx].source : new AlbumRowDataSource();
    this.applySourceOrder(source, albums);
    if (idx >= 0) {
      groups[idx] = { page: page, albums: albums, source: source } as PageGroup;
    } else {
      groups.push({ page: page, albums: albums, source: source } as PageGroup);
      groups.sort((a: PageGroup, b: PageGroup) => a.page - b.page);
    }
    this.pageGroups = groups;
    this.syncLoadedRange();
  }

  /** 页边界由分组首尾推导，不再手工维护 */
  private syncLoadedRange(): void {
    if (this.pageGroups.length === 0) {
      this.loadedMinPage = 0;
      this.loadedMaxPage = 0;
      return;
    }
    this.loadedMinPage = this.pageGroups[0].page;
    this.loadedMaxPage = this.pageGroups[this.pageGroups.length - 1].page;
  }

  /** 清空所有页组（新搜索 / 换筛选 / 滑动模式跳转重置起点） */
  private clearPages(): void {
    this.pageGroups = [];
    this.loadedMinPage = 0;
    this.loadedMaxPage = 0;
  }

  /** 当前要渲染的组：翻页只显示当前页，滑动按页号顺序显示全部组；倒序时整组反转 */
  private visibleGroups(): PageGroup[] {
    let groups: PageGroup[];
    if (this.scrollMode) {
      groups = this.pageGroups;
    } else {
      groups = this.pageGroups.filter((g: PageGroup) => g.page === this.currentPage);
    }
    if (this.sortDescending) {
      return groups.slice().reverse();
    }
    return groups;
  }

  /**
   * 把一组卡片按当前排序方向写回行数据源。
   * 倒序只反转行数据源内容，组内原始 albums 保持 API 顺序，切回正序无需二次换算。
   */
  private applySourceOrder(source: AlbumRowDataSource, albums: AlbumViewModel[]): void {
    if (this.sortDescending) {
      source.setAlbums(albums.slice().reverse(), this.columnCount());
    } else {
      source.setAlbums(albums, this.columnCount());
    }
  }

  /** 正序/倒序切换：图标上下翻转 + 列表组重排走同一弹簧动画 */
  private toggleSortOrder(): void {
    this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
      this.sortDescending = !this.sortDescending;
      let groups = this.pageGroups.slice();
      for (let group of groups) {
        this.applySourceOrder(group.source, group.albums);
      }
      this.pageGroups = groups;
    });
    this.showToast(`已切换为${this.sortDescending ? '倒序' : '正序'}`);
  }

  /** 每行放几列：手机两列，平板四列 */
  private columnCount(): number {
    return this.isTablet ? 4 : 2;
  }

  /** 卡片宽度：留出列间距与左右内边距 */
  private cardWidth(): string {
    return this.isTablet ? '22%' : '47%';
  }



  /** 当前展示的卡片总数（用于空态判断） */
  private visibleCount(): number {
    let groups = this.visibleGroups();
    let count = 0;
    for (let g of groups) {
      count += g.albums.length;
    }
    return count;
  }

  /** 从某服务端页的 albums 中切出本 UI 页落在这一页的部分 */
  private sliceServerAlbums(albums: AlbumViewModel[], sp: number, range: PageRange): AlbumViewModel[] {
    let offset = (sp - 1) * this.serverPageSize;
    let localStart = Math.max(0, range.startIdx - offset);
    let localEnd = Math.min(albums.length, range.endIdx - offset);
    let sliced: AlbumViewModel[] = [];
    for (let i = localStart; i < localEnd; i++) {
      sliced.push(albums[i]);
    }
    return sliced;
  }

  /**
   * 通过 DataRepository 读一个服务端页：调用方只给 key，不问本地有没有、不碰网络。
   * Refresh 会立即返回本地并后台下载；订阅回调负责把新数据增量同步到 UI。
   */
  private async readServerPage(
    kw: string,
    serverPage: number,
    policy: DataPolicy
  ): Promise<FeedSnapshot | null> {
    let key = SearchFeedProvider.key(kw, this.filterOrder, this.filterTime, serverPage);
    let snapshot = await this.repo.get<FeedSnapshot>('searchFeed', key, policy);
    if (snapshot !== null) {
      // 同一个 key 只订阅一次，避免刷新回调被重复触发
      if (!this.subscribedCallbacks.has(key)) {
        let cb: DataChangeCallback = (): void => {
          if (this.hasSearched) {
            this.reloadFromLocal();
          }
        };
        this.subscribedCallbacks.set(key, cb);
        this.repo.subscribe('searchFeed', key, cb);
      }
      if (serverPage === 1 && snapshot.albums.length > 0
        && snapshot.total > snapshot.albums.length) {
        this.serverPageSize = snapshot.albums.length;
      }
    }
    return snapshot;
  }

  /** 后台刷新完成后：只重切当前页那一组，不动其它页 */
  private reloadFromLocal(): void {
    let kw = this.keyword.trim();
    if (kw.length === 0) return;
    let range = this.pageRange(this.currentPage, Math.max(1, this.displayPageSize));
    let albums: AlbumViewModel[] = [];
    let total = 0;
    for (let sp = range.spStart; sp <= range.spEnd; sp++) {
      let key = SearchFeedProvider.key(kw, this.filterOrder, this.filterTime, sp);
      let snapshot = this.repoCache(key);
      if (snapshot === null) continue;
      if (snapshot.total > total) total = snapshot.total;
      let part = this.sliceServerAlbums(snapshot.albums, sp, range);
      for (let album of part) albums.push(album);
    }
    if (albums.length === 0) return;
    this.upsertPage(this.currentPage, albums);
    if (total > 0) {
      this.totalCount = total;
      this.totalPages = Math.max(1, Math.ceil(total / Math.max(1, this.displayPageSize)));
    }
    this.resultLoaded = true;
  }

  /** 从 repo 的内存缓存取快照（同步，刷新回调里用） */
  private repoCache(key: string): FeedSnapshot | null {
    return this.repo.peek<FeedSnapshot>('searchFeed', key);
  }

  async doSearch(isNewSearch: boolean = true, targetPage: number = 1): Promise<void> {
    let kw = this.keyword.trim();
    if (kw.length === 0) return;

    // 纯数字视为 Album ID，直接跳转详情页
    if (/^\d+$/.test(kw)) {
      this.isLoading = true;
      try {
        let resp = await this.apiService.getAlbumDetail(parseInt(kw));
        if (resp.code === 200 && resp.data) {
          if (this.cache) {
            this.cache.addSearchHistory(kw);
            this.searchHistory = this.cache.getSearchHistory();
          }
          navPush('AlbumDetailPage', { albumId: parseInt(kw), albumName: resp.data.name || '' } as AlbumDetailParams);
        } else {
          console.error(`[SearchPage] album id=${kw} not found: ${resp.message}`);
          this.showToast('未找到该漫画');
        }
      } catch (err) {
        console.error(`[SearchPage] album id=${kw} error: ${JSON.stringify(err)}`);
        this.searchFailed = true;
        this.showToast('网络异常，请重试');
      } finally {
        this.isLoading = false;
      }
      return;
    }

    if (isNewSearch) {
      this.historyEditMode = false;
      this.hasSearched = true;
      this.serverPageSize = PAGE_SIZE_SEARCH;
      // 新搜索：清掉仓库缓存与已有页组，进入第一页时必下载
      this.repo.clearType('searchFeed');
      this.shownSps.clear();
      this.clearPages();
      if (this.cache) {
        this.cache.addSearchHistory(kw);
        this.searchHistory = this.cache.getSearchHistory();
        await this.refreshHistoryPages();
      }
    }

    // 新搜索：sp 范围已清为 -1，进入第一页时必刷新
    await this.loadPage(Math.max(1, targetPage));
  }

  /** 进入某页后的收尾：断点、总数、页数 */
  private finishEnterPage(
    kw: string,
    target: number,
    size: number,
    range: PageRange,
    latestTotal: number
  ): void {
    this.resultLoaded = true;
    // 进入某页就记绝对条索引到历史断点
    if (this.cache && kw.length > 0 && !/^\d+$/.test(kw)) {
      let flash = (target - 1) * size;
      this.cache.saveSearchAnchor(kw, flash);
      this.historyAnchors = new Map<string, number>(this.historyAnchors.set(kw, flash));
      if (latestTotal > 0) {
        this.historyTotals = new Map<string, number>(this.historyTotals.set(kw, latestTotal));
      }
    }
    if (latestTotal > 0) {
      this.totalCount = latestTotal;
      // 对外页码一律是 UI 页数：翻页、跳页、断点都用同一语义
      this.totalPages = Math.max(1, Math.ceil(latestTotal / size));
    }
  }

  /**
   * 进入某一页：通过 DataRepository 读数据，写入按页分组。
   * 翻页 / 触顶 / 触底 / 跳转 / 刷新都是同一个事件。
   * @param scrollTop 是否把视口滚到顶部；滑动模式触边加载时必须为 false
   */
  private async loadPage(page: number, scrollTop: boolean = true): Promise<void> {
    let kw = this.keyword.trim();
    if (kw.length === 0) return;
    let size = Math.max(1, this.displayPageSize);
    let limit = this.totalCount > 0
      ? Math.max(1, Math.ceil(this.totalCount / size)) : page;
    let target = Math.max(1, Math.min(limit, page));
    let oldPage = this.currentPage;
    let samePage = oldPage === target;
    if (!samePage || this.visibleCount() === 0) {
      this.resultLoaded = false;
    }
    this.isSearching = true;
    this.isLoading = this.visibleCount() === 0;
    this.searchFailed = false;
    // 滚动模式的当前页由 onScrollIndex 依据可见组决定，这里不覆盖
    if (!this.scrollMode) {
      this.currentPage = target;
    }

    let range = this.pageRange(target, size);
    // 逐个 sp 判断：本次展示已经用到的 sp 走缓存，其余 sp 才下载。
    // 这样 displayPageSize 不是 80 的约数时，跨页重叠的 sp 不会被重复请求。
    let tStart = Date.now();
    let sliced: AlbumViewModel[] = [];
    let latestTotal = this.totalCount;
    let nextSps: Set<number> = new Set<number>();
    let tFetch = 0;
    for (let sp = range.spStart; sp <= range.spEnd; sp++) {
      let policy = this.shownSps.has(sp) ? DataPolicy.LoadIfMissing : DataPolicy.Refresh;
      let t0 = Date.now();
      let snapshot = await this.readServerPage(kw, sp, policy);
      tFetch += Date.now() - t0;
      nextSps.add(sp);
      if (snapshot === null) continue;
      if (snapshot.total > latestTotal) latestTotal = snapshot.total;
      let part = this.sliceServerAlbums(snapshot.albums, sp, range);
      for (let album of part) sliced.push(album);
    }
    this.shownSps = nextSps;

    if (sliced.length > 0) {
      // 唯一写入动作：把这一页放进对应槽位
      this.upsertPage(target, sliced);
      this.finishEnterPage(kw, target, size, range, latestTotal);
    }
    if (scrollTop && !samePage) {
      this.resultScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }
    this.isSearching = false;
    this.isLoading = false;
    console.info(`[SearchPage] loadPage page=${target}, sp=${range.spStart}..${range.spEnd}, ` +
      `fetch=${tFetch}ms, total=${Date.now() - tStart}ms, count=${sliced.length}`);
  }

  /** 补下一页：预加载与触底兜底共用，带并发锁 */
  private loadNextPage(): void {
    if (!this.scrollMode || this.isLoadingEdge || this.isSearching) {
      return;
    }
    let next = this.loadedMaxPage + 1;
    if (next > this.totalPages) {
      return;
    }
    this.isLoadingEdge = true;
    this.loadPage(next, false)
      .finally(() => {
        this.isLoadingEdge = false;
      });
  }

  /** 下拉刷新：对当前页强制联网刷新 */
  private async pullRefresh(): Promise<void> {
    let kw = this.keyword.trim();
    if (this.isPulling || !this.hasSearched || kw.length === 0 || /^\d+$/.test(kw)) {
      this.isRefreshing = false;
      return;
    }
    this.isPulling = true;
    try {
      // 下拉刷新：强制重新下载当前页涉及的 sp
      this.repo.clearType('searchFeed');
      this.shownSps.clear();
      await this.loadPage(this.currentPage > 0 ? this.currentPage : 1);
      if (this.searchFailed) {
        this.showToast('刷新失败，已保留本地内容');
      }
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  private goToPage(page: number): void {
    let target = Math.max(1, Math.min(this.totalPages, page));
    if (target === this.currentPage || this.isSearching) return;
    if (this.scrollMode) {
      // 滑动模式是连续列表：跳转即重置起点，避免列表出现断层
      this.clearPages();
    }
    this.loadPage(target);
  }

  private openPageJumpDialog(): void {
    this.pageJumpDialog = new CustomDialogController({
      builder: PageJumpDialog({
        currentPage: this.currentPage,
        totalPages: this.totalPages,
        onJump: (page: number) => {
          this.goToPage(page);
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.pageJumpDialog.open();
  }

  /** 只更新每页条数并落设置，不触发重载 */
  private setPageSize(size: number): void {
    let clamped = Math.max(20, Math.min(80, Math.floor(size)));
    if (clamped === this.displayPageSize) {
      return;
    }
    this.displayPageSize = clamped;
    if (this.cache) {
      this.cache.setSearchPageSize(clamped);
    }
  }

  private applyFilter(order: string, time: string): void {
    this.showFilterSheet = false;
    let nextTime = this.isFixedRankOrder(order) ? 'a' : time;
    if (this.filterOrder === order && this.filterTime === nextTime) {
      return;
    }
    this.filterOrder = order;
    this.filterTime = nextTime;
    this.clearPages();
    this.doSearch(false, 1);
  }

  private showToast(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message, duration: 2000 });
  }

  /**
   * 稳定的卡片点击回调：每次 build 都新建箭头函数会让所有已存在的组入参变化、
   * 整组重新 build，这里固化成实例字段，保证引用不变。
   */
  private handleAlbumClick = (album: AlbumViewModel): void => {
    this.onAlbumClick(album);
  };

  onAlbumClick(album: AlbumViewModel): void {
    // 进详情前记下当前绝对条索引；返回搜索历史里按当前每页条数反算 n/N
    let kw = this.keyword.trim();
    if (this.cache && kw.length > 0 && !/^\d+$/.test(kw) && this.currentPage > 0) {
      let flash = (this.currentPage - 1) * Math.max(1, this.displayPageSize);
      this.cache.saveSearchAnchor(kw, flash);
      this.historyAnchors = new Map<string, number>(this.historyAnchors.set(kw, flash));
    }
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  onBack(): void {
    if (this.hasSearched) {
      this.hasSearched = false;
      this.clearPages();
      this.resultLoaded = false;
      this.currentPage = 1;
      this.totalCount = 0;
      this.totalPages = 1;
      this.filterOrder = 'mr';
      this.filterTime = 'a';
      this.historyEditMode = false;
    } else {
      navPop();
    }
  }

  onBackPress(): boolean {
    if (this.hasSearched) {
      this.onBack();
      return true;
    }
    return false;
  }

  @Builder
  FilterSheetBuilder() {
    SearchFilterSheet({
      initialOrder: this.filterOrder,
      initialTime: this.filterTime,
      initialPageSize: this.displayPageSize,
      initialScrollMode: this.scrollMode,
      onConfirm: (order: string, time: string, pageSize: number, scrollMode: boolean) => {
        let oldSize = Math.max(1, this.displayPageSize);
        let sizeChanged = pageSize !== this.displayPageSize;
        // 当前浏览的绝对位置：改条数后按它反算新页，保证继承当前浏览
        let flash = (this.currentPage - 1) * oldSize;
        this.setPageSize(pageSize);
        this.scrollMode = scrollMode;
        if (this.cache) {
          this.cache.setSearchScrollMode(scrollMode);
        }
        if (order === this.filterOrder && time === this.filterTime) {
          if (sizeChanged) {
            // 条数变了：按绝对位置反算新页，重新铺屏
            let newPage = Math.floor(flash / Math.max(1, pageSize)) + 1;
            this.clearPages();
            this.shownSps.clear();
            this.loadPage(newPage);
          }
          // 只切模式不重载：当前页、滚动位置、列表内容都保留
        } else {
          this.applyFilter(order, time);
        }
        // 无论有没有改动都要关弹窗
        this.showFilterSheet = false;
      },
      onClose: () => {
        this.showFilterSheet = false;
      }
    })
  }

  build() {
    NavDestination() {
      Stack() {
        // ── 内容区域（延伸到搜索栏背后） ──
        Column() {
          if (this.isLoading && this.visibleCount() === 0) {
            Column() {
              LoadingProgress()
                .width(40)
                .height(40)
                .color($r('app.color.brand'))
              Text('搜索中...')
                .fontSize(14)
                .fontColor($r('app.color.text_tertiary'))
                .margin({ top: 12 })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.searchFailed && this.hasSearched && this.visibleCount() === 0) {
            Column() {
              Text('加载失败')
                .fontSize(16)
                .fontColor($r('app.color.text_tertiary'))
              Button('重新加载')
                .fontSize(14)
                .fontColor($r('app.color.text_on_accent'))
                .backgroundColor($r('app.color.brand'))
                .borderRadius(18)
                .padding({ left: 24, right: 24 })
                .height(36)
                .margin({ top: 16 })
                .onClick(() => {
                  this.repo.clearType('searchFeed');
                  this.shownSps.clear();
                  this.loadPage(this.currentPage);
                })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.hasSearched && this.resultLoaded && this.visibleCount() === 0) {
            Column() {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(48)
                .fontColor([$r('app.color.text_disabled')])
              Text('未找到相关漫画')
                .fontSize(16)
                .fontColor($r('app.color.text_tertiary'))
                .margin({ top: 12 })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (!this.hasSearched) {
            // ── 搜索前界面（对标 PixLume Search.ets） ──
            Scroll() {
              Column() {
                Row() {
                  Text('+标签 包含 · -标签 排除 · 纯数字直达 ID')
                    .fontSize(12)
                    .fontColor($r('app.color.text_tertiary'))
                    .layoutWeight(1)

                  Text('示例【+全彩 +人妻】')
                    .fontSize(12)
                    .fontColor($r('app.color.text_tertiary'))
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 10, bottom: 2 })

                if (this.searchHistory.length > 0) {
                  Column() {
                    Row({ space: 10 }) {
                      Text('搜索历史')
                        .fontSize(16)
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.text_primary'))
                      Blank()
                      if (this.historyEditMode) {
                        Text('取消')
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_secondary'))
                          .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                          .onClick(() => {
                            this.historyEditMode = false;
                          })
                        SymbolGlyph($r('sys.symbol.trash'))
                          .fontSize(20)
                          .fontColor([$r('app.color.text_tertiary')])
                          .padding(6)
                          .onClick(() => {
                            this.clearHistoryAnimated();
                          })
                      } else {
                        Text('清空')
                          .fontSize(13)
                          .fontColor($r('app.color.text_tertiary'))
                          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
                          .onClick(() => {
                            this.clearHistoryAnimated();
                          })
                      }
                    }
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 14, bottom: 6 })

                    Scroll() {
                      Flex({ alignItems: ItemAlign.Start, justifyContent: FlexAlign.Start, wrap: FlexWrap.Wrap }) {
                        ForEach(this.searchHistory, (item: string) => {
                          Stack({ alignContent: Alignment.TopEnd }) {
                            Row({ space: 6 }) {
                              Text(item)
                                .textOverflow({ overflow: TextOverflow.Ellipsis })
                                .fontColor($r('app.color.text_secondary'))
                                .fontSize(13)
                                .maxLines(1)
                                .constraintSize({ maxWidth: 140 })

                              // 上次阅读位置：n/N 按当前每页条数反算
                              if (this.historyPageText(item)) {
                                Text(this.historyPageText(item))
                                  .fontSize(9)
                                  .fontColor($r('app.color.brand'))
                                  .backgroundColor($r('app.color.brand_bg'))
                                  .borderRadius(8)
                                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                              }
                            }
                            .backgroundColor($r('app.color.bg_page'))
                            .padding({ top: 7, bottom: 7, left: 14, right: 14 })
                            .borderRadius(999)
                            .border({ width: 0.5, color: $r('sys.color.comp_divider') })
                            .margin(4)
                            .constraintSize({ minWidth: '15%', maxWidth: '50%' })

                            if (this.historyEditMode) {
                              SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                                .fontSize(14)
                                .fontColor([$r('app.color.text_tertiary')])
                            }
                          }
                          .gesture(
                            LongPressGesture()
                              .onAction(() => {
                                if (!this.historyEditMode) {
                                  this.historyEditMode = true;
                                }
                              })
                          )
                          .onClick(() => {
                            if (this.historyEditMode) {
                              if (this.cache) {
                                this.cache.removeSearchHistory(item);
                                this.searchHistory = this.cache.getSearchHistory();
                                if (this.searchHistory.length === 0) {
                                  this.historyEditMode = false;
                                }
                              }
                            } else {
                              this.keyword = item;
                              this.doSearch(true, 1);
                            }
                          })
                          // 出现不动画（避免编辑模式切换时芯片闪动）；删除时缩小淡出
                          .transition(TransitionEffect.asymmetric(
                            TransitionEffect.IDENTITY,
                            TransitionEffect.OPACITY
                              .animation({ duration: 180, curve: Curve.EaseOut })
                              .combine(TransitionEffect.scale({ x: 0.6, y: 0.6 }))
                          ))
                        }, (item: string) =>
                          `${item}|${this.historyEditMode ? 1 : 0}|${this.historyPageText(item)}`)
                      }
                      .padding({ left: 12, right: 12 })
                    }
                    .constraintSize({ maxHeight: 120 })
                    .scrollBar(BarState.Off)
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                  // 清空时整块淡出并轻微上移，避免瞬间消失
                  .transition(TransitionEffect.OPACITY
                    .animation({ duration: 220, curve: Curve.EaseOut })
                    .combine(TransitionEffect.translate({ y: -8 })))
                } else {
                  Column() {
                    SymbolGlyph($r('sys.symbol.magnifyingglass'))
                      .fontSize(48)
                      .fontColor([$r('app.color.text_disabled')])
                    Text('输入关键词搜索漫画')
                      .fontSize(15)
                      .fontColor($r('app.color.text_disabled'))
                      .margin({ top: 12 })
                  }
                  .width('100%')
                  .padding({ top: 80 })
                  .justifyContent(FlexAlign.Center)
                  // 历史块淡出后再淡入空态，衔接清空动画
                  .transition(TransitionEffect.OPACITY
                    .animation({ duration: 220, delay: 120, curve: Curve.EaseOut }))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: '100%' })
              .justifyContent(FlexAlign.Start)
              .padding({ top: this.topSafeHeight + 56, bottom: this.bottomSafeHeight + 16 })
            }
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Off)
          } else {
            // ── 搜索结果：翻页全部交给侧栏胶囊 ──
            // Refresh 从搜索栏下沿开始布局：下拉指示器才会露在顶栏下方，而不是藏在毛玻璃顶栏背后
            Column() {
              Refresh({ refreshing: $$this.isRefreshing }) {
                // 一页一组（ListItemGroup），组内按行 LazyForEach 懒加载，组头不渲染
                List({ scroller: this.resultScroller }) {
                  ForEach(this.visibleGroups(), (group: PageGroup) => {
                    AlbumGroupView({
                      page: group.page,
                      source: group.source,
                      cardWidth: this.cardWidth(),
                      onAlbumClick: this.handleAlbumClick
                    })
                  }, (group: PageGroup) =>
                    // key 带上首条 id：数据换了就重建，避免同页码复用旧组
                    `${group.page}_${group.albums.length > 0 ? group.albums[0].id : 0}`)
                }
                .width('100%')
                .height('100%')
                .scrollBar(BarState.Off)
                .cachedCount(3)
                // 底部预留手势条高度，内容可滚进底部导航条背后
                .contentEndOffset(this.bottomSafeHeight + 16)
                .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
                // ListItemGroup 整体占一个索引：start 为可见组，end 为最后可见组
                .onScrollIndex((start: number, end: number) => {
                  if (!this.scrollMode) {
                    return;
                  }
                  let groups = this.visibleGroups();
                  if (start >= 0 && start < groups.length) {
                    let page = groups[start].page;
                    if (page !== this.currentPage) {
                      this.currentPage = page;
                    }
                  }
                  // 提前预加载：正序只剩最后几组时补下一页；倒序列表顶端才是旧内容方向
                  if (this.sortDescending) {
                    if (start <= PRELOAD_GROUPS - 1) {
                      this.loadNextPage();
                    }
                  } else if (end >= groups.length - PRELOAD_GROUPS) {
                    this.loadNextPage();
                  }
                })
                .onReachStart(() => {
                  if (!this.scrollMode) {
                    return;
                  }
                  if (this.sortDescending) {
                    // 倒序：触顶是更旧方向，补页号更大的一页
                    this.loadNextPage();
                    return;
                  }
                  // 触顶加载列表最前页的上一页
                  let prev = this.loadedMinPage - 1;
                  if (!this.isLoadingEdge && !this.isSearching && prev >= 1) {
                    this.isLoadingEdge = true;
                    this.loadPage(prev, false)
                      .finally(() => {
                        this.isLoadingEdge = false;
                      });
                  }
                })
                .onReachEnd(() => {
                  if (!this.scrollMode) {
                    return;
                  }
                  if (this.sortDescending) {
                    // 倒序：触底是更新方向，补页号更小的一页
                    let newer = this.loadedMinPage - 1;
                    if (!this.isLoadingEdge && !this.isSearching && newer >= 1) {
                      this.isLoadingEdge = true;
                      this.loadPage(newer, false)
                        .finally(() => {
                          this.isLoadingEdge = false;
                        });
                    }
                    return;
                  }
                  // 兜底：预加载没跟上时仍能在真正触底后补一页
                  this.loadNextPage();
                })
              }
              .onRefreshing(() => {
                // 滑动模式用触顶/触底加载相邻页；下拉刷新会替换列表，与连续列表冲突
                if (this.scrollMode) {
                  this.isRefreshing = false;
                  return;
                }
                this.pullRefresh();
              })
              .width('100%')
              .height('100%')
            }
            .width('100%')
            .height('100%')
            .padding({ top: this.topSafeHeight + 56 })
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.bg_card'))

        // ── 搜索栏（浮层 + 毛玻璃，对标 PixLume 顶栏布局） ──
        Row() {
          Stack() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(24)
              .fontColor([$r('app.color.text_primary')])
          }
          .width(40)
          .height(40)
          .borderRadius(20)
          .backgroundColor($r('app.color.overlay_bg'))
          .border(HAIRLINE_BORDER)
          .onClick(() => this.onBack())

          Search({ value: this.keyword, placeholder: '输入关键词搜索...' })
            .height(40)
            .textFont({ size: 15 })
            .layoutWeight(1)
            .backgroundColor($r('app.color.bg_page'))
            .borderRadius(20)
            .border(HAIRLINE_BORDER)
            .placeholderColor($r('app.color.text_tertiary'))
            .fontColor($r('app.color.text_primary'))
            .onChange((value: string) => {
              this.keyword = value;
            })
            .onSubmit(() => {
              this.doSearch(true, 1);
            })
            .margin({ left: 12, right: 12 })

          if (this.hasSearched) {
            Row({ space: 8 }) {
              this.SortOrderButton()

              if (this.isFilterActive()) {
                Badge({
                  value: '',
                  position: BadgePosition.RightTop,
                  style: { badgeSize: 8, badgeColor: $r('app.color.brand') }
                }) {
                  this.FilterIconButton()
                }
              } else {
                this.FilterIconButton()
              }
            }
          } else {
            Stack() {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(20)
                .fontColor([$r('app.color.text_on_accent')])
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor($r('app.color.brand'))
            .onClick(() => this.doSearch(true, 1))
          }
        }
        .position({ x: 0, y: 0 })
        .width('100%')
        .padding({ left: 12, right: 16, top: this.topSafeHeight + 4, bottom: 4 })
        .backgroundColor($r('app.color.header_bg_thin'))
        .backdropBlur(20)
        .zIndex(10)

        // 搜索态常驻侧栏：上一页 / 排序 / 页码 / 下一页，方向跟随智感握姿
        if (this.hasSearched && this.keyword.trim().length > 0
          && !/^\d+$/.test(this.keyword.trim())) {
          SmartSideBar({
            items: [
              // 滚动模式不需要翻页按钮，触顶/触底自动加载
              ...(!this.scrollMode
                ? [{ label: '上一页', enabled: this.currentPage > 1 } as SideBarItemData] : []),
              {
                label: ORDER_NAME_MAP[this.filterOrder] ?? '最新',
                // 未拿到总数时不显示副标题，避免闪一下"共 0 部"
                subLabel: this.totalCount > 0 ? `共 ${this.totalCount} 部` : ''
              } as SideBarItemData,
              {
                label: `${this.currentPage}/${this.totalPages} 页`
              } as SideBarItemData,
              ...(!this.scrollMode
                ? [{ label: '下一页', enabled: this.currentPage < this.totalPages } as SideBarItemData] : [])
            ],
            onItemClick: (index: number) => {
              // 翻页模式 index 0=上一页、1=排序（纯展示）、2=页码、3=下一页；
              // 滚动模式 index 0=排序（纯展示）、1=页码
              if (this.scrollMode) {
                if (index === 1) {
                  this.openPageJumpDialog();
                }
                return;
              }
              if (index === 0) {
                this.goToPage(this.currentPage - 1);
              } else if (index === 2) {
                this.openPageJumpDialog();
              } else if (index === 3) {
                this.goToPage(this.currentPage + 1);
              }
              // index 1 = 排序，纯展示，不响应点击
            },
            defaultDock: 1,
            capsuleColor: $r('app.color.overlay_bg_thin'),
            storageKey: 'searchSideBar'
          })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_card'))
      .bindSheet(this.showFilterSheet!!, this.FilterSheetBuilder(), {
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: false,
        preferType: SheetType.BOTTOM
      })
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
    .onShown(() => {
      this.onPageShown();
    })
    .onBackPressed(() => this.onBackPress())
  }

  @Builder
  FilterIconButton() {
    Stack() {
      SymbolGlyph($r('sys.symbol.gearshape'))
        .fontSize(20)
        .fontColor([$r('app.color.text_primary')])
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor($r('app.color.overlay_bg'))
    .border(HAIRLINE_BORDER)
    .onClick(() => {
      this.showFilterSheet = true;
    })
  }

  /** 正序/倒序切换钮：单个箭头图标沿水平轴翻转（正/倒序图标互为镜像，翻转后像素级吻合） */
  @Builder
  SortOrderButton() {
    Stack() {
      Image($r('app.media.ic_sort_ascending'))
        .width(20)
        .height(20)
        .fillColor($r('app.color.text_primary'))
        .scale({ y: this.sortDescending ? -1 : 1 })
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor($r('app.color.overlay_bg'))
    .border(HAIRLINE_BORDER)
    .onClick(() => this.toggleSortOrder())
  }

}

/**
 * 搜索筛选半模态面板（独立组件自持草稿态，规避 bindSheet 一次性快照不刷新坑）
 */
@Component
struct SearchFilterSheet {
  initialOrder: string = 'mr';
  initialTime: string = 'a';
  initialPageSize: number = 80;
  initialScrollMode: boolean = false;
  onConfirm: (order: string, time: string, pageSize: number, scrollMode: boolean) => void = () => {
  };
  onClose: () => void = () => {
  };

  @State draftOrder: string = 'mr';
  @State draftTime: string = 'a';
  @State draftPageSize: number = 80;
  /** false = 翻页模式，true = 滑动模式 */
  @State draftScrollMode: boolean = false;

  aboutToAppear(): void {
    this.draftOrder = this.initialOrder || 'mr';
    this.draftTime = this.initialTime || 'a';
    this.draftPageSize = this.initialPageSize;
    this.draftScrollMode = this.initialScrollMode;
  }

  private isFixedRank(): boolean {
    return this.draftOrder === 'mv_t' || this.draftOrder === 'mv_w' || this.draftOrder === 'mv_m';
  }

  /** 翻页/滑动分段切换：滑块 + 文字颜色弹性过渡 */
  private selectScrollMode(scrollMode: boolean): void {
    if (this.draftScrollMode === scrollMode) {
      return;
    }
    this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
      this.draftScrollMode = scrollMode;
    });
  }

  build() {
    Column() {
      Row() {
        Blank()

        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(18)
            .fontColor([$r('app.color.text_secondary')])
        }
        .width(32)
        .height(32)
        .borderRadius(16)
        .onClick(() => this.onClose())
      }
      .width('100%')
      .margin({ top: 4, bottom: 8 })

      Column({ space: 14 }) {
        // 分类一：搜索筛选
        Column({ space: 14 }) {
          Text('搜索筛选')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          Column() {
            Text('排序方式')
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
              .margin({ bottom: 8 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(SEARCH_ORDER_OPTIONS, (v: string) => {
                SearchFilterChip({
                  label: ORDER_NAME_MAP[v] ?? v,
                  selected: this.draftOrder === v,
                  onTap: () => {
                    this.draftOrder = v;
                    if (this.isFixedRank()) {
                      this.draftTime = 'a';
                    }
                  }
                })
              }, (v: string) => v)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column() {
            Row({ space: 8 }) {
              Text('时间范围')
                .fontSize(14)
                .fontColor($r('app.color.text_secondary'))
              if (this.isFixedRank()) {
                Text('日/周/月排行已固定时间范围')
                  .fontSize(11)
                  .fontColor($r('app.color.text_tertiary'))
              }
            }
            .margin({ bottom: 8 })

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(SEARCH_TIME_OPTIONS, (v: string) => {
                SearchFilterChip({
                  label: TIME_NAME_MAP[v] ?? v,
                  selected: this.draftTime === v,
                  disabled: this.isFixedRank(),
                  onTap: () => {
                    if (!this.isFixedRank()) {
                      this.draftTime = v;
                    }
                  }
                })
              }, (v: string) => v)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // 分类二：页面设置
        Column({ space: 14 }) {
          Text('页面设置')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          Row() {
            Text('翻页模式')
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
            Blank()
            Stack({ alignContent: Alignment.Start }) {
              // 滑动指示器（品牌色胶囊，随选中段弹性滑动）
              Row()
                .width(48)
                .height(28)
                .borderRadius(12)
                .backgroundColor($r('app.color.brand'))
                .translate({ x: this.draftScrollMode ? 48 : 0 })

              Row() {
                Text('翻页')
                  .width(48)
                  .height(28)
                  .fontSize(12)
                  .textAlign(TextAlign.Center)
                  .fontColor(!this.draftScrollMode
                    ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
                  .onClick(() => {
                    this.selectScrollMode(false);
                  })

                Text('滑动')
                  .width(48)
                  .height(28)
                  .fontSize(12)
                  .textAlign(TextAlign.Center)
                  .fontColor(this.draftScrollMode
                    ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
                  .onClick(() => {
                    this.selectScrollMode(true);
                  })
              }
            }
            .padding(2)
            .borderRadius(14)
            .backgroundColor($r('app.color.bg_secondary'))
          }
          .width('100%')

          // 每页条数对翻页 / 滑动两种模式都生效
          Column() {
            Text('每页条数')
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
              .margin({ bottom: 8 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(SEARCH_PAGE_SIZE_OPTIONS, (v: number) => {
                SearchFilterChip({
                  label: `${v} 部`,
                  selected: this.draftPageSize === v,
                  onTap: () => {
                    this.draftPageSize = v;
                  }
                })
              }, (v: number) => `${v}`)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 12 }) {
        Button('重置')
          .layoutWeight(1)
          .height(42)
          .fontSize(15)
          .backgroundColor($r('app.color.bg_secondary'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
              this.draftOrder = 'mr';
              this.draftTime = 'a';
              this.draftPageSize = this.initialPageSize;
              this.draftScrollMode = this.initialScrollMode;
            });
          })

        Button('确认')
          .layoutWeight(1)
          .height(42)
          .fontSize(15)
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_accent'))
          .onClick(() => this.onConfirm(this.draftOrder, this.draftTime, this.draftPageSize,
            this.draftScrollMode))
      }
      .width('100%')
      .margin({ top: 18, bottom: 8 })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: 16 })
    .alignItems(HorizontalAlign.Start)
  }
}

/**
 * 筛选 Chip（复刻 PixLume FilterChip 视觉）
 */
@Component
struct SearchFilterChip {
  label: string = '';
  @Prop selected: boolean = false;
  @Prop disabled: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Text(this.label)
      .fontSize(13)
      .fontColor(this.selected ? $r('app.color.brand') : $r('app.color.text_primary'))
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(12)
      .backgroundColor(this.selected ? $r('app.color.brand_bg') : $r('app.color.bg_secondary'))
      .border({
        width: this.selected ? 1 : 0.5,
        color: this.selected ? $r('app.color.brand') : $r('sys.color.comp_divider')
      })
      .opacity(this.disabled ? 0.45 : 1)
      .margin({ right: 8, bottom: 8 })
      .onClick(() => {
        if (!this.disabled) {
          this.onTap();
        }
      })
  }
}

/**
 * 页码跳转弹窗（居中留白卡片，支持快捷页码芯片 + 数字输入直达）
 */
@CustomDialog
struct PageJumpDialog {
  controller?: CustomDialogController;
  currentPage: number = 1;
  totalPages: number = 1;
  onJump: (page: number) => void = () => {
  };

  @State input: string = '';
  private quickPages: number[] = [];

  aboutToAppear(): void {
    this.input = '';
    let candidates: number[] = [
      1,
      this.currentPage - 2,
      this.currentPage - 1,
      this.currentPage,
      this.currentPage + 1,
      this.currentPage + 2,
      this.totalPages
    ];
    let set = new Set<number>();
    for (let p of candidates) {
      if (p >= 1 && p <= this.totalPages) {
        set.add(p);
      }
    }
    this.quickPages = Array.from(set).sort((a: number, b: number) => a - b);
  }

  private confirm(): void {
    let page = parseInt(this.input);
    if (Number.isNaN(page) || page < 1 || page > this.totalPages) {
      this.getUIContext().getPromptAction().showToast({
        message: `请输入 1–${this.totalPages} 之间的页码`,
        duration: 2000
      });
      return;
    }
    this.controller?.close();
    this.onJump(page);
  }

  build() {
    Column() {
      Text('跳转页码')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .width('100%')

      Text(`共 ${this.totalPages} 页，点击快捷页码或输入页码直达`)
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .margin({ top: 6 })

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.quickPages, (p: number) => {
          Text(`${p}`)
            .fontSize(13)
            .fontColor(p === this.currentPage ? $r('app.color.text_on_accent') : $r('app.color.text_primary'))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(12)
            .backgroundColor(p === this.currentPage ? $r('app.color.brand') : $r('app.color.bg_secondary'))
            .margin({ right: 8, top: 8 })
            .onClick(() => {
              this.controller?.close();
              this.onJump(p);
            })
        }, (p: number) => `qp_${p}`)
      }
      .width('100%')
      .margin({ top: 6 })

      TextInput({ text: this.input, placeholder: `当前第 ${this.currentPage} 页，输入 1–${this.totalPages}` })
        .type(InputType.Number)
        .fontSize(15)
        .height(42)
        .backgroundColor($r('app.color.bg_secondary'))
        .borderRadius(10)
        .margin({ top: 14 })
        .onChange((v: string) => {
          this.input = v;
        })
        .onSubmit(() => {
          this.confirm();
        })

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .fontSize(15)
          .fontColor($r('app.color.text_secondary'))
          .backgroundColor($r('app.color.bg_secondary'))
          .onClick(() => this.controller?.close())

        Button('跳转')
          .layoutWeight(1)
          .height(40)
          .fontSize(15)
          .fontColor($r('app.color.text_on_accent'))
          .backgroundColor($r('app.color.brand'))
          .onClick(() => this.confirm())
      }
      .width('100%')
      .margin({ top: 16 })
    }
    .width('84%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(20)
    .border(HAIRLINE_BORDER)
    .alignItems(HorizontalAlign.Start)
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function SearchPageBuilder() {
  SearchPage();
}
