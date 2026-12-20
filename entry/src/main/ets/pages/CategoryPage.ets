import { display, uiMaterial, curves } from '@kit.ArkUI';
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
import {
  AlbumViewModel, JmAlbumInfo, albumToJmAlbumInfo, respToJmAlbumInfo
} from '../models/Album';
import { parseCommentRaw } from '../models/ComicAlbum';
import {
  CommentPageData, CommentInfoRaw, FavoriteFolderItem
} from '../models/dto/ApiDto';
import { CacheManager } from '../services/CacheManager';
import { DataRepository, DataPolicy } from '../repository/DataRepository';
import { HomeFeedSnapshot } from '../repository/HomeFeedProvider';
import { MoreFeedSnapshot } from '../repository/FeedUtil';
import {
  CommentPageProvider, CommentPageSnapshot, FORUM_OWNER_ID
} from '../repository/CommentPageProvider';
import {
  CATEGORY_ALL, CATEGORY_DOUJIN, CATEGORY_SINGLE, CATEGORY_SHORT,
  CATEGORY_ANOTHER, CATEGORY_HANMAN, CATEGORY_MEIMAN,
  CATEGORY_DOUJIN_COSPLAY, CATEGORY_3D, CATEGORY_ENGLISH_SITE,
  CATEGORY_NAME_MAP, ORDER_BY_LATEST, ORDER_MONTH_RANKING,
  ORDER_WEEK_RANKING, ORDER_DAY_RANKING, ORDER_BY_LIKE,
  ORDER_NAME_MAP, PAGE_SIZE_FAVORITE,
  MORE_FEED_PREFIX, SECTION_SOURCE_LATEST, SECTION_SOURCE_PROMOTE,
} from '../common/Constants';
import { HdsTabs, HdsTabsController, hdsMaterial } from '@kit.UIDesignKit';
import { CommentItemComponent } from '../components/CommentItem';
import { DeviceUtils } from 'common';
import { AccountManager, ActiveCredentials } from '../services/AccountManager';
import { ComicLibrary, CleanupRule } from '../services/ComicLibrary';
import { ComicAlbum, CommentInfo, COMMENT_MODE_ALL, COMMENT_MODE_MANHUA, COMMENT_MODE_CHAT,
  COMMENT_MODE_NAME_MAP } from '../models/ComicAlbum';
import { FEED_HOME_LATEST, FEED_HOME_PROMOTE } from '../models/AlbumFeed';
import { AlbumDao } from '../storage/AlbumDao';
import { JmAlbumCard } from '../components/JmAlbumCard';
import { navPush } from '../common/NavHelper';
import { AlbumDetailParams, SectionMoreParams } from '../common/RouteParams';
import { ProfilePage } from './ProfilePage';

interface OrderItem {
  key: string;
  label: string;
}


// ═══════════════════════════════════════════
// 分类页
// ═══════════════════════════════════════════
@Component
export struct CategoryPage {
  @State albums: AlbumViewModel[] = [];
  // 初值 true：首次安装库为空时，读库这几毫秒也要有加载指示而不是空白
  @State isLoading: boolean = true;
  @State currentPage: number = 1;
  @State hasMore: boolean = true;
  @State currentCategory: string = CATEGORY_ALL;
  @State currentOrder: string = ORDER_BY_LATEST;
  @State searchKeyword: string = '';
  @State loadFailed: boolean = false;
  /** 下拉刷新指示器：用户显式拉取，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 切回分类页时递增，按新的 TTL 重新判断 */
  @StorageProp('feedRefreshTick') @Watch('onFeedRefreshTick') feedRefreshTick: number = 0;
  private apiService: ApiService = ApiService.getInstance();
  private repo: DataRepository = DataRepository.getInstance();
  private cache: CacheManager | null = null;
  /** 本地列表最近一次落库时间，用来判断是否过期 */
  private localUpdatedAt: number = 0;
  /** 当前分类+排序在库里的分页前缀：cat:{分类}:{排序}:p */
  private pagePrefix: string = '';
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 分类 Tab 自己的导航栈 */
  pathStack: NavPathStack = new NavPathStack();
  private isTablet: boolean = (display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels) >= 600;

