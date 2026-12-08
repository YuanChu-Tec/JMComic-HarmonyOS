import { common } from '@kit.AbilityKit';
import { curves } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { ApiService } from '../network/ApiService';
import { DownloadService, ChapterDownloadInfo } from '../network/DownloadService';
import { CacheManager } from '../common/CacheManager';
import { PhotoViewModel, AlbumViewModel } from '../models/Album';
import { ComicAlbum, detailFromAlbum } from '../models/ComicAlbum';
import { AlbumDao } from '../storage/AlbumDao';
import { JmAlbumDetail, JmPhotoInfo, JmTagInfo, JmRelatedWork,
  JmAlbumSeries, CategoryBean, FavoriteAlbumItem, FavoriteFolderItem,
} from '../models/dto/ApiDto';
import { navPush, navPop, navReplace } from '../common/NavHelper';
import { AlbumDetailParams, ImageViewerParams, SearchPageParams, CommentPageParams } from '../common/RouteParams';
import { HAIRLINE_BORDER } from '../common/UiEffects';
import { FavoriteFolderDialog, loadLatestFavoriteFolders, normalizeFavoriteFolders } from '../common/FavoriteFolderDialog';
import { PAGE_SIZE_FAVORITE } from '../common/Constants';
import { DataRepository, DataPolicy } from '../repository/DataRepository';
import { AlbumDetailSnapshot } from '../repository/AlbumDetailProvider';

interface SeriesItem {
  id: number;
  name: string;
}

interface ChapterRouteInfo {
  photoId: string;
  photoName: string;
}

@Component
struct AlbumDetailPage {
  @State album: JmAlbumDetail | null = null;
  @State chapters: PhotoViewModel[] = [];
  @State isLoading: boolean = true;
  @State albumName: string = '详情';
  @State isChapterExpanded: boolean = false;
  @State isFavorited: boolean = false;
  @State favLoading: boolean = false;
  @State refreshTrigger: number = 0;
  /** 下拉刷新指示器：用户显式拉取，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  @StorageProp('isLoggedIn') isLoggedIn: boolean = false;
  @State hasRead: boolean = false;
  /** 首次使用下载功能时的引导半模态 */
  @State showDownloadGuideSheet: boolean = false;
  /** 收藏夹选择弹窗控制器（NavDestination 页必须可空并在回调中创建） */
  private favFolderDialog: CustomDialogController | null = null;
  // 智感握姿按钮落位（Index 全局策略层唯一写入：0=右下默认位，2=左下），本页只读消费
  @StorageProp('gripBtnPos') @Watch('onGripPosChanged') gripBtnPos: number = 0;
  /** 是否在详情页显示智感握姿悬浮胶囊（由设置页控制，默认开启） */
  @State showGripCapsule: boolean = true;
  /** 胶囊当前停靠侧：0=右侧，2=左侧（握姿变化时同步更新；手动拖拽仅临时覆盖） */
  @State capsuleSide: number = 0;
  /** 胶囊是否处于贴边收起态（32vp 圆形，静默持久化） */
  @State isCapsuleCollapsed: boolean = false;
  /** 胶囊中心距底安全区偏移（vp，静默持久化，默认 317） */
  @State capsuleCenterFromBottom: number = 317;
  /** 全屏承载层尺寸，用于拖拽边界约束与左右吸附 */
  @State containerW: number = 0;
  @State containerH: number = 0;
  /** 是否处于长按拖拽态 */
  @State isDraggingCapsule: boolean = false;
  /** 拖拽越过边缘阈值、松手将收起的视觉预览态 */
  @State willCollapseOnDrop: boolean = false;
  @State dragX: number = 0;
  @State dragY: number = 0;
  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private hasPannedCapsule: boolean = false;
  private readonly capsuleExpandedW: number = 60;
  private readonly capsuleExpandedH: number = 170;
  private readonly capsuleCollapsedSize: number = 32;
  private lastReadChapterId: string = '';
  private albumId: number = 0;
  private apiService: ApiService = ApiService.getInstance();
  private repo: DataRepository = DataRepository.getInstance();
  private cacheManager: CacheManager | null = null;
  private favCheckedId: number = -1; // 已经做过二次校验的 albumId，避免重复请求
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;

