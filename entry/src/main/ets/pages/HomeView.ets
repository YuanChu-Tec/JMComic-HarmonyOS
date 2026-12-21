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
import { HomeFeedSnapshot, MoreFeedProvider } from '../repository/HomeFeedProvider';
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
  SECTION_SOURCE_PROMOTE,
} from '../common/Constants';
import { HdsTabs, HdsTabsController, hdsMaterial } from '@kit.UIDesignKit';
import { CommentItemComponent } from '../components/CommentItem';
import { DeviceUtils } from 'common';
import { AccountManager, ActiveCredentials } from '../services/AccountManager';
import { ComicLibrary, CleanupRule } from '../services/ComicLibrary';
import { ComicAlbum, CommentInfo, COMMENT_MODE_ALL, COMMENT_MODE_MANHUA, COMMENT_MODE_CHAT,
  COMMENT_MODE_NAME_MAP } from '../models/ComicAlbum';
import { FEED_HOME_PROMOTE } from '../models/AlbumFeed';
import { AlbumDao } from '../storage/AlbumDao';
import { CoverInfoView } from '../components/CoverInfoView';
import { navPush } from '../common/NavHelper';
import { AlbumDetailParams, SectionMoreParams } from '../common/RouteParams';


// ═══════════════════════════════════════════
// 首页 — 推荐分区横向滑动
// ═══════════════════════════════════════════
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
  /** 切回首页时递增：先渲染本地，再联网拉最新 */
  @StorageProp('feedRefreshTick') @Watch('onFeedRefreshTick') feedRefreshTick: number = 0;
  private repo: DataRepository = DataRepository.getInstance();
  private apiService: ApiService = ApiService.getInstance();
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  private slidePadding: number = 8;
  /** 本地数据的落库时间，用来判断要不要刷新 */
  private localUpdatedAt: number = 0;
  /** 最新上传分页游标 */
  private nextLatestPage: number = 0;
  private latestHasMore: boolean = true;
  private latestLoadFailed: boolean = false;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;

  async aboutToAppear(): Promise<void> {
    console.info('[HomeView] aboutToAppear');
    await this.loadData();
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

  onFeedRefreshTick(): void {
    if (this.isLoading) return;
    this.loadData();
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

  /** 按页合并最新上传本地数据；返回最新一页的落库时间 */
  private async loadLatestFromStore(): Promise<number> {
    let prefix = MoreFeedProvider.latestPrefix();
    let pages = await AlbumDao.feedPageNumbers(prefix);
    let albums: JmAlbumInfo[] = [];
    let seen = new Set<number>();
    let updatedAt = 0;
    for (let page of pages) {
      let snapshot = await this.repo.get<MoreFeedSnapshot>('moreFeed',
        `${prefix}${page}`, DataPolicy.LocalOnly);
      if (snapshot === null) {
        continue;
      }
      updatedAt = Math.max(updatedAt, snapshot.updatedAt);
      for (let album of snapshot.albums) {
        if (album.id > 0 && !seen.has(album.id)) {
          seen.add(album.id);
          albums.push(album);
        }
      }
    }
    this.latestAlbums = albums;
    this.nextLatestPage = pages.length > 0 ? pages[pages.length - 1] + 1 : 0;
    this.latestHasMore = true;
    this.latestLoadFailed = false;
    return updatedAt;
  }

  /** 从本地专辑库恢复点赞/收藏状态，让首页四角与详情页一致 */
  private async loadCoverStates(): Promise<void> {
    let ids: number[] = [];
    let seen = new Set<number>();
    for (let album of this.latestAlbums) {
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
    if (ids.length === 0) {
      return;
    }
    let dao = await AlbumDao.getInstance();
    let albums = dao.getSummaries(ids);
    let liked = new Set<number>();
    let favorited = new Set<number>();
    for (let album of albums) {
      if (album.liked) {
        liked.add(album.id);
      }
      if (album.isFavorite) {
        favorited.add(album.id);
      }
    }
    this.likedIds = liked;
    this.favoritedIds = favorited;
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

  /** 联网刷新：repository 负责下载并落库，这里只读回渲染 */
  private async refresh(): Promise<void> {
    try {
      let results = await Promise.all([
        this.repo.get<MoreFeedSnapshot>('moreFeed',
          MoreFeedProvider.latestPageKey(0), DataPolicy.RefreshBlocking),
        this.repo.get<HomeFeedSnapshot>('homeFeed',
          FEED_HOME_PROMOTE, DataPolicy.RefreshBlocking)
      ]);
      let latestFirst = results[0];
      if (latestFirst !== null) {
        await this.dropLatestPagesAfterFirst();
      }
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

  /** 首页刷新后，旧的最新后续页不再对应当前第一页 */
  private async dropLatestPagesAfterFirst(): Promise<void> {
    let prefix = MoreFeedProvider.latestPrefix();
    let pages = await AlbumDao.feedPageNumbers(prefix);
    for (let page of pages) {
      if (page > 0) {
        await AlbumDao.clearFeedPrefix(`${prefix}${page}`);
      }
    }
    this.repo.clearType('moreFeed');
  }

  /** 触底加载最新上传下一页 */
  private async loadMoreLatest(): Promise<void> {
    if (this.isLoading || this.latestAlbums.length === 0) {
      return;
    }
    if (this.latestLoadingMore || !this.latestHasMore || this.latestLoadFailed) {
      return;
    }
    this.latestLoadingMore = true;
    let page = this.nextLatestPage;
    try {
      let snapshot = await this.repo.get<MoreFeedSnapshot>('moreFeed',
        MoreFeedProvider.latestPageKey(page), DataPolicy.LoadIfMissing);
      if (snapshot === null || snapshot.albums.length === 0) {
        this.latestHasMore = false;
        return;
      }
      let before = this.latestAlbums.length;
      await this.loadLatestFromStore();
      if (this.latestAlbums.length <= before) {
        this.latestHasMore = false;
      }
      await this.loadCoverStates();
    } catch (err) {
      console.error('[HomeView] latest load more error:', JSON.stringify(err));
      this.latestLoadFailed = true;
    } finally {
      this.latestLoadingMore = false;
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
        this.repo.get<MoreFeedSnapshot>('moreFeed',
          MoreFeedProvider.latestPageKey(0), DataPolicy.RefreshBlocking),
        this.repo.get<HomeFeedSnapshot>('homeFeed',
          FEED_HOME_PROMOTE, DataPolicy.RefreshBlocking)
      ]);
      let latestFirst = results[0];
      let promote = results[1];
      if (latestFirst === null && promote === null) {
        this.showToast('刷新失败，已保留本地内容');
        return;
      }
      if (latestFirst !== null) {
        await this.dropLatestPagesAfterFirst();
      }
      let latestAt = await this.loadLatestFromStore();
      this.applyPromote(promote, latestAt);
      await this.loadCoverStates();
    } catch (err) {
      console.error('[HomeView] pull refresh error:', JSON.stringify(err));
      this.showToast('刷新失败，已保留本地内容');
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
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

  @Builder
  SectionMoreEntry(title: string, feedKey: string, sectionKey: string, source: string) {
    Row({ space: 2 }) {
      Text('更多')
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.text_tertiary')])
    }
    .alignItems(VerticalAlign.Center)
    .onClick(() => this.onSectionMore(title, feedKey, sectionKey, source))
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

  private buildLatestRows(): JmAlbumInfo[][] {
    let rows: JmAlbumInfo[][] = [];
    let row: JmAlbumInfo[] = [];
    for (let album of this.latestAlbums) {
      row.push(album);
      if (row.length === 3) {
        rows.push(row);
        row = [];
      }
    }
    if (row.length > 0) {
      rows.push(row);
    }
    return rows;
  }

  private getWeeklyUpdateTitle(): string {
    let weekdays: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
    return `${weekdays[new Date().getDay()]}连载更新`;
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

  private async onLikeClick(album: JmAlbumInfo): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin('请先登录后再点赞');
      return;
    }
    if (this.likedIds.has(album.id)) {
      this.showToast('已经点赞过了');
      return;
    }
    try {
      let resp = await this.apiService.addLike({ 'id': album.id.toString() });
      if (resp.code !== 200) {
        this.showToast(resp.message || '点赞失败，请重试');
        return;
      }
      let next = new Set<number>(this.likedIds);
      next.add(album.id);
      this.likedIds = next;
      this.showToast('点赞成功');
    } catch (err) {
      ErrorCenter.report(err, '点赞失败，请重试');
    }
  }

  private async onFavoriteClick(album: JmAlbumInfo): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin('请先登录后再收藏');
      return;
    }
    try {
      let result = await this.apiService.addFavorite(album.id.toString());
      if (!ApiService.isFavoriteActionOk(result)) {
        this.showToast(result?.msg || '收藏操作失败，请重试');
        return;
      }
      let next = new Set<number>(this.favoritedIds);
      if (next.has(album.id)) {
        next.delete(album.id);
        await AlbumDao.setFavorite(album.id, false);
        this.showToast('已取消收藏');
      } else {
        next.add(album.id);
        await AlbumDao.setFavorite(album.id, true);
        this.showToast('已收藏');
      }
      this.favoritedIds = next;
    } catch (err) {
      ErrorCenter.report(err, '收藏操作失败，请重试');
    }
  }

  @Builder
  HomeCardOverlay(album: JmAlbumInfo, showUpdate: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (showUpdate && this.isRecentUpdate(album)) {
        Text('更新')
          .fontSize(10)
          .fontColor($r('app.color.text_on_accent'))
          .backgroundColor($r('app.color.cover_update_bg'))
          .borderRadius(2)
          .padding({ left: 2, right: 2, top: 1, bottom: 1 })
          .margin({ left: 8, top: 8 })
      }

      Stack({ alignContent: Alignment.TopEnd }) {
        Text(album.category)
          .fontSize(10)
          .fontColor($r('app.color.text_on_accent'))
          .backgroundColor($r('app.color.cover_category_bg'))
          .borderRadius(2)
          .padding({ left: 2, right: 2, top: 1, bottom: 1 })
          .margin({ right: 8, top: 8 })
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)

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
      .padding({ left: 8, right: 8, top: 8, bottom: 8 })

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
  LatestGrid() {
    Column({ space: 8 }) {
      Text('最新上架')
        .fontSize(16)
        .fontWeight(FontWeight.Normal)
        .lineHeight(24)
        .fontColor($r('app.color.text_primary'))
        .width('100%')

      ForEach(this.buildLatestRows(), (row: JmAlbumInfo[], rowIndex: number) => {
        Row({ space: 8 }) {
          ForEach(row, (album: JmAlbumInfo) => {
            Column() {
              CoverInfoView({
                src: this.apiService.coverSource(album.id, '_3x4', album.image),
                imageAlt: `${album.id}`,
                viewWidth: this.getGridCardWidth(),
                viewHeight: this.getCoverHeight(),
                title: album.name,
                author: this.getAuthorText(album),
                onCoverClick: () => this.onAlbumClick(album),
                coverOverlay: () => {
                  this.HomeCardOverlay(album, false)
                }
              })
            }
            .width(this.getGridCardWidth())
            .alignItems(HorizontalAlign.Start)
          }, (album: JmAlbumInfo) => `${album.id}`)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }, (row: JmAlbumInfo[], rowIndex: number) => `${rowIndex}`)

      if (this.latestLoadingMore) {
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
        .padding({ top: 4, bottom: 4 })
      }
    }
    .width('100%')
    .padding(8)
    .backgroundColor($r('app.color.bg_card'))
    .margin({ top: 12 })
  }

  @Builder
  BannerCapsule(icon: Resource, label: string, tint: ResourceColor) {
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

  @Builder
  BannerCapsules() {
    Column() {
      Row() {
        Row() {
          this.BannerCapsule($r('app.media.banner_latest_send'), '最新', $r('app.color.banner_orange_500'))
          this.BannerCapsule($r('app.media.banner_hot_whatshot'), '热门榜', $r('app.color.banner_red_500'))
          this.BannerCapsule($r('app.media.banner_hanman_aod'), '韩漫', $r('app.color.banner_indigo_500'))
          this.BannerCapsule($r('app.media.banner_single_import_contacts'), '单本', $r('app.color.banner_teal_500'))
          this.BannerCapsule($r('app.media.banner_novel_auto_stories'), '小説', $r('app.color.banner_orange_600'))
          this.BannerCapsule($r('app.media.banner_game_videogame_asset'), '小游戏', $r('app.color.banner_blue_500'))
          this.BannerCapsule($r('app.media.banner_movie_videocam'), '小电影', $r('app.color.banner_neutral_500'))
          Column() {
            Image($r('app.media.banner_sponsor_coin'))
              .width(24)
              .height(24)
            Text('赞助')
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
        List() {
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
              Text('加载中...')
                .fontSize(14)
                .fontColor($r('app.color.text_tertiary'))
                .margin({ top: 12 })
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else if (this.loadFailed && this.sections.length === 0 && this.latestAlbums.length === 0) {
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
                .onClick(() => this.loadData())
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else if (this.sections.length === 0 && this.latestAlbums.length === 0) {
            Column() {
              Text('暂无数据')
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

            // ── 官方 latestList：三列网格，位于 mainList 之后 ──
            if (this.latestAlbums.length > 0) {
              this.LatestGrid()
            }
          }
        }
        .width('100%')
        }
      }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .backgroundColor($r('app.color.bg_page'))
        .onReachEnd(() => {
          this.loadMoreLatest();
        })
        }
        .onRefreshing(() => {
          this.pullRefresh();
        })
        .width('100%')
        .height('100%')
    }
  }