  // 分类标签数据
  private categories: string[] = [
    CATEGORY_ALL,
    CATEGORY_DOUJIN,
    CATEGORY_SINGLE,
    CATEGORY_SHORT,
    CATEGORY_HANMAN,
    CATEGORY_MEIMAN,
    CATEGORY_ANOTHER,
    CATEGORY_DOUJIN_COSPLAY,
    CATEGORY_3D,
    CATEGORY_ENGLISH_SITE,
  ];

  // 排序选项
  private orders: OrderItem[] = [
    { key: ORDER_BY_LATEST, label: ORDER_NAME_MAP[ORDER_BY_LATEST] ?? '最新' } as OrderItem,
    { key: ORDER_BY_LIKE, label: ORDER_NAME_MAP[ORDER_BY_LIKE] ?? '最多喜欢' } as OrderItem,
    { key: ORDER_MONTH_RANKING, label: ORDER_NAME_MAP[ORDER_MONTH_RANKING] ?? '月排行' } as OrderItem,
    { key: ORDER_WEEK_RANKING, label: ORDER_NAME_MAP[ORDER_WEEK_RANKING] ?? '周排行' } as OrderItem,
    { key: ORDER_DAY_RANKING, label: ORDER_NAME_MAP[ORDER_DAY_RANKING] ?? '日排行' } as OrderItem,
  ];

  async aboutToAppear(): Promise<void> {
    this.cache = await CacheManager.getInstance();
    this.rebuildPagePrefix();
    await this.loadFirstPage();
  }

  private rebuildPagePrefix(): void {
    this.pagePrefix = `cat:${this.currentCategory}:${this.currentOrder}:p`;
  }

  /** 首屏：先读库回放，本地缺失或过期才联网 */
  private async loadFirstPage(): Promise<void> {
    this.loadFailed = false;
    let hasLocal = await this.renderFromStore();
    if (hasLocal && !this.isStale()) {
      this.isLoading = false;
      let pages = await AlbumDao.feedPageNumbers(this.pagePrefix);
      this.currentPage = pages.length > 0 ? pages[pages.length - 1] : 1;
      return;
    }
    if (hasLocal) {
      // 过期：旧分页不再对应这份列表，整批作废后从第一页重拉；
      // 不清 this.albums：旧内容留在屏上，新数据落库后由 renderFromStore 整体替换
      await AlbumDao.clearFeedPrefix(this.pagePrefix);
    }
    this.currentPage = 1;
    await this.loadAlbums();
  }

  /** 本地列表是否过期（间隔与开关都由设置页控制） */
  private isStale(): boolean {
    return Date.now() - this.localUpdatedAt > CacheManager.feedTtlMs();
  }

  onFeedRefreshTick(): void {
    if (this.isLoading) return;
    this.loadFirstPage();
  }

  /** 从库里读出全部分页并渲染 */
  private async renderFromStore(): Promise<boolean> {
    let snapshots = await AlbumDao.loadFeedPages(this.pagePrefix);
    let albums: AlbumViewModel[] = [];
    this.localUpdatedAt = 0;
    for (let snapshot of snapshots) {
      this.localUpdatedAt = Math.max(this.localUpdatedAt, snapshot.updatedAt);
      if (snapshot.sections.length === 0) continue;
      for (let album of snapshot.sections[0].albums) {
        albums.push(AlbumViewModel.fromAlbum(album,
          this.apiService.coverSource(album.id, '_3x4', album.imageName)));
      }
    }
    // 本地这一批读不到内容时不覆盖屏上列表：切分类 / 排序时旧内容要一直留到新数据落库，
    // 否则列表被清空，isLoading 的「无内容才进加载态」判据就会成立
    if (albums.length > 0) {
      this.albums = albums;
    }
    return albums.length > 0;
  }

