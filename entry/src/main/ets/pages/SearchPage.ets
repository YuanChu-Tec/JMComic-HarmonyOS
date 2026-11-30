import { display } from '@kit.ArkUI';
import { ApiService } from '../network/ApiService';
import { AlbumViewModel } from '../models/Album';
import { AlbumDao } from '../storage/AlbumDao';
import { CacheManager } from '../common/CacheManager';
import { ORDER_NAME_MAP, TIME_NAME_MAP, PAGE_SIZE_SEARCH } from '../common/Constants';
import { navPush, navPop } from '../common/NavHelper';
import { AlbumDetailParams } from '../common/RouteParams';
import { HAIRLINE_BORDER } from '../common/UiEffects';

const SEARCH_ORDER_OPTIONS: string[] = ['mr', 'mv', 'tf', 'mp', 'mv_t', 'mv_w', 'mv_m'];
const SEARCH_TIME_OPTIONS: string[] = ['a', 't', 'w', 'm'];

interface ServerPageResult {
  albums: AlbumViewModel[];
  total: number;
  rawCount: number;
}

@Component
struct SearchPage {
  @State keyword: string = '';
  @State albums: AlbumViewModel[] = [];
  @State isLoading: boolean = false;
  @State hasSearched: boolean = false;
  @State currentPage: number = 1;
  @State totalCount: number = 0;
  @State totalPages: number = 1;
  @State searchHistory: string[] = [];
  @State historyEditMode: boolean = false;
  @State searchFailed: boolean = false;
  @State filterOrder: string = 'mr';
  @State filterTime: string = 'a';
  @State showFilterSheet: boolean = false;
  /** 下拉刷新指示器：只有搜索态下才会亮起 */
  @State isRefreshing: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;

  private apiService: ApiService = ApiService.getInstance();
  private cache: CacheManager | null = null;
  private isPulling: boolean = false;
  private isSearching: boolean = false;
  private displayPageSize: number = CacheManager.DEFAULT_SEARCH_PAGE_SIZE;
  private serverPageSize: number = PAGE_SIZE_SEARCH;
  private searchRequestSeq: number = 0;
  private resultScroller: Scroller = new Scroller();
  private pageJumpDialog: CustomDialogController | null = null;
  private isTablet: boolean = (display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels) >= 600;