  // NavDestination 标准入口：参数与数据加载移入 onReady（原 router.getParams 时代在 aboutToAppear）
  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    let params = ctx.pathInfo.param as AlbumDetailParams | null;
    if (params) {
      this.albumId = params.albumId;
      this.albumName = params.albumName || '详情';
    }
    this.cacheManager = await CacheManager.getInstance();
    this.showGripCapsule = this.cacheManager.isDetailGripCapsuleEnabled();
    this.isCapsuleCollapsed = this.cacheManager.isDetailGripCapsuleCollapsed();
    this.capsuleCenterFromBottom = this.cacheManager.getDetailGripCapsuleCenterY(317);
    this.capsuleSide = this.gripBtnPos;
    this.loadDetail();
  }

  // 每次页面显示（含子页 pop 返回）时重新校验收藏/已读状态，经 .onShown 绑定
  onPageShow(): void {
    if (this.cacheManager) {
      this.showGripCapsule = this.cacheManager.isDetailGripCapsuleEnabled();
    }
    // 每次页面显示时重新校验收藏状态和已读状态
    if (this.isLoggedIn && this.album) {
      this.verifyFavorited();
    }
    if (this.chapters.length > 0) {
      this.loadReadStatus();
    }
  }

  /** 详情页渲染的实体 → DTO + 章节视图模型（唯一渲染入口，网络响应不直接进页面） */
  private renderAlbum(album: ComicAlbum): void {
    this.album = detailFromAlbum(album);
    let chapters: PhotoViewModel[] = [];
    if (album.chapters.length > 0) {
      for (let chapter of album.chapters) {
        let vm = new PhotoViewModel();
        vm.id = chapter.id;
        vm.photoId = chapter.photoId;
        vm.name = chapter.title;
        vm.index = chapter.sort;
        vm.scrambleId = 0;
        chapters.push(vm);
      }
    } else {
      // 单本漫画：无 chapters，用 albumId 作为唯一章节
      let vm = new PhotoViewModel();
      vm.id = album.id;
      vm.photoId = album.id.toString();
      vm.name = '第1话';
      vm.index = 1;
      vm.scrambleId = 0;
      chapters.push(vm);
    }
    this.chapters = chapters;
    this.albumName = album.title;
    this.isFavorited = album.isFavorite;
    // 检查已读章节
    this.loadReadStatus();
    // 已登录时，用收藏列表做二次确认（详情API的is_favorite不可靠）
    if (this.isLoggedIn && !this.isFavorited) {
      this.verifyFavorited();
    }
  }

  async loadDetail(force: boolean = false): Promise<void> {
    let key = `album:${this.albumId}`;
    try {
      // 1. 本地优先：有章节目录就先渲染，过期才刷新
      let local = await this.repo.get<AlbumDetailSnapshot>('albumDetail', key, DataPolicy.LocalOnly);
      let album = local !== null ? local.album : null;
      let hasLocal = album !== null && album.chapters.length > 0;
      if (album !== null) {
        this.renderAlbum(album);
      }
      this.isLoading = album === null;
      // fetchedAt === 0 表示统计与关联推荐从未拉过（清过缓存 / 老版本升级），
      // 此时本地必然没有 related，补一次联网，不等 TTL 到期
      let relatedMissing = album !== null && album.fetchedAt === 0;
      if (!force && hasLocal && album !== null && !relatedMissing
        && Date.now() - album.updatedAt <= CacheManager.feedTtlMs()) {
        return;
      }
      // 2. 需要刷新：repository 负责下载并落库，这里只读回渲染
      let snap = await this.repo.get<AlbumDetailSnapshot>('albumDetail', key, DataPolicy.RefreshBlocking);
      if (snap !== null) {
        this.renderAlbum(snap.album);
      }
    } catch (err) {
      console.error('loadDetail error:', JSON.stringify(err));
    } finally {
      this.isLoading = false;
    }
  }

  /**
   * 下拉刷新：跳过 TTL 直接重拉详情，并让收藏态重新做一次二次校验。
   * 详情不整页清空，旧内容留在屏幕上直到新数据落库后替换。
   */
  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      this.isRefreshing = false;
      return;
    }
    this.isPulling = true;
    try {
      this.favCheckedId = -1;
      await this.loadDetail(true);
    } catch (err) {
      console.error('[AlbumDetailPage] pull refresh error:', JSON.stringify(err));
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  /**
   * 检查已读章节
   */
  loadReadStatus(): void {
    if (!this.cacheManager) return;
    let anyRead = false;
    for (let ch of this.chapters) {
      ch.isRead = this.cacheManager.isChapterRead(this.albumId, ch.photoId);
      if (ch.isRead) anyRead = true;
    }
    this.hasRead = anyRead;
    this.lastReadChapterId = this.cacheManager.getLastReadChapterId(this.albumId) || '';
    this.chapters = [...this.chapters];
    this.refreshTrigger++;
  }

  /**
   * 二次校验收藏状态：跳过详情API不可靠的 is_favorite 字段，
   * 逐页扫描收藏列表确认当前漫画是否已收藏。
   * 只查第一页会在收藏超过一页时把已收藏误判为未收藏并写回脏值，这里扫完为止。
   */
  async verifyFavorited(): Promise<void> {
    if (this.favCheckedId === this.albumId) return;
    this.favCheckedId = this.albumId;
    try {
      const MAX_VERIFY_PAGES = 50;
      let page = 1;
      let reachedEnd = false;
      while (!reachedEnd && page <= MAX_VERIFY_PAGES) {
        let resp = await this.apiService.getFavorites(page, '0');
        if (resp.code !== 200 || !resp.data) {
          return;
        }
        if (page === 1) {
          let username = this.apiService.getUserSession().username;
          if (username && resp.data.folder_list) {
            let cache = await CacheManager.getInstance();
            cache.saveFavoriteFolders(username, normalizeFavoriteFolders(resp.data.folder_list));
          }
        }
        if (!resp.data.list || resp.data.list.length === 0) {
          break;
        }
        let found = resp.data.list.some((item: FavoriteAlbumItem) => {
          return String(item.id) === String(this.albumId);
        });
        if (found) {
          if (!this.isFavorited) {
            this.isFavorited = true;
            // 校验结果写回库，避免下次读库时被旧值覆盖
            await AlbumDao.setFavorite(this.albumId, true);
          }
          return;
        }
        // 末页判定：total 明确时按总数，否则以「本页不满一页」兜底
        let total = resp.data.total;
        if (total > 0 && page * PAGE_SIZE_FAVORITE >= total) {
          reachedEnd = true;
        } else if (resp.data.list.length < PAGE_SIZE_FAVORITE) {
          reachedEnd = true;
        } else {
          page++;
        }
      }
      // 扫完全部页都没找到 → 确认未收藏，写回库
      if (this.isFavorited) {
        this.isFavorited = false;
        await AlbumDao.setFavorite(this.albumId, false);
      }
    } catch (err) {
      console.error('[AlbumDetailPage] verifyFavorited error:', JSON.stringify(err));
    }
  }

  onChapterClick(photo: PhotoViewModel): void {
    let chapters: ChapterRouteInfo[] = this.chapters.map((ch) => {
      return { photoId: ch.photoId, photoName: ch.name } as ChapterRouteInfo;
    });
    let currentIndex = this.chapters.findIndex(ch => ch.photoId === photo.photoId);
    navPush('ImageViewerPage', {
      photoId: photo.photoId,
      photoName: photo.name,
      scrambleId: photo.scrambleId,
      albumId: this.albumId,
      albumName: this.albumName,
      chaptersStr: JSON.stringify(chapters),
      currentChapterIndex: currentIndex >= 0 ? currentIndex : 0
    } as ImageViewerParams);
  }

  async onToggleFavorite(): Promise<void> {
    if (this.favLoading) return;
    if (!this.apiService.isLoggedIn()) {
      this.showToast('请先登录后再收藏');
      return;
    }
    let cache = await CacheManager.getInstance();
    if (!cache.isFavoriteSelectFolderEnabled()) {
      if (this.isFavorited) {
        await this.executeCancelFavorite();
      } else {
        await this.executeFavoriteToFolder('0', '默认收藏夹', false);
      }
      return;
    }

    this.favLoading = true;
    let folders: FavoriteFolderItem[] = [];
    try {
      folders = await loadLatestFavoriteFolders(this.apiService, cache);
    } finally {
      this.favLoading = false;
    }

    this.favFolderDialog = new CustomDialogController({
      builder: FavoriteFolderDialog({
        folders: folders,
        mode: 'collect',
        alreadyFavorited: this.isFavorited,
        onConfirm: (folderId: string, folderName: string) => {
          if (this.isFavorited) {
            this.executeMoveFavoriteOnly(folderId, folderName);
          } else {
            this.executeFavoriteToFolder(folderId, folderName, true);
          }
        },
        onRemoveFavorite: () => {
          this.executeCancelFavorite();
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.favFolderDialog.open();
  }

  /** 下载时自动收藏：遵循用户「收藏方式」设置，已收藏时不重复触发 */
  private async handleAutoFavoriteOnDownload(cache: CacheManager, onDone: () => void): Promise<void> {
    if (!cache.isAutoFavoriteOnDownloadEnabled() || !this.apiService.isLoggedIn() ||
      this.isFavorited || this.favLoading) {
      onDone();
      return;
    }
    if (!cache.isFavoriteSelectFolderEnabled()) {
      await this.executeFavoriteToFolder('0', '默认收藏夹', false);
      onDone();
      return;
    }
    this.favLoading = true;
    let folders: FavoriteFolderItem[] = [];
    try {
      folders = await loadLatestFavoriteFolders(this.apiService, cache);
    } finally {
      this.favLoading = false;
    }
    this.favFolderDialog = new CustomDialogController({
      builder: FavoriteFolderDialog({
        folders: folders,
        mode: 'collect',
        alreadyFavorited: false,
        onConfirm: async (folderId: string, folderName: string) => {
          await this.executeFavoriteToFolder(folderId, folderName, true);
          onDone();
        }
      }),
      autoCancel: true,
      cancel: () => {
        onDone();
      },
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.favFolderDialog.open();
  }

  /** 取消收藏 */
  private async executeCancelFavorite(): Promise<void> {
    if (this.favLoading) return;
    this.favLoading = true;
    try {
      let result = await this.apiService.toggleFavorite(this.albumId.toString());
      if (result.status === 'ok') {
        this.isFavorited = false;
        await AlbumDao.setFavorite(this.albumId, false);
        await AlbumDao.clearFeedPrefix('fav:');
        let tick: number = AppStorage.get<number>('feedRefreshTick') ?? 0;
        AppStorage.setOrCreate('feedRefreshTick', tick + 1);
        this.showToast('已取消收藏');
      } else {
        this.showToast('收藏操作失败，请重试');
      }
    } catch (err) {
      console.error('[AlbumDetailPage] toggleFavorite error:', JSON.stringify(err));
      this.showToast('收藏操作失败，请重试');
    } finally {
      this.favLoading = false;
    }
  }

  /** 已收藏状态直接移动到指定收藏夹 */
  private async executeMoveFavoriteOnly(folderId: string, folderName: string): Promise<void> {
    if (this.favLoading) return;
    this.favLoading = true;
    try {
      let moveRes = await this.apiService.moveFavoriteToFolder(this.albumId.toString(), folderId);
      if (moveRes.status && moveRes.status !== 'ok') {
        this.showToast(moveRes.msg || '移动收藏夹失败');
        return;
      }
      await AlbumDao.clearFeedPrefix('fav:');
      let tick: number = AppStorage.get<number>('feedRefreshTick') ?? 0;
      AppStorage.setOrCreate('feedRefreshTick', tick + 1);
      this.showToast(folderId === '0' ? '已移动至「默认收藏夹」' : `已移动至「${folderName}」`);
    } catch (err) {
      console.error('[AlbumDetailPage] moveFavoriteToFolder error:', JSON.stringify(err));
      this.showToast('移动收藏夹失败，请重试');
    } finally {
      this.favLoading = false;
    }
  }

  /** 执行收藏并（可选）移动到指定收藏夹 */
  private async executeFavoriteToFolder(
    folderId: string,
    folderName: string,
    showFolderInToast: boolean
  ): Promise<void> {
    if (this.favLoading) return;
    this.favLoading = true;
    try {
      let result = await this.apiService.toggleFavorite(this.albumId.toString());
      if (result.status !== 'ok') {
        this.showToast('收藏操作失败，请重试');
        return;
      }
      this.isFavorited = true;
      let moveFailed = false;
      if (folderId !== '0') {
        try {
          let moveRes = await this.apiService.moveFavoriteToFolder(this.albumId.toString(), folderId);
          if (moveRes.status && moveRes.status !== 'ok') {
            moveFailed = true;
          }
        } catch (moveErr) {
          console.warn('[AlbumDetailPage] moveFavoriteToFolder failed:', JSON.stringify(moveErr));
          moveFailed = true;
        }
      }
      // 收藏态写回库（详情页读库渲染，内存改了库不改会被旧值覆盖）
      await AlbumDao.setFavorite(this.albumId, true);
      // 收藏列表的本地分页随之作废，下次进入重新联网
      await AlbumDao.clearFeedPrefix('fav:');
      let tick: number = AppStorage.get<number>('feedRefreshTick') ?? 0;
      AppStorage.setOrCreate('feedRefreshTick', tick + 1);
      if (moveFailed) {
        this.showToast(`已加入默认收藏夹，移动到「${folderName}」失败`);
      } else if (showFolderInToast && folderId !== '0') {
        this.showToast(`已收藏至「${folderName}」`);
      } else {
        this.showToast('已加入收藏');
      }
    } catch (err) {
      console.error('[AlbumDetailPage] toggleFavorite error:', JSON.stringify(err));
      this.showToast('收藏操作失败，请重试');
    } finally {
      this.favLoading = false;
    }
  }

  /** 阅读入口：优先续读上次章节（内容区「开始阅读」按钮与握姿胶囊共用） */
  private readCurrentChapter(): void {
    if (this.chapters.length === 0) return;
    if (this.hasRead && this.lastReadChapterId) {
      let idx = this.chapters.findIndex(ch => ch.photoId === this.lastReadChapterId);
      this.onChapterClick(this.chapters[idx >= 0 ? idx : 0]);
    } else {
      this.onChapterClick(this.chapters[0]);
    }
  }

  onBack(): void {
    navPop();
  }

  /** Toast 统一走 UIContext 形态（开发规范 §5.5，禁模块级 promptAction 直呼） */
  private showToast(message: string, duration: number = 2000): void {
    this.getUIContext().getPromptAction().showToast({ message: message, duration: duration });
  }

  parseAuthorList(author: string | string[]): string[] {
    if (Array.isArray(author)) {
      return author;
    }
    return author ? [author] : [];
  }

  /** 加入下载队列：整本所有章节；首次使用时弹引导说明「后台下载 + 手动导出保存」流程 */
  async onDownload(): Promise<void> {
    if (this.chapters.length === 0) {
      this.showToast('暂无章节可下载');
      return;
    }
    try {
      let svc = await DownloadService.getInstance();
      let chapterList: ChapterDownloadInfo[] = this.chapters.map((ch): ChapterDownloadInfo => {
        return { photoId: ch.photoId, photoName: ch.name, scrambleId: ch.scrambleId } as ChapterDownloadInfo;
      });
      let added = svc.addAlbumTasks(this.albumId, this.albumName, chapterList);
      if (added === 0) {
        this.showToast('全部章节已在下载队列中', 2500);
      } else {
        this.showToast(`已加入 ${added} 个章节到下载队列`, 2500);
      }

      let cache = await CacheManager.getInstance();
      let proceedAfterDownload = (): void => {
        if (!cache.getDownloadGuideShown()) {
          cache.setDownloadGuideShown();
          this.showDownloadGuideSheet = true;
          return;
        }
        navPush('DownloadPage');
      };
      if (added > 0) {
        await this.handleAutoFavoriteOnDownload(cache, proceedAfterDownload);
      } else {
        proceedAfterDownload();
      }
    } catch (e) {
      console.error('[AlbumDetailPage] download error:', JSON.stringify(e));
      this.showToast('加入下载队列失败');
    }
  }

  onShare(): void {
    let shareText = `JM${this.albumId} ${this.albumName} - 来自 JMComic`;
    try {
      let context = getContext() as common.UIAbilityContext;
      let data = new systemShare.SharedData({
        utd: utd.UniformDataType.PLAIN_TEXT,
        content: shareText
      });
      let controller = new systemShare.ShareController(data);
      controller.show(context, {});
      console.info('[AlbumDetailPage] share sheet shown');
    } catch (e) {
      console.error('[AlbumDetailPage] share error:', JSON.stringify(e));
      this.shareFallback(shareText);
    }
  }

  private shareFallback(text: string): void {
    try {
      let data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      let pb = pasteboard.getSystemPasteboard();
      pb.setData(data);
      this.showToast('已复制到剪贴板', 2500);
    } catch (e) {
      console.error('[AlbumDetailPage] shareFallback error:', JSON.stringify(e));
      this.showToast('分享失败');
    }
  }

  formatAuthor(author: string | string[]): string {
    if (Array.isArray(author)) {
      return author.join(', ');
    }
    return author || '';
  }

  /** 首次下载引导行 */
  @Builder
  GuideRow(text: string) {
    Row() {
      Circle()
        .width(5)
        .height(5)
        .fill($r('app.color.brand'))
        .margin({ top: 9 })

      Text(text)
        .fontSize(14)
        .fontColor($r('app.color.text_secondary'))
        .lineHeight(22)
        .margin({ left: 10 })
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ bottom: 10 })
  }

  /** 首次下载引导半模态：说明「后台下载 + 手动到下载管理页导出保存」流程 */
  @Builder
  DownloadGuideSheetBuilder() {
    Column() {
      Text('下载说明')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))

      Column() {
        this.GuideRow('章节已加入后台下载队列，可继续浏览其他漫画，进度在通知栏与下载管理页展示')
        this.GuideRow('全部章节下载完成后会收到系统通知提醒')
        this.GuideRow('保存压缩包需到「下载管理」页点击「导出压缩包」，自行选择保存位置（导出不会自动进行）')
      }
      .width('100%')
      .margin({ top: 14 })
      .alignItems(HorizontalAlign.Start)

      Row() {
        Button('知道了')
          .height(40)
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
          .backgroundColor($r('app.color.bg_secondary'))
          .borderRadius(20)
          .padding({ left: 20, right: 20 })
          .onClick(() => {
            this.showDownloadGuideSheet = false;
          })

        Button('前往下载管理页')
          .height(40)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_on_accent'))
          .backgroundColor($r('app.color.brand'))
          .borderRadius(20)
          .padding({ left: 20, right: 20 })
          .margin({ left: 12 })
          .onClick(() => {
            this.showDownloadGuideSheet = false;
            navPush('DownloadPage');
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .margin({ top: 20 })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 24, bottom: 24 + this.bottomSafeHeight })
    .alignItems(HorizontalAlign.Start)
  }

  /** 握持姿态切换：展开态与收起态均自动换边，收起态保持收起不自动展开 */
  private onGripPosChanged(): void {
    if (this.isDraggingCapsule) return;
    if (this.capsuleSide === this.gripBtnPos) return;
    this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
      this.capsuleSide = this.gripBtnPos;
    });
  }

  private getCapsuleWidth(): number {
    return this.isCapsuleCollapsed ? this.capsuleCollapsedSize : this.capsuleExpandedW;
  }

  private getCapsuleHeight(): number {
    return this.isCapsuleCollapsed ? this.capsuleCollapsedSize : this.capsuleExpandedH;
  }

  private getCapsuleDockMargin(): number {
    return this.isCapsuleCollapsed ? 6 : 12;
  }

  private getCapsuleDockX(): number {
    let w = this.getCapsuleWidth();
    let margin = this.getCapsuleDockMargin();
    return this.capsuleSide === 0 ? Math.max(0, this.containerW - w - margin) : margin;
  }

  private clampCapsuleY(rawY: number, height: number): number {
    let topLimit = this.topSafeHeight + 56;
    let bottomLimit = this.bottomSafeHeight + 24;
    let maxY = Math.max(topLimit, this.containerH - bottomLimit - height);
    return Math.max(topLimit, Math.min(maxY, rawY));
  }

  private getCapsuleCurrentX(): number {
    return this.isDraggingCapsule ? this.dragX : this.getCapsuleDockX();
  }

  private getCapsuleCurrentY(): number {
    if (this.isDraggingCapsule) {
      return this.dragY;
    }
    let h = this.getCapsuleHeight();
    let rawY = this.containerH - this.bottomSafeHeight - this.capsuleCenterFromBottom - h / 2;
    return this.clampCapsuleY(rawY, h);
  }

  private beginCapsuleDrag(): void {
    this.dragStartX = this.getCapsuleDockX();
    this.dragStartY = this.getCapsuleCurrentY();
    this.dragX = this.dragStartX;
    this.dragY = this.dragStartY;
    this.hasPannedCapsule = false;
    this.willCollapseOnDrop = false;
    this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseOut }, () => {
      this.isDraggingCapsule = true;
    });
  }

  private updateCapsuleDrag(offsetX: number, offsetY: number): void {
    let w = this.getCapsuleWidth();
    let h = this.getCapsuleHeight();
    let nextX = this.dragStartX + offsetX;
    let nextY = this.dragStartY + offsetY;
    this.dragX = Math.max(-36, Math.min(this.containerW - w + 36, nextX));
    this.dragY = this.clampCapsuleY(nextY, h);
    this.willCollapseOnDrop = !this.isCapsuleCollapsed &&
      (this.dragX < -14 || this.dragX > this.containerW - w + 14);
  }

  private finishCapsuleDrag(): void {
    if (!this.isDraggingCapsule) return;
    if (!this.hasPannedCapsule) {
      this.getUIContext().animateTo({ duration: 180, curve: curves.springMotion() }, () => {
        this.isDraggingCapsule = false;
        this.willCollapseOnDrop = false;
      });
      return;
    }
    let w = this.getCapsuleWidth();
    let h = this.getCapsuleHeight();
    let centerX = this.dragX + w / 2;
    let targetSide = centerX < this.containerW / 2 ? 2 : 0;
    let shouldCollapse = this.isCapsuleCollapsed ||
      (targetSide === 2 && this.dragX < -14) ||
      (targetSide === 0 && this.dragX > this.containerW - w + 14);
    let newCenterFromBottom = this.containerH - this.bottomSafeHeight - (this.dragY + h / 2);
    this.hasPannedCapsule = false;
    this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
      this.isDraggingCapsule = false;
      this.willCollapseOnDrop = false;
      this.capsuleSide = targetSide;
      this.isCapsuleCollapsed = shouldCollapse;
      this.capsuleCenterFromBottom = newCenterFromBottom;
    });
    this.cacheManager?.setDetailGripCapsuleCollapsed(shouldCollapse);
    this.cacheManager?.setDetailGripCapsuleCenterY(newCenterFromBottom);
  }

  private expandCapsule(): void {
    if (this.isDraggingCapsule) return;
    this.getUIContext().animateTo({ duration: 320, curve: curves.springMotion() }, () => {
      this.isCapsuleCollapsed = false;
    });
    this.cacheManager?.setDetailGripCapsuleCollapsed(false);
  }

  @Builder
  statItem(symbol: Resource, text: string, hasRightMargin: boolean = true) {
    Row({ space: 4 }) {
      SymbolGlyph(symbol)
        .fontSize(13)
        .fontColor([$r('app.color.text_tertiary')])
      Text(text)
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
    }
    .alignItems(VerticalAlign.Center)
    .margin({ right: hasRightMargin ? 16 : 0 })
  }

  /**
   * 智感握姿侧边胶囊：支持长按拖拽移动、松手左右自动吸附、拖至边缘收起为 32vp 圆形。
   * 握姿变化时展开态与收起态均自动换边；手动拖拽换边为临时落位，折叠态与纵向位置静默持久化。
   */
  @Builder
  gripCapsule() {
    Column() {
      if (this.isCapsuleCollapsed) {
        Stack() {
          SymbolGlyph(this.capsuleSide === 2 ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_left'))
            .fontSize(16)
            .fontColor([$r('app.color.text_primary')])
        }
        .width(this.capsuleCollapsedSize)
        .height(this.capsuleCollapsedSize)
        .borderRadius(this.capsuleCollapsedSize / 2)
        .backgroundBlurStyle(BlurStyle.Thin)
        .backgroundColor($r('app.color.overlay_bg_thin'))
        .linearGradient({
          angle: 180,
          colors: [['#14FFFFFF', 0], ['#00FFFFFF', 0.4]]
        })
        .border(HAIRLINE_BORDER)
        .responseRegion({ x: -6, y: -6, width: 44, height: 44 })
        .onClick(() => this.expandCapsule())
      } else {
        Column({ space: 4 }) {
          Row() {
            SymbolGlyph(this.isFavorited ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'))
              .fontSize(22)
              .fontColor([this.isFavorited ? $r('app.color.brand') : $r('app.color.text_primary')])
          }
          .width(56)
          .height(48)
          .justifyContent(FlexAlign.Center)
          .opacity(this.favLoading ? 0.5 : 1)
          .onClick(() => this.onToggleFavorite())

          Divider()
            .strokeWidth(0.5)
            .width(28)
            .color($r('sys.color.comp_divider'))

          Row() {
            SymbolGlyph($r('sys.symbol.download'))
              .fontSize(22)
              .fontColor([$r('app.color.text_primary')])
          }
          .width(56)
          .height(48)
          .justifyContent(FlexAlign.Center)
          .onClick(() => this.onDownload())

          Divider()
            .strokeWidth(0.5)
            .width(28)
            .color($r('sys.color.comp_divider'))

          Row() {
            SymbolGlyph($r('sys.symbol.book_badge_play'))
              .fontSize(22)
              .fontColor([$r('app.color.brand')])
          }
          .width(56)
          .height(48)
          .justifyContent(FlexAlign.Center)
          .onClick(() => this.readCurrentChapter())
        }
        .alignItems(HorizontalAlign.Center)
        .padding({ top: 4, bottom: 4 })
        .width(this.capsuleExpandedW)
        .borderRadius(30)
        .backgroundBlurStyle(BlurStyle.Thin)
        .backgroundColor($r('app.color.overlay_bg_thin'))
        // 「光在胶囊内」：顶缘 8% 白光泽渐隐，深色下提供内部层次、浅色下近隐形；
        // 与发丝描边同为静态属性，换边移动时不会重建闪烁（参考项目真机结论）
        .linearGradient({
          angle: 180,
          colors: [['#14FFFFFF', 0], ['#00FFFFFF', 0.4]]
        })
        .border(HAIRLINE_BORDER)
        // 吸收胶囊缝隙（分隔线/内边距）点击，防止穿透到下层误触
        .onClick(() => {
        })
      }
    }
    .position({
      x: this.getCapsuleCurrentX(),
      y: this.getCapsuleCurrentY()
    })
    .scale(this.willCollapseOnDrop
      ? { x: 0.86, y: 0.86 }
      : (this.isDraggingCapsule ? { x: 1.05, y: 1.05 } : { x: 1, y: 1 }))
    .opacity(this.willCollapseOnDrop ? 0.72 : 1)
    .priorityGesture(
      GestureGroup(
        GestureMode.Sequence,
        LongPressGesture({ repeat: false, duration: 280 })
          .onAction(() => {
            this.beginCapsuleDrag();
          })
          .onActionEnd(() => {
            if (!this.hasPannedCapsule) {
              this.finishCapsuleDrag();
            }
          }),
        PanGesture({ distance: 1 })
          .onActionStart(() => {
            this.hasPannedCapsule = true;
          })
          .onActionUpdate((event: GestureEvent) => {
            this.updateCapsuleDrag(event.offsetX, event.offsetY);
          })
          .onActionEnd(() => {
            this.finishCapsuleDrag();
          })
          .onActionCancel(() => {
            this.finishCapsuleDrag();
          })
      ).onCancel(() => {
        this.finishCapsuleDrag();
      })
    )
  }

  build() {
    NavDestination() {
    Stack() {
      // ── 全屏内容 ──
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
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else if (this.album) {
        Refresh({ refreshing: $$this.isRefreshing }) {
        Scroll() {
          Column() {
            // ── 顶部留白（避开浮层顶栏） ──
            Row().height(this.topSafeHeight + 48)

            // ── 基本信息区 ──
            Row() {
              // 封面
              Image(this.apiService.coverSource(this.album.id, '', this.album.image))
                .width(120)
                .height(165)
                .objectFit(ImageFit.Cover)
                .borderRadius(8)
                .backgroundColor($r('app.color.bg_secondary'))

              Column() {
                Text(this.album.name)
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .lineHeight(24)

                Row() {
                  if (this.album.category && typeof this.album.category === 'object') {
                    Text((this.album.category as CategoryBean).title || '')
                      .fontSize(12)
                      .fontColor($r('app.color.brand'))
                      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                      .backgroundColor($r('app.color.brand_bg'))
                      .borderRadius(4)
                      .margin({ right: 8 })
                  }
                }
                .width('100%')
                .margin({ top: 8 })

                Row() {
                  this.statItem($r('sys.symbol.eye'), `${this.album.total_views}`)
                  this.statItem($r('sys.symbol.book_pages'), `${this.chapters.length}话`)
                  this.statItem($r('sys.symbol.heart'), `${this.album.likes}`)
                  this.statItem($r('sys.symbol.ellipsis_message'), `${this.album.comment_total || 0}`, false)
                }
                .width('100%')
                .margin({ top: 8 })

                Text('禁漫车')
                  .fontSize(14)
                  .fontColor($r('app.color.text_tertiary'))
                Text(`JM${this.album.id}`)
                  .fontSize(14)
                  .fontColor($r('app.color.text_secondary'))

                // 收藏按钮
                Button({ type: ButtonType.Normal }) {
                  Row() {
                    SymbolGlyph($r('sys.symbol.heart'))
                      .fontSize(16)
                      .fontColor([$r('app.color.brand')])
                    Text(this.isFavorited ? '已收藏' : '收藏')
                      .fontSize(13)
                      .fontColor($r('app.color.brand'))
                      .margin({ left: 4 })
                  }
                }
                .backgroundColor(this.isFavorited ? $r('app.color.brand_checked') : $r('app.color.brand_bg'))
                .borderRadius(16)
                .height(32)
                .padding({ left: 16, right: 16 })
                .margin({ top: 8 })
                // 请求进行中禁点（防重复切换），配合 Toast 反馈（2026-11-26 收藏反馈口径）
                .enabled(!this.favLoading)
                .opacity(this.favLoading ? 0.6 : 1)
                .onClick(() => this.onToggleFavorite())
              }
              .layoutWeight(1)
              .height(185)
              .margin({ left: 16 })
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding(16)

            // 描述
            if (this.album.description && this.album.description.length > 0) {
              Column() {
                Text('简介')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                  .margin({ bottom: 8 })

                Text(this.album.description)
                  .fontSize(14)
                  .fontColor($r('app.color.text_secondary'))
                  .lineHeight(22)
                  .maxLines(6)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding({ left: 16, right: 16, bottom: 16 })
              .alignItems(HorizontalAlign.Start)
            }

            // 标签
            if (this.album.tags && this.album.tags.length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.album.tags, (tag: string) => {
                  Text(tag)
                    .fontSize(12)
                    .fontColor($r('app.color.brand'))
                    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    .backgroundColor($r('app.color.brand_bg_strong'))
                    .borderRadius(4)
                    .border({ width: 0.5, color: $r('app.color.brand_border') })
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      if (tag) {
                        navPush('SearchPage', { keyword: tag } as SearchPageParams);
                      }
                    })
                })
              }
              .width('100%')
              .padding({ left: 16, right: 16, bottom: 4 })
            }

            // 作者
            if (this.parseAuthorList(this.album?.author ?? '').length > 0) {
              Column() {
                Text('作者')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                  .width('100%')
                  .margin({ bottom: 6 })

                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.parseAuthorList(this.album?.author ?? ''), (name: string) => {
                    Text(name)
                      .fontSize(12)
                      .fontColor($r('app.color.brand'))
                      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                      .backgroundColor($r('app.color.brand_bg_strong'))
                      .borderRadius(4)
                      .border({ width: 0.5, color: $r('app.color.brand_border') })
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => {
                        if (name) {
                          navPush('SearchPage', { keyword: name } as SearchPageParams);
                        }
                      })
                  }, (name: string) => name)
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .alignItems(HorizontalAlign.Start)
            }

            // 登场人物
            if (this.album.actors && this.album.actors.length > 0) {
              Column() {
                Text('登场人物')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                  .width('100%')
                  .margin({ bottom: 6 })

                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.album.actors, (actor: string) => {
                    Text(actor)
                      .fontSize(12)
                      .fontColor($r('app.color.brand'))
                      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                      .backgroundColor($r('app.color.brand_bg_strong'))
                      .borderRadius(4)
                      .border({ width: 0.5, color: $r('app.color.brand_border') })
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => {
                        if (actor) {
                          navPush('SearchPage', { keyword: actor } as SearchPageParams);
                        }
                      })
                  }, (actor: string) => actor)
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .alignItems(HorizontalAlign.Start)
            }

            // 作品（该漫画所属的作品/IP）
            if (this.album.works && this.album.works.length > 0) {
              Column() {
                Text('作品')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                  .width('100%')
                  .margin({ bottom: 6 })

                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.album.works, (work: string) => {
                    Text(work)
                      .fontSize(12)
                      .fontColor($r('app.color.brand'))
                      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                      .backgroundColor($r('app.color.brand_bg_strong'))
                      .borderRadius(4)
                      .border({ width: 0.5, color: $r('app.color.brand_border') })
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => {
                        if (work) {
                          navPush('SearchPage', { keyword: work } as SearchPageParams);
                        }
                      })
                  }, (work: string) => work)
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .alignItems(HorizontalAlign.Start)
            }

            // ── 开始阅读 + 评论 + 下载 按钮 ──
            if (this.chapters.length > 0) {
              Row() {
                Button(this.hasRead && this.chapters.length > 1 ? '继续阅读' : '开始阅读')
                  .layoutWeight(1)
                  .height(48)
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_on_accent'))
                  .backgroundColor($r('app.color.brand'))
                  .borderRadius(24)
                  .onClick(() => this.readCurrentChapter())

                Button('评论')
                  .height(48)
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.brand'))
                  .backgroundColor($r('app.color.bg_card'))
                  .borderRadius(24)
                  .border({ width: 1, color: $r('app.color.brand') })
                  .padding({ left: 24, right: 24 })
                  .margin({ left: 12 })
                  .onClick(() => {
                    navPush('AlbumCommentPage',
                      { albumId: this.albumId, albumName: this.albumName } as CommentPageParams);
                  })

                Button('下载')
                  .height(48)
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.brand'))
                  .backgroundColor($r('app.color.bg_card'))
                  .borderRadius(24)
                  .border({ width: 1, color: $r('app.color.brand') })
                  .padding({ left: 24, right: 24 })
                  .margin({ left: 12 })
                  .onClick(() => this.onDownload())
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 16 })
            }

            // ── 章节列表标题 ──
            Row() {
              Text('章节列表')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))

              Blank()

              Text(`${this.chapters.length} 章`)
                .fontSize(13)
                .fontColor($r('app.color.text_tertiary'))
                .margin({ right: 8 })

              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(16)
                .fontColor([$r('app.color.text_tertiary')])
                .rotate({ angle: this.isChapterExpanded ? 180 : 0 })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 8 })
            .backgroundColor($r('app.color.bg_card_alt'))
            .onClick(() => {
              this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
                this.isChapterExpanded = !this.isChapterExpanded;
              });
            })

            // ── 章节列表 ──
            if (this.isChapterExpanded) {
              Column() {
                ForEach(this.chapters, (photo: PhotoViewModel, index: number) => {
                  Row() {
                    Text(`${index + 1}`)
                      .fontSize(14)
                      .fontColor($r('app.color.text_tertiary'))
                      .width(30)
                      .textAlign(TextAlign.Center)

                    Text(photo.name)
                      .fontSize(15)
                      .fontColor($r('app.color.text_primary'))
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ left: 8 })

                    if (photo.isRead) {
                      Text('看过')
                        .fontSize(11)
                        .fontColor($r('app.color.brand'))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor($r('app.color.brand_bg'))
                        .borderRadius(4)
                        .margin({ right: 6 })
                    }

                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(16)
                      .fontColor([$r('app.color.text_disabled')])
                  }
                  .width('100%')
                  .height(52)
                  .padding({ left: 16, right: 16 })
                  .backgroundColor(photo.isRead ? $r('app.color.brand_bg') : $r('app.color.bg_card'))
                  .onClick(() => this.onChapterClick(photo))
                }, (item: PhotoViewModel) => `${item.id}_${item.isRead}`)
              }
              .width('100%')
              .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 }))
                .animation({ duration: 250, curve: Curve.EaseOut }))
            }

            // 相关作品
            if (this.album.related_list && this.album.related_list.length > 0) {
              Column() {
                Text('相关作品')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                  .width('100%')
                  .padding({ left: 16, top: 16, bottom: 8 })
                  .backgroundColor($r('app.color.bg_card_alt'))

                ForEach(this.album.related_list, (work: JmRelatedWork) => {
                  Row() {
                    Image(this.apiService.coverSource(work.id, '', work.image))
                      .width(60)
                      .height(80)
                      .objectFit(ImageFit.Cover)
                      .borderRadius(4)
                      .backgroundColor($r('app.color.bg_secondary'))

                    Column() {
                      Text(work.name)
                        .fontSize(14)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      Text(work.author)
                        .fontSize(12)
                        .fontColor($r('app.color.text_tertiary'))
                        .margin({ top: 4 })
                    }
                    .layoutWeight(1)
                    .margin({ left: 12 })
                    .alignItems(HorizontalAlign.Start)
                  }
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                  .backgroundColor($r('app.color.bg_card'))
                  .onClick(() => {
                    navReplace('AlbumDetailPage', { albumId: work.id, albumName: work.name } as AlbumDetailParams);
                  })
                })
              }
              .width('100%')
            }

            // 底部占位：避让导航条区域，防止最后一项被手势指示条遮挡
            Column().height(this.bottomSafeHeight + 24)
          }
          .width('100%')
          // 内容不足一屏时撑满视口并顶部对齐：否则 Scroll 会把矮内容垂直居中
          .constraintSize({ minHeight: '100%' })
          .justifyContent(FlexAlign.Start)
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        }
        .onRefreshing(() => {
          this.pullRefresh();
        })
        .width('100%')
        .height('100%')
      } else {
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
            .onClick(() => this.loadDetail())
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      }

      // ── 沉浸式顶部导航栏（毛玻璃浮层） ──
      Row() {
        // 左：返回按钮（40×40 标准点击体：裸 SymbolGlyph 字形有效宽度仅约 13~24vp，不达 24vp 规范；
        // 玻璃圆底 + 发丝描边提供可视化边缘——内容区不生效沉浸光感材质，裸图标曾无可视边界）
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

        Blank()

        // 右：分享（同左，40×40 点击体）
        Stack() {
          SymbolGlyph($r('sys.symbol.share'))
            .fontSize(24)
            .fontColor([$r('app.color.text_primary')])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor($r('app.color.overlay_bg'))
        .border(HAIRLINE_BORDER)
        .onClick(() => this.onShare())
      }
      .position({ x: 0, y: 0 })
      .width('100%')
      .padding({ left: 12, right: 12, top: this.topSafeHeight + 4, bottom: 4 })
      .backgroundColor($r('app.color.overlay_bg'))
      .backdropBlur(20)
      .zIndex(10)

      // ── 智感握姿侧边胶囊：全屏 Stack 承载落位，支持长按拖拽、左右吸附、边缘收起与握姿自动换边 ──
      if (this.album && this.showGripCapsule) {
        Stack() {
          if (this.containerW > 0 && this.containerH > 0) {
            this.gripCapsule()
          }
        }
        .width('100%')
        .height('100%')
        .alignContent(Alignment.TopStart)
        .onAreaChange((_oldVal: Area, newVal: Area) => {
          this.containerW = Number(newVal.width);
          this.containerH = Number(newVal.height);
        })
        // 包装层 Transparent 不拦截空白区点击，滚动/卡片交互不受影响
        .hitTestBehavior(HitTestMode.Transparent)
        .zIndex(5)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_card'))
    .bindSheet(this.showDownloadGuideSheet!!, this.DownloadGuideSheetBuilder(), {
      height: SheetSize.FIT_CONTENT,
      dragBar: false,
      showClose: true,
      preferType: SheetType.BOTTOM
    })
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
    .onShown(() => this.onPageShow())
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function AlbumDetailPageBuilder() {
  AlbumDetailPage();
}
