import { display } from '@kit.ArkUI';
import { ApiService } from '../network/ApiService';
import { AlbumViewModel } from '../models/Album';
import { AlbumDao } from '../storage/AlbumDao';
import { CacheManager } from '../services/CacheManager';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { MoreFeedSnapshot } from '../repository/FeedUtil';
import { PagedFeedKey } from '../repository/PagedFeedProvider';
import { ORDER_NAME_MAP } from '../common/Constants';
import { navPop, navPush } from '../common/NavHelper';
import { AlbumDetailParams } from '../common/RouteParams';
import { HAIRLINE_BORDER } from '../utils/UiEffects';
import { SideBarItemData, SmartSideBar } from '../components/SmartSideBar';
import { PagedGridList } from '../components/PagedGridList';
import { CoverContentCardView } from '../components/CoverContentCardView';
import { ErrorCenter } from '../common/ErrorCenter';

const SEARCH_ORDER_OPTIONS: string[] = ['mr', 'mv', 'tf', 'mp', 'mv_t', 'mv_w', 'mv_m'];



@Component
struct SearchPage {
  @State keyword: string = '';
  /** 当前渲染的连续卡片数组：翻页为当前页，滑动为所有已加载页 */
  @State albums: AlbumViewModel[] = [];
  /** 内容版本：页码不变但数据替换时通知 PagedGridList 增量刷新 */
  @State dataVersion: number = 0;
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
  @State historyPageCounts: Map<string, number> = new Map<string, number>();
  @State historyAreaWidth: number = 0;
  @State historyEditMode: boolean = false;
  @State searchFailed: boolean = false;
  /** 本页是否已经拉过结果：避免加载中误判为"未找到" */
  @State resultLoaded: boolean = false;
  @State filterOrder: string = 'mr';
  @State showFilterSheet: boolean = false;
  /** 下拉刷新指示器：只有搜索态下才会亮起 */
  @State isRefreshing: boolean = false;
  /** 翻页模式 false / 滑动模式 true；设置由 CacheManager 统一落库并镜像 */
  @StorageProp('pref_list_scroll_mode') @Watch('onScrollModeChanged') scrollMode: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;

  private apiService: ApiService = ApiService.getInstance();
  private cache: CacheManager | null = null;
  private repo: DataRepository = DataRepository.getInstance();
  private isPulling: boolean = false;
  /** 正在加载 pageN */
  @State isSearching: boolean = false;
  /** 向前补页时旧槽位会整体后移，需要重新绑定 */
  @State shiftOnCountChange: boolean = false;
  /** 触底加载交给 PagedGridList 防抖，这里只提供触发与加载状态 */
  @State loadMoreTrigger: number = 0;
  @State loadMoreLocked: boolean = false;
  /** 滑动模式列表里已加载的最小/最大页码；触顶触底按它们加载 */
  private loadedMinPage: number = 0;
  private loadedMaxPage: number = 0;
  /** 滑动模式触顶/触底加载锁 */
  private isLoadingEdge: boolean = false;
  @State scrollAtEnd: boolean = false;
  /** 服务端一页实际返回的条数，仅用于估算总页数，不是用户设置 */
  private actualPageSize: number = 0;
  /** pageN → 该页卡片；父组件持有，组件实例不持有列表状态 */
  private pageAlbums: Map<number, AlbumViewModel[]> = new Map<number, AlbumViewModel[]>();
  /** 已展示过的 pageN，用于区分首次加载与普通读缓存 */
  private shownPages: Set<number> = new Set<number>();
  /** 已订阅刷新回调的 feedKey，避免重复订阅 */
  private subscribedKeys: Set<string> = new Set<string>();

  private resultScroller: Scroller = new Scroller();
  private pageJumpDialog: CustomDialogController | null = null;
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  private isTablet: boolean = this.screenWidth >= 600;