  // NavDestination 标准入口：参数与数据加载移入 onReady
  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    this.cache = await CacheManager.getInstance();
    this.searchHistory = this.cache.getSearchHistory();
    this.displayPageSize = this.cache.getSearchPageSize();
    let params = ctx.pathInfo.param as Record<string, string> | null;
    if (params && params.keyword) {
      this.keyword = params.keyword;
      this.doSearch(true, 1);
    }
  }

  private async onPageShown(): Promise<void> {
    if (!this.cache) {
      this.cache = await CacheManager.getInstance();
    }
    let nextSize = this.cache.getSearchPageSize();
    if (nextSize !== this.displayPageSize) {
      this.displayPageSize = nextSize;
      if (this.hasSearched && this.keyword.trim().length > 0 && !/^\d+$/.test(this.keyword.trim())) {
        this.loadSearchPage(1, false);
      }
    }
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

  private async fetchServerPage(
    kw: string,
    serverPage: number,
    forceNetwork: boolean,
    seq: number
  ): Promise<ServerPageResult | null> {
    let feedKey = this.searchServerKey(kw, serverPage);
    if (!forceNetwork) {
      let cached = await AlbumDao.loadFeed(feedKey);
      if (seq !== this.searchRequestSeq) return null;
      if (cached.sections.length > 0 && cached.sections[0].albums.length > 0) {
        let cachedList: AlbumViewModel[] = [];
        for (let album of cached.sections[0].albums) {
          cachedList.push(AlbumViewModel.fromAlbum(album,
            this.apiService.coverSource(album.id, '_3x4', album.imageName)));
        }
        if (serverPage === 1 && cachedList.length > 0 && cached.total > cachedList.length) {
          this.serverPageSize = cachedList.length;
        }
        if (Date.now() - cached.updatedAt <= CacheManager.feedTtlMs()) {
          return {
            albums: cachedList,
            total: cached.total,
            rawCount: cachedList.length
          } as ServerPageResult;
        }
      }
    }

    let resp = await this.apiService.search(kw, serverPage, this.filterOrder, this.filterTime);
    if (seq !== this.searchRequestSeq) return null;
    if (resp.code === 200 && resp.data) {
      let total = parseInt(String(resp.data.total ?? '').replace(/,/g, ''), 10) || 0;
      let rawCount = resp.data.content.length;
      if (serverPage === 1 && rawCount > 0 && total > rawCount) {
        this.serverPageSize = rawCount;
      }
      await AlbumDao.saveFeed(feedKey, resp.data.content, total);
      if (seq !== this.searchRequestSeq) return null;

      let stored = await AlbumDao.loadFeed(feedKey);
      if (seq !== this.searchRequestSeq) return null;

      let nextAlbums: AlbumViewModel[] = [];
      if (stored.sections.length > 0) {
        for (let album of stored.sections[0].albums) {
          nextAlbums.push(AlbumViewModel.fromAlbum(album,
            this.apiService.coverSource(album.id, '_3x4', album.imageName)));
        }
      }
      return {
        albums: nextAlbums,
        total: total,
        rawCount: rawCount
      } as ServerPageResult;
    }
    return null;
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
      if (this.cache) {
        this.cache.addSearchHistory(kw);
        this.searchHistory = this.cache.getSearchHistory();
      }
    }

    await this.loadSearchPage(targetPage, false);
  }

  private async loadSearchPage(uiPage: number, forceNetwork: boolean): Promise<void> {
    let kw = this.keyword.trim();
    if (kw.length === 0) return;

    let seq = ++this.searchRequestSeq;
    this.currentPage = uiPage;
    this.isSearching = true;
    this.isLoading = true;
    this.searchFailed = false;

    let startIdx = (uiPage - 1) * this.displayPageSize;
    let endIdx = uiPage * this.displayPageSize;

    try {
      let firstSp = Math.floor(startIdx / Math.max(this.serverPageSize, 1)) + 1;
      let firstRes = await this.fetchServerPage(kw, firstSp, forceNetwork, seq);
      if (seq !== this.searchRequestSeq || firstRes === null) return;

      let latestTotal = firstRes.total;
      let sliced: AlbumViewModel[] = [];
      let reachedEnd = firstRes.rawCount < this.serverPageSize;

      let firstOffset = (firstSp - 1) * this.serverPageSize;
      let firstLocalStart = Math.max(0, startIdx - firstOffset);
      let firstLocalEnd = Math.min(firstRes.albums.length, endIdx - firstOffset);
      for (let i = firstLocalStart; i < firstLocalEnd; i++) {
        sliced.push(firstRes.albums[i]);
      }

      let lastSp = Math.floor((endIdx - 1) / Math.max(this.serverPageSize, 1)) + 1;
      for (let sp = firstSp + 1; sp <= lastSp && !reachedEnd; sp++) {
        let spRes = await this.fetchServerPage(kw, sp, forceNetwork, seq);
        if (seq !== this.searchRequestSeq || spRes === null) return;
        if (spRes.total > 0) {
          latestTotal = spRes.total;
        }
        if (spRes.rawCount < this.serverPageSize) {
          reachedEnd = true;
        }
        let spOffset = (sp - 1) * this.serverPageSize;
        let localStart = Math.max(0, startIdx - spOffset);
        let localEnd = Math.min(spRes.albums.length, endIdx - spOffset);
        for (let i = localStart; i < localEnd; i++) {
          sliced.push(spRes.albums[i]);
        }
      }

      this.albums = sliced;
      this.totalCount = latestTotal > 0 ? latestTotal : Math.max(this.totalCount, startIdx + sliced.length);
      if (latestTotal > 0) {
        this.totalPages = Math.max(uiPage, Math.ceil(latestTotal / this.displayPageSize));
      } else {
        this.totalPages = reachedEnd ? Math.max(uiPage, 1) : uiPage + 1;
      }
      this.resultScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    } catch (err) {
      if (seq !== this.searchRequestSeq) return;
      console.error('search error:', JSON.stringify(err));
      this.searchFailed = true;
    } finally {
      if (seq === this.searchRequestSeq) {
        this.isSearching = false;
        this.isLoading = false;
      }
    }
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
      await this.loadSearchPage(this.currentPage, true);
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
    this.loadSearchPage(target, false);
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

  private applyFilter(order: string, time: string): void {
    this.showFilterSheet = false;
    let nextTime = this.isFixedRankOrder(order) ? 'a' : time;
    if (this.filterOrder === order && this.filterTime === nextTime) {
      return;
    }
    this.filterOrder = order;
    this.filterTime = nextTime;
    this.serverPageSize = PAGE_SIZE_SEARCH;
    this.loadSearchPage(1, false);
  }

  private showToast(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message, duration: 2000 });
  }

  onAlbumClick(album: AlbumViewModel): void {
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  onBack(): void {
    if (this.hasSearched) {
      this.hasSearched = false;
      this.albums = [];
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
      onConfirm: (order: string, time: string) => {
        this.applyFilter(order, time);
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
          if (this.isLoading && this.albums.length === 0) {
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
          } else if (this.searchFailed && this.hasSearched && this.albums.length === 0) {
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
                .onClick(() => this.loadSearchPage(this.currentPage, true))
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.hasSearched && this.albums.length === 0) {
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
                            if (this.cache) {
                              this.cache.clearSearchHistory();
                              this.searchHistory = [];
                              this.historyEditMode = false;
                            }
                          })
                      } else {
                        Text('清空')
                          .fontSize(13)
                          .fontColor($r('app.color.text_tertiary'))
                          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
                          .onClick(() => {
                            if (this.cache) {
                              this.cache.clearSearchHistory();
                              this.searchHistory = [];
                            }
                          })
                      }
                    }
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 14, bottom: 6 })

                    Scroll() {
                      Flex({ alignItems: ItemAlign.Start, justifyContent: FlexAlign.Start, wrap: FlexWrap.Wrap }) {
                        ForEach(this.searchHistory, (item: string) => {
                          Stack({ alignContent: Alignment.TopEnd }) {
                            Text(item)
                              .backgroundColor($r('app.color.bg_page'))
                              .padding({ top: 7, bottom: 7, left: 14, right: 14 })
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .textAlign(TextAlign.Center)
                              .borderRadius(999)
                              .border({ width: 0.5, color: $r('sys.color.comp_divider') })
                              .fontColor($r('app.color.text_secondary'))
                              .fontSize(13)
                              .maxLines(1)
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
                        }, (item: string) => `${item}|${this.historyEditMode ? 1 : 0}`)
                      }
                      .padding({ left: 12, right: 12 })
                    }
                    .constraintSize({ maxHeight: 120 })
                    .scrollBar(BarState.Off)
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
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
            // ── 搜索结果界面（单页分页 + 摘要页码栏 + 底部三段式分页栏） ──
            Refresh({ refreshing: $$this.isRefreshing }) {
              Scroll(this.resultScroller) {
                Column() {
                  // 紧凑结果摘要与页码标签栏
                  Row({ space: 8 }) {
                    Row({ space: 4 }) {
                      Text(this.filterSummaryText())
                        .fontSize(12)
                        .fontColor($r('app.color.text_secondary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .layoutWeight(1)
                    .onClick(() => {
                      this.showFilterSheet = true;
                    })

                    Row({ space: 4 }) {
                      Text(`第 ${this.currentPage} / ${this.totalPages} 页`)
                        .fontSize(12)
                        .fontColor($r('app.color.text_primary'))
                      SymbolGlyph($r('sys.symbol.chevron_down'))
                        .fontSize(12)
                        .fontColor([$r('app.color.text_tertiary')])
                    }
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .backgroundColor($r('app.color.bg_page'))
                    .borderRadius(12)
                    .border(HAIRLINE_BORDER)
                    .onClick(() => this.openPageJumpDialog())
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 8, bottom: 4 })

                  Grid() {
                    ForEach(this.albums, (album: AlbumViewModel) => {
                      GridItem() {
                        this.AlbumCard(album)
                      }
                      .onClick(() => this.onAlbumClick(album))
                    }, (album: AlbumViewModel) => `${this.currentPage}_${album.id}`)
                  }
                  .columnsTemplate(this.isTablet ? '1fr 1fr 1fr 1fr' : '1fr 1fr')
                  .columnsGap(10)
                  .rowsGap(10)
                  .padding({ left: 12, right: 12, top: 6, bottom: 10 })

                  // 底部三段式原生分页栏
                  if (this.albums.length > 0) {
                    Row({ space: 10 }) {
                      Button('上一页')
                        .height(36)
                        .fontSize(13)
                        .fontColor(this.currentPage > 1 ? $r('app.color.text_primary') : $r('app.color.text_disabled'))
                        .backgroundColor($r('app.color.bg_page'))
                        .borderRadius(18)
                        .enabled(this.currentPage > 1 && !this.isLoading)
                        .onClick(() => this.goToPage(this.currentPage - 1))

                      Row({ space: 4 }) {
                        Text(`第 ${this.currentPage} / ${this.totalPages} 页`)
                          .fontSize(13)
                          .fontColor($r('app.color.text_primary'))
                        SymbolGlyph($r('sys.symbol.chevron_down'))
                          .fontSize(12)
                          .fontColor([$r('app.color.text_tertiary')])
                      }
                      .height(36)
                      .padding({ left: 14, right: 14 })
                      .backgroundColor($r('app.color.bg_page'))
                      .borderRadius(18)
                      .border(HAIRLINE_BORDER)
                      .onClick(() => this.openPageJumpDialog())

                      Button('下一页')
                        .height(36)
                        .fontSize(13)
                        .fontColor(this.currentPage < this.totalPages ? $r('app.color.text_on_accent') : $r('app.color.text_disabled'))
                        .backgroundColor(this.currentPage < this.totalPages ? $r('app.color.brand') : $r('app.color.bg_page'))
                        .borderRadius(18)
                        .enabled(this.currentPage < this.totalPages && !this.isLoading)
                        .onClick(() => this.goToPage(this.currentPage + 1))
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.Center)
                    .padding({ left: 16, right: 16, top: 12, bottom: 18 })
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: '100%' })
                .justifyContent(FlexAlign.Start)
              }
              .width('100%')
              .height('100%')
              .scrollBar(BarState.Off)
              .padding({ top: this.topSafeHeight + 56, bottom: this.bottomSafeHeight + 16 })
            }
            .onRefreshing(() => {
              this.pullRefresh();
            })
            .width('100%')
            .height('100%')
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
        .backgroundColor($r('app.color.header_bg'))
        .backdropBlur(20)
        .zIndex(10)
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

  @Builder
  AlbumCard(album: AlbumViewModel) {
    Column() {
      Image(album.coverUrl)
        .width('100%')
        .aspectRatio(0.72)
        .objectFit(ImageFit.Cover)
        .borderRadius({ topLeft: 8, topRight: 8 })
        .backgroundColor($r('app.color.bg_secondary'))

      Column() {
        Text(album.name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .lineHeight(18)
          .constraintSize({ minHeight: 36 })
          .align(Alignment.Top)

        Row() {
          Text(album.author)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (album.totalViews && album.totalViews !== '0') {
            Text(`${album.totalViews} 次`)
              .fontSize(10)
              .fontColor($r('app.color.text_disabled'))
          }
        }
        .width('100%')
        .margin({ top: 4 })
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 6, bottom: 8 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(8)
    .shadow({
      radius: 4,
      color: $r('app.color.scrim'),
      offsetX: 0,
      offsetY: 2
    })
  }
}

/**
 * 搜索筛选半模态面板（独立组件自持草稿态，规避 bindSheet 一次性快照不刷新坑）
 */
@Component
struct SearchFilterSheet {
  initialOrder: string = 'mr';
  initialTime: string = 'a';
  onConfirm: (order: string, time: string) => void = () => {
  };
  onClose: () => void = () => {
  };

  @State draftOrder: string = 'mr';
  @State draftTime: string = 'a';

  aboutToAppear(): void {
    this.draftOrder = this.initialOrder || 'mr';
    this.draftTime = this.initialTime || 'a';
  }

  private isFixedRank(): boolean {
    return this.draftOrder === 'mv_t' || this.draftOrder === 'mv_w' || this.draftOrder === 'mv_m';
  }

  build() {
    Column() {
      Row() {
        Text('搜索筛选')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)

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
      .margin({ top: 4, bottom: 12 })

      Column({ space: 14 }) {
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

      Row({ space: 12 }) {
        Button('重置')
          .layoutWeight(1)
          .height(42)
          .fontSize(15)
          .backgroundColor($r('app.color.bg_secondary'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.draftOrder = 'mr';
            this.draftTime = 'a';
          })

        Button('确认')
          .layoutWeight(1)
          .height(42)
          .fontSize(15)
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_accent'))
          .onClick(() => this.onConfirm(this.draftOrder, this.draftTime))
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
