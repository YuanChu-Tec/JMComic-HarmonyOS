import { display, LengthMetrics } from '@kit.ArkUI';
import { ApiService } from '../network/ApiService';
import { AlbumViewModel, respToJmAlbumInfo } from '../models/Album';
import { RespJmAlbumInfo } from '../models/dto/ApiDto';
import { CacheManager } from '../services/CacheManager';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { AlbumPage } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { navPop, navPush } from '../common/NavHelper';
import { AlbumDetailParams } from '../common/RouteParams';
import { HAIRLINE_BORDER } from '../utils/UiEffects';
import { PagedGridList } from '../components/PagedGridList';
import { CoverContentCardView } from '../components/CoverContentCardView';
import { CoverInfoView } from '../components/CoverInfoView';
import { ErrorCenter } from '../common/ErrorCenter';

const SEARCH_ORDER_OPTIONS: string[] = ['', 'mv', 'mp', 'tf', 'old'];
const SEARCH_TYPE_OPTIONS: string[] = ['site', 'work', 'author', 'tag', 'character'];

/** 官方 cat_sort.* 资源键：排序项的显示名 */
function orderLabel(value: string): ResourceStr {
  if (value === 'mv') {
    return $r('app.string.cat_sort_mostViews');
  }
  if (value === 'mp') {
    return $r('app.string.cat_sort_mostImages');
  }
  if (value === 'tf') {
    return $r('app.string.cat_sort_mostHearts');
  }
  if (value === 'old') {
    return $r('app.string.cat_sort_oldest');
  }
  return $r('app.string.cat_sort_latest');
}