  async loadAlbums(): Promise<void> {
    // 是否在加载由调用方（loadMore / tryAutoLoad）判断：这里不能再挡，
    // 否则首屏进网络分支时 isLoading 已是 true，会被自己拦死
    let page = this.currentPage;
    let pageKey = `${this.pagePrefix}${page}`;
    // 只有页面上还没有内容（首次启动）才进加载态；换分类 / 排序 / 过期重拉时
    // 已有内容就静默替换，翻页（page > 1）仍显示底部加载条
    this.isLoading = page > 1 || this.albums.length === 0;
    this.loadFailed = false;
    try {
      // repository 内部决定读本地还是联网：本地有就直接返回，没有才下载落库
      let snapshot = await this.repo.get<MoreFeedSnapshot>('categoryFeed',
        pageKey, DataPolicy.LoadIfMissing);
      if (snapshot === null) {
        console.error('[CategoryPage] loadAlbums failed: no data');
        this.loadFailed = true;
        return;
      }
      if (this.cache) {
        this.cache.saveLastCategory(this.currentCategory);
        this.cache.saveLastOrder(this.currentOrder);
      }
      await this.renderFromStore();
      this.hasMore = snapshot.albums.length >= 20;
      // 第一页确认空（这个分类确实没有内容）→ 清屏显空态，
      // 否则「本地读不到不清空」会把上一个分类的列表一直留在屏上
      if (page === 1 && snapshot.albums.length === 0) {
        this.albums = [];
      }
    } catch (err) {
      console.error('loadAlbums error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.isLoading = false;
    }
  }

  async onCategoryChange(category: string): Promise<void> {
    if (this.currentCategory === category) return;
    this.currentCategory = category;
    this.currentPage = 1;
    this.hasMore = true;
    // 不清 albums、不置 isLoading：旧列表留在屏上，新分类落库后整体替换
    this.rebuildPagePrefix();
    await this.loadFirstPage();
  }

  async onOrderChange(order: string): Promise<void> {
    if (this.currentOrder === order) return;
    this.currentOrder = order;
    this.currentPage = 1;
    this.hasMore = true;
    // 同上：排序切换也走替换式，避免整页闪成加载态
    this.rebuildPagePrefix();
    await this.loadFirstPage();
  }

  loadMore(): void {
    if (!this.hasMore || this.isLoading) return;
    this.currentPage++;
    this.loadAlbums();
  }

  /**
   * 下拉刷新：当前分类 / 排序从第一页重拉。
   * 不走 TTL、不看自动刷新开关，这是用户的显式动作。
   * 与首页同款：旧内容留在屏上，落库后再由 renderFromStore 整体替换，
   * 中间不置 isLoading、不清 albums，避免拉取期间整页闪成加载态。
   */
  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      this.isRefreshing = false;
      return;
    }
    this.isPulling = true;
    try {
      // 旧分页不再对应这份列表，整批作废后只重拉第一页
      await AlbumDao.clearFeedPrefix(this.pagePrefix);
      this.repo.clearType('categoryFeed');
      let snapshot = await this.repo.get<MoreFeedSnapshot>('categoryFeed',
        `${this.pagePrefix}1`, DataPolicy.RefreshBlocking);
      if (snapshot === null) {
        ErrorCenter.toast('刷新失败，已保留本地内容');
        return;
      }
      this.currentPage = 1;
      this.hasMore = snapshot.albums.length >= 20;
      await this.renderFromStore();
    } catch (err) {
      console.error('[CategoryPage] pull refresh error:', JSON.stringify(err));
      ErrorCenter.toast('刷新失败，已保留本地内容');
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  buildAvatarUrl(): string {
    let photo = this.apiService.getUserSession().photo;
    if (!photo) return '';
    let domain = this.apiService.getImageDomain();
    return `https://${domain}/media/users/${photo}`;
  }

  onAlbumClick(album: AlbumViewModel): void {
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  // 注：原 onSearch/onLogin/onFavorites 为无调用的死代码（onFavorites 指向不存在的
  // pages/FavoritePage），随 router 迁移一并删除。

  onMoreCategory(): void {
    navPush('SearchPage');
  }

  build() {
    Navigation(this.pathStack) {
      NavDestination() {
        Stack() {
      // ── 漫画列表（全屏滚动） ──
      Column() {
        // ── 漫画列表 (瀑布流) ──
        if (this.albums.length === 0 && this.isLoading) {
          Column() {
            LoadingProgress()
              .width(40)
              .height(40)
              .color($r('app.color.brand'))
            Text('加载中...')
              .fontSize(14)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 12 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.albums.length === 0 && this.loadFailed) {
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
              .onClick(() => this.loadAlbums())
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.albums.length === 0) {
          Column() {
            Text('暂无数据')
              .fontSize(16)
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          Refresh({ refreshing: $$this.isRefreshing }) {
          Scroll() {
            Column() {
              Grid() {
                ForEach(this.albums, (album: AlbumViewModel, index: number) => {
                  GridItem() {
                    this.AlbumCard(album)
                  }
                  .onClick(() => this.onAlbumClick(album))
                })
              }
              .columnsTemplate(this.isTablet ? '1fr 1fr 1fr 1fr' : '1fr 1fr')
              .columnsGap(10)
              .rowsGap(10)
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })

              // 加载更多失败时给出重试入口
              if (this.loadFailed) {
                Row() {
                  Text('加载失败')
                    .fontSize(13)
                    .fontColor($r('app.color.text_tertiary'))
                  Text('重新加载')
                    .fontSize(13)
                    .fontColor($r('app.color.brand'))
                    .margin({ left: 12 })
                }
                .width('100%')
                .height(48)
                .justifyContent(FlexAlign.Center)
                .onClick(() => this.loadAlbums())
              } else if (this.isLoading) {
                Row() {
                  LoadingProgress()
                    .width(20)
                    .height(20)
                    .color($r('app.color.brand'))
                  Text('加载中...')
                    .fontSize(13)
                    .fontColor($r('app.color.text_tertiary'))
                    .margin({ left: 8 })
                }
                .width('100%')
                .height(48)
                .justifyContent(FlexAlign.Center)
              }
            }
            .width('100%')
            // 内容尾部留白：视口撑满全屏（延伸到悬浮 TabBar/导航条背后），由内容垫高避让
            .padding({ bottom: this.bottomSafeHeight + 100 })
          }
          .width('100%')
          .height('100%')
          // 结果只有一行时内容不足一屏，Scroll 会垂直居中，这里显式顶部对齐
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          // 浮层底边在 topSafeHeight + 60 + 约 86（排序行 + 分类行），这里保持与首行的原间距
          .padding({ top: this.topSafeHeight + 184 })
          .onReachEnd(() => this.loadMore())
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

      // ── 浮层：排序 + 分类标签（毛玻璃） ──
      Column() {
        // ── 排序选择器 ──
        Row() {
          ForEach(this.orders, (item: OrderItem) => {
            Text(item.label)
              .fontSize(13)
              .fontColor(this.currentOrder === item.key ? $r('app.color.brand') : $r('app.color.text_secondary'))
              .fontWeight(this.currentOrder === item.key ? FontWeight.Bold : FontWeight.Normal)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(this.currentOrder === item.key ? $r('app.color.brand_bg') : $r('app.color.bg_page'))
              .borderRadius(14)
              .margin({ right: 8 })
              .onClick(() => this.onOrderChange(item.key))
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })

        // ── 分类标签 (横向滚动) ──
        Scroll() {
          Row() {
            ForEach(this.categories, (cat: string) => {
              Text(CATEGORY_NAME_MAP[cat] ?? cat)
                .fontSize(14)
                .fontColor(this.currentCategory === cat ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .backgroundColor(this.currentCategory === cat ? $r('app.color.brand') : $r('app.color.bg_page'))
                .borderRadius(16)
                .margin({ right: 8 })
                .onClick(() => this.onCategoryChange(cat))
            })

            // 查看更多
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(18)
              .fontColor([$r('app.color.text_secondary')])
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .backgroundColor($r('app.color.bg_page'))
              .borderRadius(16)
              .onClick(() => this.onMoreCategory())
          }
          .padding({ left: 16, right: 16, top: 0, bottom: 8 })
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .height(52)
      }
      // 顶边贴齐全局顶部栏底边：顶部栏 = topSafeHeight + 16(上内边距) + 40(按钮) + 4(下内边距) = +60，
      // 原先写 +48 会向上钻进顶部栏 12vp
      .position({ x: 0, y: this.topSafeHeight + 60 })
      .width('100%')
      .padding({ top: 4 })
      .backgroundColor($r('app.color.overlay_bg'))
      .backdropBlur(20)
      .zIndex(10)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_card'))
        }
        .hideTitleBar(true)
      }
      .hideTitleBar(true)
      .mode(NavigationMode.Stack)
      .width('100%')
      .height('100%')
  }

  @Builder
  AlbumCard(album: AlbumViewModel) {
    Column() {
      // 封面图
      Image(album.coverUrl)
        .width('100%')
        .aspectRatio(0.72)
        .objectFit(ImageFit.Cover)
        .borderRadius({ topLeft: 8, topRight: 8 })
        .backgroundColor($r('app.color.bg_secondary'))

      // 信息区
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


/** NavDestination 路由入口：与 TabContent 共用同一 CategoryPage 组件 */
@Builder
export function CategoryPageBuilder() {
  NavDestination() {
    CategoryPage()
  }
  .hideTitleBar(true)
}