  async doSearch(isNewSearch: boolean = true, targetPage: number = 1): Promise<void> {
    let kw = this.keyword.trim();
    if (kw.length === 0) return;

    // 纯数字视为 Album ID，直接跳转详情页
    if (/^\d+$/.test(kw)) {
      this.isLoading = true;
      try {
        let resp = await this.apiService.detail(parseInt(kw));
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
        this.searchFailed = true;
        ErrorCenter.reportSilent(err, '网络异常，请重试');
      } finally {
        this.isLoading = false;
      }
      return;
    }

    if (isNewSearch) {
      this.historyEditMode = false;
      this.hasSearched = true;
      this.actualPageSize = 0;
      // 新搜索：清掉仓库缓存与已有页组，进入第一页时必下载
      this.repo.clearPrefix('pagedFeed', this.searchPrefix());
      this.shownPages.clear();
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

  onAlbumClick(album: AlbumViewModel): void {
    // 进详情前记下当前 pageN，历史项直接显示页号
    let kw = this.keyword.trim();
    if (this.cache && kw.length > 0 && !/^\d+$/.test(kw) && this.currentPage > 0) {
      this.cache.saveSearchAnchor(kw, this.currentPage);
      this.historyAnchors = new Map<string, number>(this.historyAnchors.set(kw, this.currentPage));
    }
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  @Builder
  SearchResultMeta(album: AlbumViewModel) {
    Row() {
      Text(album.author)
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (album.totalViews !== '0') {
        Text(`${album.totalViews} 次`)
          .fontSize(10)
          .fontColor($r('app.color.text_disabled'))
      }
    }
    .width('100%')
    .margin({ top: 4 })
  }

  @Builder
  SearchResultItem(index: number) {
    CoverContentCardView({
      src: this.albums[index].coverUrl,
      viewWidth: '100%',
      viewHeight: this.searchCoverHeight(),
      title: this.albums[index].name,
      description: '',
      imageAlt: `${this.albums[index].id}`,
      onCoverClick: () => this.onAlbumClick(this.albums[index]),
      onTitleClick: () => this.onAlbumClick(this.albums[index]),
      meta: () => {
        this.SearchResultMeta(this.albums[index])
      }
    })
      .reuseId('CoverContentCardView')
  }

  private isFilterActive(): boolean {
    return this.filterOrder !== 'mr';
  }

  private filterSummaryText(): string {
    let orderLabel = ORDER_NAME_MAP[this.filterOrder] ?? '最新';
    let parts: string[] = [orderLabel];
    if (this.totalCount > 0) {
      parts.push(`共 ${this.totalCount} 部`);
    }
    return parts.join(' · ');
  }

  @Builder
  SearchResultFooter() {
    if (this.isSearching || this.isLoadingEdge) {
      Row() {
        LoadingProgress()
          .width(20)
          .height(20)
          .color($r('app.color.brand'))
        Text('加载中...')
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .margin({ left: 8 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 8, bottom: 8 })
    }
  }

  @Builder
  FilterSheetBuilder() {
    SearchFilterSheet({
      initialOrder: this.filterOrder,
      // @StorageProp 不能直接赋给普通属性，这里从 CacheManager 读同一份真相
      initialScrollMode: this.cache?.isListScrollMode() ?? false,
      onConfirm: (order: string, scrollMode: boolean) => {
        if (this.cache) {
          this.cache.setListScrollMode(scrollMode);
        }
        if (order !== this.filterOrder) {
          this.applyFilter(order);
        }
        // 无论有没有改动都要关弹窗
        this.showFilterSheet = false;
      },
      onClose: () => {
        this.showFilterSheet = false;
      }
    })
  }

  @Builder
  SearchTopBar() {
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
    .width('100%')
    .padding({
      left: 12,
      right: 16,
      top: this.topSafeHeight + 4,
      bottom: 4
    })
    .backgroundColor($r('app.color.header_bg'))
    .backdropBlur(20)
  }

  build() {
    NavDestination() {
      Stack() {
        Refresh({ refreshing: $$this.isRefreshing }) {
          Scroll(this.resultScroller) {
            Column() {
              this.SearchTopBar()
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
                  this.repo.clearPrefix('pagedFeed', this.searchPrefix());
                  this.shownPages.clear();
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
            // ── 搜索前界面：与顶栏同属一个滚动容器 ──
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
              .padding({
                left: 16,
                right: 16,
                top: 10,
                bottom: 2
              })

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
                        .padding({
                          left: 6,
                          right: 6,
                          top: 6,
                          bottom: 6
                        })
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
                        .padding({
                          left: 8,
                          right: 8,
                          top: 8,
                          bottom: 8
                        })
                        .onClick(() => {
                          if (this.cache) {
                            this.cache.clearSearchHistory();
                            this.searchHistory = [];
                          }
                        })
                    }
                  }
                  .width('100%')
                  .padding({
                    left: 16,
                    right: 16,
                    top: 14,
                    bottom: 6
                  })

                  Flex({ alignItems: ItemAlign.Start, justifyContent: FlexAlign.Start, wrap: FlexWrap.Wrap }) {
                    ForEach(this.searchHistory, (item: string) => {
                      SearchHistoryChip({
                        label: item,
                        badge: this.historyPageText(item),
                        editing: this.historyEditMode,
                        maxWidth: this.historyAreaWidth,
                        onLongPress: () => {
                          if (!this.historyEditMode) {
                            this.historyEditMode = true;
                          }
                        },
                        onTap: () => {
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
                        }
                      })
                    }, (item: string) =>
                    `${item}|${this.historyEditMode ? 1 : 0}|${this.historyPageText(item)}`)
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12 })
                  .onAreaChange((_oldArea: Area, newArea: Area) => {
                    this.historyAreaWidth = Number(newArea.width);
                  })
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
            .justifyContent(FlexAlign.Start)
          } else {
            PagedGridList({
              itemCount: this.albums.length,
              dataVersion: this.dataVersion,
              useOwnScroll: false,
              scrollMode: this.scrollMode,
              currentPage: this.currentPage,
              totalPages: this.totalPages,
              shiftOnCountChange: this.shiftOnCountChange,
              loadMoreTrigger: this.loadMoreTrigger,
              loadMoreLocked: this.loadMoreLocked,
              scrollAtEnd: this.scrollAtEnd,
              onLoadMore: () => {
                this.loadNextPage();
              },
              onPageChange: (page: number) => {
                this.goToPage(page);
              },
              columnsTemplate: this.isTablet ? '1fr 1fr 1fr 1fr' : '1fr 1fr',
              columnsGap: 10,
              rowsGap: 10,
              contentLeft: 12,
              contentRight: 12,
              contentTop: 10,
              contentBottom: 10,
              itemBuilder: (index: number) => {
                this.SearchResultItem(index)
              },
              footerBuilder: () => {
                this.SearchResultFooter()
              }
            })
          }
            }
            .width('100%')
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.None)
          // 顶栏已在内容里；只给底部导航留内容偏移
          .contentEndOffset(this.bottomSafeHeight + 16)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .onReachStart(() => {
            if (!this.scrollMode) {
              return;
            }
            let prev = this.loadedMinPage - 1;
            if (!this.isLoadingEdge && !this.isSearching && prev >= 1) {
              this.isLoadingEdge = true;
              this.shiftOnCountChange = true;
              this.loadPage(prev, false)
                .finally(() => {
                  this.isLoadingEdge = false;
                  this.shiftOnCountChange = false;
                });
            }
          })
          .onDidScroll(() => {
            this.scrollAtEnd = this.resultScroller.isAtEnd();
          })
          .onReachEnd(() => {
            if (!this.scrollMode) {
              return;
            }
            this.scrollAtEnd = true;
            this.loadMoreTrigger++;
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

  // NavDestination 标准入口：参数与数据加载移入 onReady
  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    this.cache = await CacheManager.getInstance();
    this.searchHistory = this.cache.getSearchHistory();
    await this.refreshHistoryPages();
    let params = ctx.pathInfo.param as Record<string, string> | null;
    if (params && params.keyword) {
      this.keyword = params.keyword;
      // 断点直接就是 pageN
      let targetPage = this.cache.loadSearchAnchor(this.keyword.trim());
      this.doSearch(true, targetPage > 0 ? targetPage : 1);
    }
  }

  private async onPageShown(): Promise<void> {
    if (!this.cache) {
      this.cache = await CacheManager.getInstance();
    }
    // 重进页面：清掉 sp 范围，进入当前页时必然与 -1 不同，立即刷新列表
    if (this.hasSearched && this.keyword.trim().length > 0
      && !/^\d+$/.test(this.keyword.trim()) && !this.isSearching) {
      this.repo.clearPrefix('pagedFeed', this.searchPrefix());
      this.shownPages.clear();
      await this.loadPage(this.currentPage);
    }
  }

  /** 从缓存里把每个历史关键词的绝对索引与 total 读出来 */
  private async refreshHistoryPages(): Promise<void> {
    let anchors = new Map<string, number>();
    let totals = new Map<string, number>();
    let pageCounts = new Map<string, number>();
    if (this.cache) {
      for (let kw of this.searchHistory) {
        let page = this.cache.loadSearchAnchor(kw);
        if (page > 0) {
          anchors.set(kw, page);
        }
        let feed = await AlbumDao.loadFeed(this.searchServerKey(kw, 1));
        if (feed.total > 0) {
          totals.set(kw, feed.total);
          let firstPageCount = feed.sections.length > 0 ? feed.sections[0].albums.length : 0;
          if (firstPageCount > 0) {
            pageCounts.set(kw, Math.ceil(feed.total / firstPageCount));
          }
        }
      }
    }
    this.historyAnchors = anchors;
    this.historyTotals = totals;
    this.historyPageCounts = pageCounts;
  }

  /** 历史项显示：pageN / 总页数 */
  private historyPageText(kw: string): string {
    let page = this.historyAnchors.get(kw);
    if (page === undefined || page <= 0) {
      return '';
    }
    let pages = this.historyPageCounts.get(kw) ?? 0;
    return pages > 0 ? `${page}/${pages}` : `${page}`;
  }

  /** 仓储快照（JmAlbumInfo）→ 搜索页卡片模型，封面 URL 在这一层生成 */
  private toViewModels(snapshot: MoreFeedSnapshot): AlbumViewModel[] {
    let albums: AlbumViewModel[] = [];
    for (let album of snapshot.albums) {
      albums.push(AlbumViewModel.fromJmAlbumInfo(album,
        this.apiService.coverSource(album.id, '_3x4', album.image)));
    }
    return albums;
  }

  private searchServerKey(kw: string, serverPage: number): string {
    return PagedFeedKey.search(kw, this.filterOrder, 'site', '', '', serverPage);
  }

  private searchPrefix(): string {
    return PagedFeedKey.searchPrefix(this.keyword.trim(), this.filterOrder, 'site', '', '');
  }

  /** 写入某一页：有则替换，无则插入。翻页 / 触顶 / 触底 / 跳转 / 刷新共用此入口。 */
  private upsertPage(page: number, albums: AlbumViewModel[]): void {
    this.pageAlbums.set(page, albums);
    this.syncLoadedRange();
    this.rebuildVisibleAlbums();
  }

  /** 页边界由已加载页号推导，不再手工维护 */
  private syncLoadedRange(): void {
    if (this.pageAlbums.size === 0) {
      this.loadedMinPage = 0;
      this.loadedMaxPage = 0;
      return;
    }
    let pages: number[] = [];
    for (let page of this.pageAlbums.keys()) {
      pages.push(page);
    }
    pages.sort((a: number, b: number) => a - b);
    this.loadedMinPage = pages[0];
    this.loadedMaxPage = pages[pages.length - 1];
  }

  /** 清空所有页组（新搜索 / 换筛选 / 滑动模式跳转重置起点） */
  private clearPages(): void {
    this.pageAlbums.clear();
    this.albums = [];
    this.dataVersion++;
    this.loadedMinPage = 0;
    this.loadedMaxPage = 0;
  }

  /** 全局模式切换：官方行为是清空列表并从第一页重来 */
  private onScrollModeChanged(): void {
    if (!this.hasSearched) {
      return;
    }
    this.repo.clearPrefix('pagedFeed', this.searchPrefix());
    this.shownPages.clear();
    this.clearPages();
    this.currentPage = 1;
    this.totalCount = 0;
    this.totalPages = 1;
    this.doSearch(false, 1);
  }

  /** 重建当前渲染数组：翻页只显示当前页，滑动按页号顺序显示所有已加载页 */
  private rebuildVisibleAlbums(): void {
    let result: AlbumViewModel[] = [];
    if (this.scrollMode) {
      let pages: number[] = [];
      for (let page of this.pageAlbums.keys()) {
        pages.push(page);
      }
      pages.sort((a: number, b: number) => a - b);
      for (let page of pages) {
        let pageAlbums = this.pageAlbums.get(page);
        if (pageAlbums !== undefined) {
          for (let album of pageAlbums) {
            result.push(album);
          }
        }
      }
    } else {
      let current = this.pageAlbums.get(this.currentPage);
      if (current !== undefined) {
        for (let album of current) {
          result.push(album);
        }
      }
    }
    this.albums = result;
    this.dataVersion++;
  }

  /** 当前展示的卡片总数（用于空态判断） */
  private visibleCount(): number {
    return this.albums.length;
  }

  /**
   * 通过 DataRepository 读一个服务端页：调用方只给 key，不问本地有没有、不碰网络。
   * Refresh 会立即返回本地并后台下载；订阅回调负责把新数据增量同步到 UI。
   */
  private async readServerPage(
    kw: string,
    serverPage: number,
    policy: DataPolicy
  ): Promise<MoreFeedSnapshot | null> {
    let key = PagedFeedKey.search(kw, this.filterOrder, 'site', '', '', serverPage);
    let snapshot = await this.repo.get<MoreFeedSnapshot>('pagedFeed', key, policy);
    if (snapshot !== null) {
      // 同一个 key 只订阅一次，避免刷新回调被重复触发
      if (!this.subscribedKeys.has(key)) {
        this.subscribedKeys.add(key);
        this.repo.subscribe('pagedFeed', key, () => {
          if (this.hasSearched) {
            this.reloadFromLocal();
          }
        });
      }
      if (serverPage === 1 && snapshot.albums.length > 0
        && snapshot.total > snapshot.albums.length) {
        this.actualPageSize = snapshot.albums.length;
      }
    }
    return snapshot;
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

  /** 后台刷新完成后：只替换当前 pageN 那一组，不动其它页 */
  private reloadFromLocal(): void {
    let kw = this.keyword.trim();
    if (kw.length === 0) return;
    let snapshot = this.repoCache(this.searchServerKey(kw, this.currentPage));
    if (snapshot === null || snapshot.albums.length === 0) {
      return;
    }
    let albums = this.toViewModels(snapshot);
    this.upsertPage(this.currentPage, albums);
    if (snapshot.total > 0) {
      this.totalCount = snapshot.total;
      if (this.actualPageSize <= 0) {
        this.actualPageSize = albums.length;
      }
      if (this.actualPageSize > 0) {
        this.totalPages = Math.max(1, Math.ceil(snapshot.total / this.actualPageSize));
      }
    }
    this.resultLoaded = true;
  }

  private showToast(message: string): void {
    ErrorCenter.toast(message);
  }

  /**
   * 稳定的卡片点击回调：每次 build 都新建箭头函数会让所有已存在的组入参变化、
   * 整组重新 build，这里固化成实例字段，保证引用不变。
   */
  private handleAlbumClick = (album: AlbumViewModel): void => {
    this.onAlbumClick(album);
  };

  /** 从 repo 的内存缓存取快照（同步，刷新回调里用） */
  private repoCache(key: string): MoreFeedSnapshot | null {
    return this.repo.peek<MoreFeedSnapshot>('pagedFeed', key);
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

  /** 进入某页后的收尾：断点、总数、页数 */
  private finishEnterPage(kw: string, target: number, latestTotal: number): void {
    this.resultLoaded = true;
    // 断点直接记录 pageN
    if (this.cache && kw.length > 0 && !/^\d+$/.test(kw)) {
      this.cache.saveSearchAnchor(kw, target);
      this.historyAnchors = new Map<string, number>(this.historyAnchors.set(kw, target));
      if (latestTotal > 0) {
        this.historyTotals = new Map<string, number>(this.historyTotals.set(kw, latestTotal));
      }
    }
    if (latestTotal > 0) {
      this.totalCount = latestTotal;
      if (this.actualPageSize > 0) {
        let pages = Math.max(1, Math.ceil(latestTotal / this.actualPageSize));
        this.totalPages = pages;
        this.historyPageCounts = new Map<string, number>(this.historyPageCounts.set(kw, pages));
      } else {
        this.totalPages = Math.max(this.totalPages, target);
      }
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
    let limit = this.totalCount > 0 ? this.totalPages : Math.max(1, page);
    let target = Math.max(1, Math.min(limit, page));
    let oldPage = this.currentPage;
    let samePage = oldPage === target;
    if (scrollTop) {
      this.loadMoreTrigger = 0;
      this.loadMoreLocked = false;
      this.scrollAtEnd = false;
    }
    if (!samePage || this.visibleCount() === 0) {
      this.resultLoaded = false;
    }
    this.isSearching = true;
    this.isLoading = this.visibleCount() === 0;
    this.searchFailed = false;
    // 统一把当前页推进到本次加载页；滑动模式下它表示最近加载的页
    this.currentPage = target;

    let tStart = Date.now();
    let policy = this.shownPages.has(target) ? DataPolicy.LoadIfMissing : DataPolicy.Refresh;
    let snapshot = await this.readServerPage(kw, target, policy);
    let albums = snapshot !== null ? this.toViewModels(snapshot) : [];
    let latestTotal = this.totalCount;
    if (snapshot !== null && snapshot.total > latestTotal) {
      latestTotal = snapshot.total;
    }
    if (albums.length > 0) {
      if (target === 1 && this.actualPageSize <= 0) {
        this.actualPageSize = albums.length;
      }
      this.upsertPage(target, albums);
      this.finishEnterPage(kw, target, latestTotal);
    }
    this.shownPages.add(target);

    if (scrollTop && !samePage) {
      this.resultScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }
    this.isSearching = false;
    this.isLoading = false;
    console.info(`[SearchPage] loadPage page=${target}, total=${Date.now() - tStart}ms, ` +
      `count=${albums.length}`);
  }

  /** 补下一页：预加载与触底兜底共用，带并发锁 */
  private loadNextPage(): void {
    if (!this.scrollMode || this.isLoadingEdge || this.isSearching || this.loadMoreLocked) {
      return;
    }
    let next = this.loadedMaxPage + 1;
    if (next > this.totalPages) {
      return;
    }
    this.isLoadingEdge = true;
    this.loadMoreLocked = true;
    this.loadPage(next, false)
      .finally(() => {
        this.isLoadingEdge = false;
        this.loadMoreLocked = false;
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
      // 下拉刷新：强制重新下载当前 pageN
      this.repo.clearPrefix('pagedFeed', this.searchPrefix());
      this.shownPages.clear();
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
    console.info(`[SearchPage] goToPage page=${page}, target=${target}, current=${this.currentPage}, ` +
      `scrollMode=${this.scrollMode}, isSearching=${this.isSearching}`);
    if (target === this.currentPage || this.isSearching) {
      return;
    }
    if (this.scrollMode) {
      // 滑动模式是连续列表：跳转即重置起点，避免列表出现断层
      this.clearPages();
    }
    this.loadPage(target);
  }

  private applyFilter(order: string): void {
    this.showFilterSheet = false;
    if (this.filterOrder === order) {
      return;
    }
    this.filterOrder = order;
    this.actualPageSize = 0;
    this.totalCount = 0;
    this.totalPages = 1;
    this.clearPages();
    this.doSearch(false, 1);
  }

  private searchGridColumns(): number {
    return this.isTablet ? 4 : 2;
  }

  private searchCardWidth(): number {
    let columns = this.searchGridColumns();
    let gap = 10;
    let padding = 24;
    return Math.max(0, (this.screenWidth - padding - gap * (columns - 1)) / columns);
  }

  private searchCoverHeight(): number {
    return this.searchCardWidth() / 0.72;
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

}

/**
 * 搜索筛选半模态面板（独立组件自持草稿态，规避 bindSheet 一次性快照不刷新坑）
 */
@Component
struct SearchFilterSheet {
  initialOrder: string = 'mr';
  initialScrollMode: boolean = false;
  onConfirm: (order: string, scrollMode: boolean) => void = () => {
  };
  onClose: () => void = () => {
  };

  @State draftOrder: string = 'mr';
  /** false = 翻页模式，true = 滑动模式 */
  @State draftScrollMode: boolean = false;

  aboutToAppear(): void {
    this.draftOrder = this.initialOrder || 'mr';
    this.draftScrollMode = this.initialScrollMode;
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
            Row({ space: 2 }) {
              Text('翻页')
                .fontSize(12)
                .fontColor(!this.draftScrollMode
                  ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor(!this.draftScrollMode
                  ? $r('app.color.brand') : Color.Transparent)
                .onClick(() => {
                  this.draftScrollMode = false;
                })

              Text('滑动')
                .fontSize(12)
                .fontColor(this.draftScrollMode
                  ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor(this.draftScrollMode
                  ? $r('app.color.brand') : Color.Transparent)
                .onClick(() => {
                  this.draftScrollMode = true;
                })
            }
            .padding(2)
            .borderRadius(14)
            .backgroundColor($r('app.color.bg_secondary'))
          }
          .width('100%')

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
            this.draftScrollMode = this.initialScrollMode;
          })

        Button('确认')
          .layoutWeight(1)
          .height(42)
          .fontSize(15)
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_accent'))
          .onClick(() => this.onConfirm(this.draftOrder, this.draftScrollMode))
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
 * 搜索历史项：名字上限由容器实测宽度减去角标实测宽度得出。
 * 短名字按内容收紧；长名字在一行内省略，角标始终完整。
 */
@Component
struct SearchHistoryChip {
  label: string = '';
  badge: string = '';
  editing: boolean = false;
  /** 父级 Flex 的可用宽度，由 onAreaChange 实测后传入 */
  maxWidth: number = 0;
  onTap: () => void = () => {
  };
  onLongPress: () => void = () => {
  };

  @State private badgeWidth: number = 0;

  /** 父级 Flex 12×2 padding、胶囊 14×2 内边距、4×2 外边距、6 Row 间隙 */
  private nameMaxWidth(): number {
    // 首帧尚未测到容器宽度时先按内容显示，避免名字被 0 宽上限隐藏
    if (this.maxWidth <= 0) return Number.MAX_SAFE_INTEGER;
    let reserved: number = 12 * 2 + 14 * 2 + 4 * 2 + 6 + this.badgeWidth;
    return Math.max(0, this.maxWidth - reserved);
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Row({ space: 6 }) {
        Text(this.label)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.text_secondary'))
          .fontSize(13)
          .maxLines(1)
          .constraintSize({ maxWidth: this.nameMaxWidth() })

        // 上次阅读位置：n/N；实测其宽度，名字上限按它让位
        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(9)
            .fontColor($r('app.color.brand'))
            .backgroundColor($r('app.color.brand_bg'))
            .borderRadius(8)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .onAreaChange((_oldArea: Area, newArea: Area) => {
              this.badgeWidth = Number(newArea.width);
            })
        }
      }
      .backgroundColor($r('app.color.bg_page'))
      .padding({ top: 7, bottom: 7, left: 14, right: 14 })
      .borderRadius(999)
      .border({ width: 0.5, color: $r('sys.color.comp_divider') })
      .margin(4)

      if (this.editing) {
        SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
          .fontSize(14)
          .fontColor([$r('app.color.text_tertiary')])
      }
    }
    .gesture(
      LongPressGesture()
        .onAction(() => this.onLongPress())
    )
    .onClick(() => this.onTap())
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