/** 一次搜索页的结果（列表不落库） */
interface SearchPageData {
  albums: AlbumViewModel[];
  total: number;
}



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
  /** 官方 hot_tags：热门成人主题，搜索前界面展示 */
  @State hotTags: string[] = [];
  /** 官方 random_recommend：搜索记录下方随机推荐 */
  @State randomRecommends: AlbumViewModel[] = [];
  @State searchFailed: boolean = false;
  /** 本页是否已经拉过结果：避免加载中误判为"未找到" */
  @State resultLoaded: boolean = false;
  @State filterOrder: string = '';
  /** 官方结果头：年份 / 月份筛选，空串表示全部 */
  @State filterYear: string = '';
  @State filterMonth: string = '';
  /** 官方搜索栏内分类：成人A漫 / H动漫 / 小电影 */
  @State searchCategory: number = 0;
  /** 官方搜索类型：站内搜索 / 作品 / 作者 / 标签 / 登场人物 */
  @State searchType: string = 'site';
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
  private resultScroller: Scroller = new Scroller();
  /** 当前打开的自定义弹窗 id（openCustomDialog 返回），关闭时使用 */
  private dialogId: number = -1;
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  private isTablet: boolean = this.screenWidth >= 600;

  async doSearch(isNewSearch: boolean = true, targetPage: number = 1): Promise<void> {
    let kw = this.keyword.trim();
    if (kw.length === 0) return;

    // 官方分流：只有“成人A漫”走站内搜索；
    // H动漫(video) / 小电影(movie) 官方跳 /movies?videoType=..&searchQuery=..，不进搜索历史
    if (this.searchCategory !== 0) {
      this.showToast('影视模块未接入');
      return;
    }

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
      this.hasSearched = true;
      this.actualPageSize = 0;
      // 新搜索：清掉仓库缓存与已有页组，进入第一页时必下载
      this.shownPages.clear();
      this.clearPages();
      if (this.cache) {
        this.cache.addSearchHistory(kw);
        this.searchHistory = this.cache.getSearchHistory();
      }
    }

    // 新搜索：sp 范围已清为 -1，进入第一页时必刷新
    await this.loadPage(Math.max(1, targetPage));
  }

  onAlbumClick(album: AlbumViewModel): void {
    // 进详情前记下断点，重进搜索页可直接回到该页
    let kw = this.keyword.trim();
    if (this.cache && kw.length > 0 && !/^\d+$/.test(kw) && this.currentPage > 0) {
      this.cache.saveSearchAnchor(kw, this.currentPage);
    }
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  @Builder
  SearchResultMeta(album: AlbumViewModel) {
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

  @Builder
  RandomRecommendCard(album: AlbumViewModel) {
    CoverInfoView({
      src: album.coverUrl,
      viewWidth: '100%',
      viewHeight: this.searchCoverHeight(),
      title: album.name,
      author: album.author,
      imageAlt: `${album.id}`,
      onCoverClick: () => this.onAlbumClick(album),
      onTitleClick: () => this.onAlbumClick(album),
      onAuthorClick: () => this.onAlbumClick(album)
    })
      .reuseId('CoverInfoView')
  }

  @Builder
  HelpDialogContent() {
    SearchHelpDialog({
      onClose: () => this.closeDialog()
    })
  }

  @Builder
  SortDialogContent() {
    SortDialog({
      initialOrder: this.filterOrder,
      onPick: (order: string) => {
        this.closeDialog();
        this.applyFilter(order);
      },
      onClose: () => this.closeDialog()
    })
  }

  @Builder
  SearchResultFooter() {
    if (this.isSearching || this.isLoadingEdge) {
      Row() {
        LoadingProgress()
          .width(20)
          .height(20)
          .color($r('app.color.og'))
        Text('加载中...')
          .fontSize(12)
          .fontColor($r('app.color.lgy'))
          .margin({ left: 8 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 8, bottom: 8 })
    }
  }

  /** 官方结果头：'关键词' 共 N 结果 + 年份 / 月份下拉 + 排序按钮 */
  @Builder
  ResultHeader() {
    Row({ space: 6 }) {
      // 官方整句靠左：「搜索 '关键词' 共 N 结果」
      Text() {
        Span($r('app.string.search_search'))
        Span(` '${this.keyword.trim()}' 共 ${this.totalCount >= 10000 ? '10000+' : this.totalCount} `)
        Span($r('app.string.search_results'))
      }
      .fontSize(14)
      .fontColor($r('app.color.fg'))
      .textAlign(TextAlign.Start)
      .layoutWeight(1)

      Text(this.filterYear.length > 0
        ? this.filterYear : $r('app.string.search_all_years'))
        .fontSize(14)
        .fontColor($r('app.color.fg'))
        .height(26)
        .padding({
          left: 6,
          right: 6,
          top: 0,
          bottom: 0
        })
        .textAlign(TextAlign.Center)
        .borderRadius(6)
        .border({ width: 1, color: $r('app.color.og') })
        .bindMenu(this.yearMenuItems(), {
          maxHeight: LengthMetrics.vp(320)
        })

      Text(this.filterMonth.length > 0
        ? this.filterMonth : $r('app.string.search_all_months'))
        .fontSize(14)
        .fontColor($r('app.color.fg'))
        .height(26)
        .padding({
          left: 6,
          right: 6,
          top: 0,
          bottom: 0
        })
        .textAlign(TextAlign.Center)
        .borderRadius(6)
        .border({ width: 1, color: $r('app.color.og') })
        .bindMenu(this.monthMenuItems(), {
          maxHeight: LengthMetrics.vp(320)
        })

      Text(orderLabel(this.filterOrder))
        .fontSize(14)
        .fontColor($r('app.color.fg'))
        .height(26)
        .padding({
          left: 6,
          right: 6,
          top: 0,
          bottom: 0
        })
        .borderRadius(6)
        .border({ width: 1, color: $r('app.color.og') })
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.openSortDialog();
        })
    }
    .width('100%')
    .padding({
      left: 8,
      right: 8,
      top: 4,
      bottom: 4
    })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  SearchTopBar() {
    Column() {
      Row() {
        // 返回键独立成最左列，输入框与选项整体作为右侧列
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(24)
          .fontColor([$r('app.color.on_og')])
          .padding(8)
          .onClick(() => this.onBack())

        Column() {
          Row() {
            Search({ value: this.keyword, placeholder: $r('app.string.search_search_keyword') })
              .height(40)
              .textFont({ size: 15 })
              .layoutWeight(1)
              .backgroundColor($r('app.color.white'))
              .borderRadius(20)
              .placeholderColor($r('app.color.gray_400'))
              .fontColor($r('app.color.gy'))
              .onChange((value: string) => {
                this.keyword = value;
              })
              .onSubmit(() => {
                this.doSearch(true, 1);
              })
              .margin({ right: 12 })
          }
          .width('100%')
          .padding({ left: 4 })

          Row({ space: 4 }) {
            Image($r('app.media.search_icon_help'))
              .width(14)
              .height(14)
              .fillColor($r('app.color.on_og'))

            Text($r('app.string.search_best_search_posture'))
              .fontSize(12)
              .fontColor($r('app.color.on_og'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Start)
          .alignItems(VerticalAlign.Center)
          .padding({ left: 4 })
          .margin({ top: 8 })
          .onClick(() => this.openSearchHelp())

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
            this.SearchOption($r('app.string.search_radio_option_0'), '0', 'search_category',
              this.searchCategory === 0, () => this.applySearchCategory(0))
            this.SearchOption($r('app.string.search_radio_option_1'), '1', 'search_category',
              this.searchCategory === 1, () => this.applySearchCategory(1))
            this.SearchOption($r('app.string.search_radio_option_2'), '2', 'search_category',
              this.searchCategory === 2, () => this.applySearchCategory(2))
          }
          .width('100%')
          .margin({ top: 6 })

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
            ForEach(SEARCH_TYPE_OPTIONS, (value: string) => {
              this.SearchOption(this.searchTypeLabel(value), value, 'search_type',
                this.searchType === value, () => this.applySearchType(value))
            }, (value: string) => value)
          }
          .width('100%')
          .margin({ top: 6 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 12 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({
      left: 12,
      right: 16,
      top: this.topSafeHeight + 4,
      bottom: 4
    })
    .backgroundColor($r('app.color.og'))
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
                this.SearchLoadingState()
              } else if (this.searchFailed && this.hasSearched && this.visibleCount() === 0) {
                this.SearchFailedState()
              } else if (this.hasSearched && this.resultLoaded && this.visibleCount() === 0) {
                this.SearchEmptyState()
              } else if (!this.hasSearched) {
                this.SearchHistoryArea()
              } else {
                Column() {
                  this.ResultHeader()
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
                    columnsTemplate: this.isTablet ? '1fr 1fr 1fr 1fr' : '1fr 1fr 1fr',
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
                .width('100%')
                .backgroundColor($r('app.color.white'))
              }
            }
            .width('100%')
          }
          .width('100%')
          .height('100%')
          .align(Alignment.Top)
          .backgroundColor($r('app.color.default_bg'))
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.None)
          .padding({ bottom: this.bottomSafeHeight + 16 })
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
          // 官方下拉刷新与分页模式无关：任何模式下都回到第 1 页重拉
          this.pullRefresh();
        })
        .backgroundColor($r('app.color.og'))
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.default_bg'))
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
  SearchLoadingState() {
    Column() {
      LoadingProgress()
        .width(40)
        .height(40)
        .color($r('app.color.og'))
      Text('搜索中...')
        .fontSize(14)
        .fontColor($r('app.color.lgy'))
        .margin({ top: 12 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  SearchFailedState() {
    Column() {
      Text('加载失败')
        .fontSize(16)
        .fontColor($r('app.color.lgy'))
      Button('重新加载')
        .fontSize(14)
        .fontColor($r('app.color.on_og'))
        .backgroundColor($r('app.color.og'))
        .borderRadius(18)
        .padding({ left: 24, right: 24 })
        .height(36)
        .margin({ top: 16 })
        .onClick(() => {
          this.shownPages.clear();
          this.loadPage(this.currentPage);
        })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  SearchEmptyState() {
    Column() {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(48)
        .fontColor([$r('app.color.fg_disabled')])
      Text($r('app.string.search_no_data_found'))
        .fontSize(16)
        .fontColor($r('app.color.lgy'))
        .margin({ top: 12 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  SearchHistoryArea() {
    Column() {
      // 官方：卡片与标题始终渲染，只有标签内容随数据有无
      Column({ space: 8 }) {
        Text($r('app.string.search_popular_adult_topics'))
          .fontSize(16)
          .fontWeight(FontWeight.Bolder)
          .fontColor($r('app.color.fg'))
          .width('100%')

        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.hotTags, (tag: string) => {
            Text(`#${tag}`)
              .fontSize(12)
              .fontColor($r('app.color.gy'))
              .padding(4)
              .margin(4)
              .borderRadius(6)
              .border({ width: 1, color: $r('app.color.gy') })
              .onClick(() => {
                this.keyword = tag;
                this.doSearch(true, 1);
              })
          }, (tag: string) => tag)
        }
        .width('100%')
      }
      .width('100%')
      .padding(8)
      .margin({ top: 12 })
      .backgroundColor($r('app.color.white'))
      .alignItems(HorizontalAlign.Start)

      if (this.searchHistory.length > 0) {
        Column() {
          Text($r('app.string.search_search_history'))
            .fontSize(16)
            .fontWeight(FontWeight.Bolder)
            .fontColor($r('app.color.fg'))
            .width('100%')

          ForEach(this.searchHistory, (item: string) => {
            Row() {
              Text(item)
                .fontSize(14)
                .fontColor($r('app.color.fg'))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ top: 12, bottom: 12 })
                .onClick(() => {
                  this.keyword = item;
                  this.doSearch(true, 1);
                })

              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(16)
                .fontColor([$r('app.color.gy')])
                .padding({ left: 8, top: 8, bottom: 8 })
                .onClick(() => {
                  if (this.cache) {
                    this.cache.removeSearchHistory(item);
                    this.searchHistory = this.cache.getSearchHistory();
                  }
                })
            }
            .width('100%')
            .border({ width: { bottom: 0.5 }, color: $r('app.color.tgy') })
          }, (item: string) => item)

          Row() {
            Blank()

            Text($r('app.string.search_clear_search_history'))
              .fontSize(14)
              .fontColor($r('app.color.og'))
              .padding({ top: 12, bottom: 4 })
              .onClick(() => {
                if (this.cache) {
                  this.cache.clearSearchHistory();
                  this.searchHistory = [];
                }
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({
          left: 8,
          right: 8,
          top: 8,
          bottom: 4
        })
        .margin({ top: 12 })
        .backgroundColor($r('app.color.white'))
        .alignItems(HorizontalAlign.Start)
      } else {
        Column() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(48)
            .fontColor([$r('app.color.fg_disabled')])
          Text('输入关键词搜索漫画')
            .fontSize(15)
            .fontColor($r('app.color.fg_disabled'))
            .margin({ top: 12 })
        }
        .width('100%')
        .padding({ top: 80 })
        .justifyContent(FlexAlign.Center)
      }

      // 官方：卡片与标题始终渲染，列表为空时只留标题
      Column({ space: 8 }) {
        Text($r('app.string.search_random_recommendation'))
          .fontSize(16)
          .fontWeight(FontWeight.Bolder)
          .fontColor($r('app.color.fg'))
          .width('100%')

        if (this.randomRecommends.length > 0) {
          Grid() {
            ForEach(this.randomRecommends, (album: AlbumViewModel) => {
              GridItem() {
                this.RandomRecommendCard(album)
              }
            }, (album: AlbumViewModel) => `${album.id}`)
          }
          .columnsTemplate(this.isTablet ? '1fr 1fr 1fr 1fr' : '1fr 1fr 1fr')
          .columnsGap(8)
          .rowsGap(8)
          .width('100%')
        }
      }
      .width('100%')
      .padding(8)
      .margin({ top: 12 })
      .backgroundColor($r('app.color.white'))
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .justifyContent(FlexAlign.Start)
  }

  onBack(): void {
    if (this.hasSearched) {
      this.hasSearched = false;
      this.clearPages();
      this.resultLoaded = false;
      this.currentPage = 1;
      this.totalCount = 0;
      this.totalPages = 1;
      // 官返回时重置整个搜索配置（相当于官方 setState(默认配置)）
      this.keyword = '';
      this.searchCategory = 0;
      this.filterOrder = '';
      this.filterYear = '';
      this.filterMonth = '';
      this.searchType = 'site';
      if (this.cache) {
        this.cache.setSearchType('site');
      }
      // 内容从结果列表换成搜索前界面后，回到页面顶部
      setTimeout(() => {
        this.resultScroller.scrollTo({ xOffset: 0, yOffset: 0 });
      }, 0);
    } else {
      navPop();
    }
  }

  /*
   * 旧主干已注释，保留供对照。
   build() {
    NavDestination() {
      Stack() {
        Scroll(this.resultScroller) {
          Column() {
            this.SearchTopBar()
            Refresh({ refreshing: $$this.isRefreshing }) {
              Column() {
                if (this.isLoading && this.visibleCount() === 0) {
            Column() {
              LoadingProgress()
                .width(40)
                .height(40)
                .color($r('app.color.og'))
              Text('搜索中...')
                .fontSize(14)
                .fontColor($r('app.color.lgy'))
                .margin({ top: 12 })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.searchFailed && this.hasSearched && this.visibleCount() === 0) {
            Column() {
              Text('加载失败')
                .fontSize(16)
                .fontColor($r('app.color.lgy'))
              Button('重新加载')
                .fontSize(14)
                .fontColor($r('app.color.on_og'))
                .backgroundColor($r('app.color.og'))
                .borderRadius(18)
                .padding({ left: 24, right: 24 })
                .height(36)
                .margin({ top: 16 })
                .onClick(() => {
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
                .fontColor([$r('app.color.fg_disabled')])
              Text('未找到相关漫画')
                .fontSize(16)
                .fontColor($r('app.color.lgy'))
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
                  .fontColor($r('app.color.lgy'))
                  .layoutWeight(1)

                Text('示例【+全彩 +人妻】')
                  .fontSize(12)
                  .fontColor($r('app.color.lgy'))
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
                      .fontColor($r('app.color.fg'))
                    Blank()
                    if (this.historyEditMode) {
                      Text('取消')
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.gy'))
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
                        .fontColor([$r('app.color.lgy')])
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
                        .fontColor($r('app.color.lgy'))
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
                    .fontColor([$r('app.color.fg_disabled')])
                  Text('输入关键词搜索漫画')
                    .fontSize(15)
                    .fontColor($r('app.color.fg_disabled'))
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
              columnsTemplate: this.isTablet ? '1fr 1fr 1fr 1fr' : '1fr 1fr 1fr',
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
          .onRefreshing(() => {
            // 滑动模式用触顶/触底加载相邻页；下拉刷新会替换列表，与连续列表冲突
            if (this.scrollMode) {
              this.isRefreshing = false;
              return;
            }
            this.pullRefresh();
          })
          .width('100%')
        }
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)
      .contentEndOffset(this.bottomSafeHeight + 16)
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
      .backgroundColor($r('app.color.white'))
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
  */

  @Builder
  RadioIndicator() {
    Stack() {
      Circle({ width: 16, height: 16 })
        .fillOpacity(0)
        .stroke($r('app.color.on_og'))
        .strokeWidth(2)

      Circle({ width: 10, height: 10 })
        .fill($r('app.color.on_og'))
    }
  }

  @Builder
  SearchOption(label: Resource, value: string, group: string, selected: boolean, onTap: () => void) {
    Row({ space: 4 }) {
      Radio({
        value: value,
        group: group,
        indicatorType: RadioIndicatorType.CUSTOM,
        indicatorBuilder: this.RadioIndicator
      })
        .checked(selected)
        .width(18)
        .height(18)
        .radioStyle({
          checkedBackgroundColor: Color.Transparent,
          uncheckedBorderColor: $r('app.color.on_og')
        })
        .onChange((isChecked: boolean) => {
          if (isChecked) {
            onTap();
          }
        })

      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.on_og'))
        .onClick(onTap)
    }
    .padding({
      left: 0,
      right: 8,
      top: 2,
      bottom: 2
    })
  }

  private searchTypeLabel(value: string): Resource {
    if (value === 'work') {
      return $r('app.string.search_search_type_work');
    }
    if (value === 'author') {
      return $r('app.string.search_search_type_author');
    }
    if (value === 'tag') {
      return $r('app.string.search_search_type_tag');
    }
    if (value === 'character') {
      return $r('app.string.search_search_type_character');
    }
    return $r('app.string.search_search_type_site');
  }

  private applySearchCategory(value: number): void {
    if (this.searchCategory === value) {
      return;
    }
    this.searchCategory = value;
  }

  private applySearchType(value: string): void {
    if (this.searchType === value) {
      return;
    }
    this.searchType = value;
    // 官方写入 sessionStorage，等价落到本地配置
    if (this.cache) {
      this.cache.setSearchType(value);
    }
    if (this.hasSearched && this.keyword.trim().length > 0) {
      this.shownPages.clear();
      this.clearPages();
      this.currentPage = 1;
      this.totalCount = 0;
      this.totalPages = 1;
      this.doSearch(false, 1);
    }
  }

  /** 关闭当前自定义弹窗（openCustomDialog 返回的 dialogId） */
  private closeDialog(): void {
    if (this.dialogId >= 0) {
      this.getUIContext().getPromptAction().closeCustomDialog(this.dialogId);
      this.dialogId = -1;
    }
  }

  private async onPageShown(): Promise<void> {
    if (!this.cache) {
      this.cache = await CacheManager.getInstance();
    }
    // 重进页面：清掉 sp 范围，进入当前页时必然与 -1 不同，立即刷新列表
    if (this.hasSearched && this.keyword.trim().length > 0
      && !/^\d+$/.test(this.keyword.trim()) && !this.isSearching) {
      this.shownPages.clear();
      await this.loadPage(this.currentPage);
    }
  }

  private openSearchHelp(): void {
    this.getUIContext().getPromptAction().openCustomDialog({
      builder: () => {
        this.HelpDialogContent();
      },
      autoCancel: true,
      alignment: DialogAlignment.Center
    }).then((id: number) => {
      this.dialogId = id;
    });
  }

  /** 官方排序：居中 Dialog，选中即时生效并关闭 */
  private openSortDialog(): void {
    this.getUIContext().getPromptAction().openCustomDialog({
      builder: () => {
        this.SortDialogContent();
      },
      autoCancel: true,
      alignment: DialogAlignment.Center
    }).then((id: number) => {
      this.dialogId = id;
    });
  }

  // NavDestination 标准入口：参数与数据加载移入 onReady
  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    this.cache = await CacheManager.getInstance();
    this.searchHistory = this.cache.getSearchHistory();
    this.searchType = this.cache.getSearchType();
    this.loadHotTags();
    this.loadRandomRecommends();
    let params = ctx.pathInfo.param as Record<string, string> | null;
    if (params && params.keyword) {
      this.keyword = params.keyword;
      // 断点直接就是 pageN
      let targetPage = this.cache.loadSearchAnchor(this.keyword.trim());
      this.doSearch(true, targetPage > 0 ? targetPage : 1);
    }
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

  /** 官方 hot_tags：热门成人主题，只取一次，失败不影响搜索 */
  private async loadHotTags(): Promise<void> {
    try {
      let resp = await this.apiService.hot_tags();
      if (resp.code === 200 && resp.data) {
        this.hotTags = resp.data as Object as string[];
      }
    } catch (err) {
      console.error(`[SearchPage] hot_tags failed: ${JSON.stringify(err)}`);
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
    }
    if (latestTotal > 0) {
      this.totalCount = latestTotal;
      if (this.actualPageSize > 0) {
        let pages = Math.max(1, Math.ceil(latestTotal / this.actualPageSize));
        this.totalPages = pages;
      } else {
        this.totalPages = Math.max(this.totalPages, target);
      }
    }
  }

  /** 官方 random_recommend：搜索记录下方的随机推荐 */
  private async loadRandomRecommends(): Promise<void> {
    try {
      let resp = await this.apiService.recommend();
      if (resp.code === 200 && resp.data) {
        let raws = resp.data as Object as RespJmAlbumInfo[];
        let list: AlbumViewModel[] = [];
        for (let raw of raws) {
          let info = respToJmAlbumInfo(raw);
          list.push(AlbumViewModel.fromJmAlbumInfo(info,
            this.apiService.coverSource(info.id, '_3x4', info.image)));
        }
        this.randomRecommends = list;
      }
    } catch (err) {
      console.error(`[SearchPage] random_recommend failed: ${JSON.stringify(err)}`);
    }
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

  /** 拉一个服务端搜索页（列表不落库） */
  private async fetchSearchPage(kw: string, serverPage: number, force: boolean = false): Promise<SearchPageData> {
    let key = DataResource.feedSearch(kw, this.filterOrder, this.searchType,
      this.filterYear, this.filterMonth, serverPage);
    let result = await this.repo.get<AlbumPage>(key,
      force ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
    if (result === null) {
      return { albums: [], total: -1 } as SearchPageData;
    }
    let albums: AlbumViewModel[] = [];
    for (let raw of result.list) {
      let info = respToJmAlbumInfo(raw);
      albums.push(AlbumViewModel.fromJmAlbumInfo(info,
        this.apiService.coverSource(info.id, '_3x4', info.image)));
    }
    return { albums: albums, total: result.total } as SearchPageData;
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
    let pageData = await this.fetchSearchPage(kw, target, !this.shownPages.has(target));
    let albums = pageData.albums;
    let latestTotal = this.totalCount;
    if (pageData.total > latestTotal) {
      latestTotal = pageData.total;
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

  /** 下拉刷新：官方 onRefresh → 回到第 1 页重新拉取（两种分页模式一致） */
  private async pullRefresh(): Promise<void> {
    let kw = this.keyword.trim();
    if (this.isPulling || !this.hasSearched || kw.length === 0 || /^\d+$/.test(kw)) {
      this.isRefreshing = false;
      return;
    }
    this.isPulling = true;
    try {
      // 官方 Me(false,true,1,0)：重置到第 1 页并强制重新下载
      this.shownPages.clear();
      this.clearPages();
      this.currentPage = 1;
      this.totalCount = 0;
      this.totalPages = 1;
      await this.loadPage(1);
      if (this.searchFailed) {
        this.showToast('刷新失败，已保留本地内容');
      }
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  /** 官方年份列表：今年往前到 2017 */
  private yearOptions(): number[] {
    let current = new Date().getFullYear();
    let years: number[] = [];
    for (let y = current; y >= 2017; y--) {
      years.push(y);
    }
    return years;
  }

  /** 官方年份下拉：全部年份 + 2017..今年（倒序），系统菜单 */
  private yearMenuItems(): MenuElement[] {
    let items: MenuElement[] = [{
      value: $r('app.string.search_all_years'),
      action: () => this.applyDateFilter('', this.filterMonth)
    } as MenuElement];
    for (let year of this.yearOptions()) {
      items.push({
        value: `${year}`,
        action: () => this.applyDateFilter(`${year}`, this.filterMonth)
      } as MenuElement);
    }
    return items;
  }

  /** 官方月份下拉：全部月份 + 1..12，系统菜单 */
  private monthMenuItems(): MenuElement[] {
    let items: MenuElement[] = [{
      value: $r('app.string.search_all_months'),
      action: () => this.applyDateFilter(this.filterYear, '')
    } as MenuElement];
    for (let month = 1; month <= 12; month++) {
      items.push({
        value: `${month}`,
        action: () => this.applyDateFilter(this.filterYear, `${month}`)
      } as MenuElement);
    }
    return items;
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

  /** 官方切换年/月立即重查第 1 页 */
  private applyDateFilter(year: string, month: string): void {
    if (this.filterYear === year && this.filterMonth === month) {
      return;
    }
    this.filterYear = year;
    this.filterMonth = month;
    if (this.hasSearched && this.keyword.trim().length > 0) {
      this.shownPages.clear();
      this.actualPageSize = 0;
      this.totalCount = 0;
      this.totalPages = 1;
      this.clearPages();
      this.doSearch(false, 1);
    }
  }

  private searchGridColumns(): number {
    return this.isTablet ? 4 : 3;
  }

}

/**
 * 排序弹窗：对齐官方 MuiPaper —— 宽 90%、grey900 纸面、白字、4 列网格、右上角关闭
 */
@Component
struct SortDialog {
  initialOrder: string = '';
  onPick: (order: string) => void = () => {
  };
  onClose: () => void = () => {
  };

  @Builder
  SortOption(value: string) {
    Text(orderLabel(value))
      .fontSize(14)
      .fontColor(this.initialOrder === value
        ? $r('app.color.on_og') : $r('app.color.fg'))
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .padding({ top: 12, bottom: 12 })
      .borderRadius(4)
      .border({ width: 1, color: $r('app.color.og') })
      .backgroundColor(this.initialOrder === value ? $r('app.color.og') : Color.Transparent)
      .onClick(() => this.onPick(value))
  }

  build() {
    Column() {
      // DialogTitle：p-2，标题居中；关闭按钮绝对定位 right:8 top:8
      Stack({ alignContent: Alignment.Center }) {
        Text($r('app.string.cat_sort_sort_by'))
          .fontSize(17)
          .fontColor($r('app.color.fg'))
          .width('100%')
          .textAlign(TextAlign.Center)

        Row() {
          Blank()

          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(18)
            .fontColor([$r('app.color.lgy')])
            .onClick(() => this.onClose())
        }
        .width('100%')
      }
      .width('100%')
      .height(48)
      .padding({
        left: 8,
        right: 8,
        top: 8,
        bottom: 8
      })

      // DialogContent dividers
      Divider()
        .color($r('app.color.tgy'))

      Column({ space: 16 }) {
        ForEach(this.rows(), (row: string[], index: number) => {
          Row({ space: 16 }) {
            ForEach(row, (value: string) => {
              this.SortOption(value)
            }, (value: string) => value)

            ForEach(this.fillers(row.length), (i: number) => {
              Blank()
                .layoutWeight(1)
            }, (i: number) => `fill_${index}_${i}`)
          }
          .width('100%')
        }, (row: string[], index: number) => `row_${index}`)
      }
      .width('100%')
      .padding(8)
    }
    .width('90%')
    .backgroundColor(Color.Transparent)
    .alignItems(HorizontalAlign.Start)
  }

  /** 官方 grid-cols-4：每 4 个一行 */
  private rows(): string[][] {
    let result: string[][] = [];
    let row: string[] = [];
    for (let v of SEARCH_ORDER_OPTIONS) {
      row.push(v);
      if (row.length === 4) {
        result.push(row);
        row = [];
      }
    }
    if (row.length > 0) {
      result.push(row);
    }
    return result;
  }

  /** 补齐每行到 4 个，保证末行选项不被拉伸 */
  private fillers(count: number): number[] {
    let list: number[] = [];
    for (let i = count; i < 4; i++) {
      list.push(i);
    }
    return list;
  }
}

/**
 * 搜索语法帮助弹窗，对齐官方“搜索的最佳姿态？”
 */
@Component
struct SearchHelpDialog {
  onClose: () => void = () => {
  };

  build() {
    Column({ space: 8 }) {
      Row() {
        Text($r('app.string.search_help_searchBestPosture'))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.fg'))
          .layoutWeight(1)

        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(18)
            .fontColor([$r('app.color.gy')])
        }
        .width(32)
        .height(32)
        .onClick(() => this.onClose())
      }
      .width('100%')

      Text($r('app.string.search_help_includeSearch'))
        .fontSize(13)
        .fontColor($r('app.color.gy'))
        .width('100%')
      Text($r('app.string.search_help_dreamOfBeingHero'))
        .fontSize(13)
        .fontColor($r('app.color.gy'))
        .width('100%')
      Text($r('app.string.search_help_noSkillsStruggle'))
        .fontSize(13)
        .fontColor($r('app.color.gy'))
        .width('100%')
      Text($r('app.string.search_help_giveUpAdventurerPath'))
        .fontSize(13)
        .fontColor($r('app.color.gy'))
        .width('100%')
      Text($r('app.string.search_help_example1'))
        .fontSize(13)
        .fontColor($r('app.color.fg'))
        .width('100%')
      Text($r('app.string.search_help_example2'))
        .fontSize(13)
        .fontColor($r('app.color.fg'))
        .width('100%')
      Text($r('app.string.search_help_example3'))
        .fontSize(13)
        .fontColor($r('app.color.fg'))
        .width('100%')

      Button($r('app.string.search_help_iLearnedIt'))
        .fontSize(14)
        .height(40)
        .width('100%')
        .backgroundColor($r('app.color.og'))
        .fontColor($r('app.color.on_og'))
        .borderRadius(20)
        .margin({ top: 8 })
        .onClick(() => this.onClose())
    }
    .width('84%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .backgroundColor($r('app.color.white'))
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
