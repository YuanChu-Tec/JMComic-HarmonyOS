import { image } from '@kit.ImageKit';
import { ApiService } from '../network/ApiService';
import { ChapterDownloadInfo, DownloadService } from '../services/DownloadService';
import { CacheManager } from '../services/CacheManager';
import { ComicLibrary, LibraryContext } from '../services/ComicLibrary';
import { ChapterMetaService } from '../repository/ChapterMetaService';
import { FavoriteAlbumItem, FavoriteFolderItem, JmImageInfo, PictureData } from '../models/dto/ApiDto';
import { AlbumDao } from '../storage/AlbumDao';
import { MemoryCache } from '../services/MemoryCache';
import { navPop } from '../common/NavHelper';
import { ImageViewerParams } from '../common/RouteParams';
import {
  FavoriteFolderDialog,
  loadLatestFavoriteFolders,
  normalizeFavoriteFolders
} from '../components/FavoriteFolderDialog';
import { SideBarItemData, SmartSideBar } from '../components/SmartSideBar';
import { ErrorCenter } from '../common/ErrorCenter';

interface ChapterInfo {
  photoId: string;
  photoName: string;
}

// ── LazyForEach 数据源 ──
class ImageDataSource implements IDataSource {
  private images: JmImageInfo[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.images.length;
  }

  getData(index: number): JmImageInfo {
    return this.images[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    let pos = this.listeners.indexOf(listener);
    if (pos >= 0) {
      this.listeners.splice(pos, 1);
    }
  }

  reload(images: JmImageInfo[]): void {
    this.images = images;
    this.listeners.forEach(l => l.onDataReloaded());
  }
}

@Component
struct ImageViewerPage {
  @State images: JmImageInfo[] = [];
  @State isLoading: boolean = true;
  @State titleText: string = '';
  @State showControls: boolean = true;
  @State errorText: string = '';
  @State currentVisibleIndex: number = 0;
  @State decodedPixelMaps: (image.PixelMap | null)[] = [];
  @State hasPrevChapter: boolean = false;
  @State hasNextChapter: boolean = false;
  @State isZoomed: boolean = false;
  /** 热区引导：0 滚动 → 1 翻页（国漫 LTR）→ 2 翻页（日漫 RTL）→ 3 关闭；每次安装只展示一次 */
  @State hotzoneHintStage: number = 3;
  // 阅读模式：'scroll' 竖向滚动(下) / 'paged_ltr' 横向从左往右(国漫) / 'paged_rtl' 横向从右往左(日漫)
  // 设置由 CacheManager 统一落库并镜像，这里只绑定镜像；写入仍走 setReaderMode()
  @StorageProp('reader_mode') readerMode: string = 'scroll';
  @State isPagedMode: boolean = false;
  @State isRtl: boolean = false;
  private zoomScale: number = 1.0;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  @StorageProp('isLoggedIn') isLoggedIn: boolean = false;
  /** 顶栏 / 底栏实际占用高度（vp，含安全区）：侧栏只在这两栏之间的空白区吸附 */
  @State topBarHeight: number = 0;
  @State bottomBarHeight: number = 0;
  // 专辑收藏状态与请求锁：阅读页新增的收藏入口（与详情页同接口、同反馈口径）
  @State isFavorited: boolean = false;
  @State favLoading: boolean = false;
  private favCheckedAlbumId: number = -1;
  /** 进行中的收藏态校验：供点击收藏时 await，避免与进页时的异步校验互相覆盖 */
  private favVerifyPromise: Promise<void> | null = null;
  /** 收藏夹选择弹窗控制器（NavDestination 页必须可空并在回调中创建） */
  private favFolderDialog: CustomDialogController | null = null;
  private photoId: string = '';
  private scrambleId: number = 0;
  private albumId: number = 0;
  private albumName: string = '';
  private photoName: string = '';
  private chapters: ChapterInfo[] = [];
  private currentChapterIndex: number = 0;
  private apiService: ApiService = ApiService.getInstance();
  private cache: CacheManager | null = null;
  private library: ComicLibrary | null = null;
  // 当前章节上下文（阅读/下载/导出共用的图片仓库路径依据）
  private libraryCtx: LibraryContext | null = null;
  // 服务器最新元数据里的图片 URL（按文件名索引，供新版本下载用）
  private currentImageUrls: Map<string, string> = new Map<string, string>();
  private totalImages: number = 0;
  private scrollScroller: Scroller = new Scroller();
  private listScroller: Scroller = new Scroller();
  private chapterGeneration: number = 0;
  private imageDataSource: ImageDataSource = new ImageDataSource();
  // 后台预加载：下载+拼图解码+写PNG，不涉及 UI
  private preloadActive: boolean = false;
  private preloadIndex: number = 0;
  private preloadInFlight: number = 0;
  private maxPreloadConcurrent: number = 3;
  // 前台加载：从磁盘 PNG 创建 PixelMap
  private uiLoadInFlight: Set<number> = new Set();
  // 恢复落点稳定前禁止上报/写盘，避免跳转过程中的瞬时索引污染记录
  private restoreGuard: boolean = false;
  // 阅读位置保存防抖定时器
  private saveTimer: number = -1;
  // 横向翻页（Swiper）控制器
  private swiperController: SwiperController = new SwiperController();
  // 横向翻页恢复目标页（用于 guard 判定）
  private restorePageTarget: number = -1;
  // Swiper 初始显示索引：仅在挂载时生效，进入/切章时直接定位到目标页（无滑动动画）
  private swiperInitialIndex: number = 0;
  // 阅读区域宽高：用于判定单击翻页热区
  private pageWidth: number = 0;
  private pageHeight: number = 0;
  // 单击判定（原始触摸，避免平滑滚动动画期间 click 手势被滚动手势吞掉）
  private tapDownX: number = 0;
  private tapDownY: number = 0;
  private tapDownAt: number = 0;
  private tapMoved: boolean = false;
  // 翻转以强制 Swiper 在切章时重建（回到首页），避免沿用上一章索引
  @State swiperToggle: boolean = false;

  // NavDestination 标准入口：参数与数据加载移入 onReady（原 router.getParams 时代在 aboutToAppear）
  private onPageReady(ctx: NavDestinationContext): void {
    let params = ctx.pathInfo.param as ImageViewerParams | null;
    if (params) {
      this.photoId = params.photoId;
      this.scrambleId = params.scrambleId;
      this.albumId = params.albumId;
      this.albumName = params.albumName || '';
      this.photoName = params.photoName || '';
      this.titleText = this.photoName;
      this.currentChapterIndex = params.currentChapterIndex ?? 0;
      if (params.chaptersStr) {
        try {
          this.chapters = JSON.parse(params.chaptersStr) as ChapterInfo[];
        } catch (e) {
          console.error('[ImageViewer] parse chaptersStr failed:', JSON.stringify(e));
        }
      }
      this.updateChapterButtons();
      // 已登录时校验专辑收藏状态，供握姿胶囊收藏钮亮灭展示
      if (this.isLoggedIn && this.albumId > 0) {
        this.verifyFavorited();
      }
    }
    this.loadImagesWithCache();
  }

  /** Toast 统一走 ErrorCenter（全局 UIContext + 去重） */
  private showToast(message: string, duration: number = 2000): void {
    ErrorCenter.toast(message, duration);
  }

  /**
   * 校验专辑收藏状态：与详情页同口径——跳过详情API不可靠的 is_favorite，
   * 直接查收藏列表第一页确认
   */
  private async verifyFavorited(): Promise<void> {
    // 进页时的异步校验可能还在跑；点击收藏必须等它结束
    if (this.favVerifyPromise !== null) return this.favVerifyPromise;
    if (this.favCheckedAlbumId === this.albumId) return;
    let pending = this.fetchFavoriteState();
    this.favVerifyPromise = pending;
    try {
      await pending;
    } finally {
      this.favVerifyPromise = null;
    }
  }

  /** 分页确认收藏态：第一页可能不含当前作品，误判会让 toggle 变成取消收藏 */
  private async fetchFavoriteState(): Promise<void> {
    this.favCheckedAlbumId = this.albumId;
    let page = 1;
    let found = false;
    try {
      let local = await MemoryCache.getInstance().album(this.albumId);
      if (local !== null) {
        this.isFavorited = local.isFavorite;
      }
      while (true) {
        let resp = await this.apiService.getFavoriteList(page, '0');
        if (resp.code !== 200 || !resp.data) return;
        if (page === 1) {
          let username = this.apiService.getUserSession().username;
          if (username && resp.data.folder_list) {
            let cache = await CacheManager.getInstance();
            cache.saveFavoriteFolders(username, normalizeFavoriteFolders(resp.data.folder_list));
          }
        }
        let list = resp.data.list ?? [];
        found = list.some((item: FavoriteAlbumItem): boolean => {
          return String(item.id) === String(this.albumId);
        });
        if (found) break;
        let total = resp.data.total ?? 0;
        if (list.length === 0 || page * list.length >= total) break;
        page++;
      }
      if (found !== this.isFavorited) {
        this.isFavorited = found;
        await AlbumDao.setFavorite(this.albumId, found);
      }
    } catch (err) {
      console.error('[ImageViewer] verifyFavorited error:', JSON.stringify(err));
    }
  }

  /** 切换专辑收藏（成功/失败均有 Toast 反馈；请求中防重复触发） */
  private async onToggleFavorite(): Promise<void> {
    if (this.favLoading) return;
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    // 与详情页同口径：先确认权威收藏态再决定 toggle 方向
    await this.verifyFavorited();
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

  /** 取消收藏 */
  private async executeCancelFavorite(): Promise<void> {
    if (this.favLoading) return;
    this.favLoading = true;
    try {
      let result = await this.apiService.addFavorite(this.albumId.toString());
      if (ApiService.isFavoriteActionOk(result)) {
        this.isFavorited = false;
        await AlbumDao.setFavorite(this.albumId, false);
        let tick: number = AppStorage.get<number>('feedRefreshTick') ?? 0;
        AppStorage.setOrCreate('feedRefreshTick', tick + 1);
        this.showToast('已取消收藏');
      } else {
        this.showToast(result?.msg || '收藏操作失败，请重试');
      }
    } catch (err) {
      ErrorCenter.report(err, '收藏操作失败，请重试');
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
      if (!ApiService.isFavoriteActionOk(moveRes)) {
        this.showToast(moveRes?.msg || '移动收藏夹失败');
        return;
      }
      let tick: number = AppStorage.get<number>('feedRefreshTick') ?? 0;
      AppStorage.setOrCreate('feedRefreshTick', tick + 1);
      this.showToast(folderId === '0' ? '已移动至「默认收藏夹」' : `已移动至「${folderName}」`);
    } catch (err) {
      ErrorCenter.report(err, '移动收藏夹失败，请重试');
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
      let result = await this.apiService.addFavorite(this.albumId.toString());
      if (!ApiService.isFavoriteActionOk(result)) {
        this.showToast(result?.msg || '收藏操作失败，请重试');
        return;
      }
      this.isFavorited = true;
      let moveOk = false;
      let moveMsg = '';
      if (folderId !== '0') {
        // 与详情页同口径：本端先选夹再连续两步请求，失败后补一次短延迟重试
        for (let attempt = 0; attempt < 2 && !moveOk; attempt++) {
          if (attempt > 0) {
            await new Promise<void>((resolve: () => void): void => {
              setTimeout(() => resolve(), 300);
            });
          }
          try {
            let moveRes = await this.apiService.moveFavoriteToFolder(this.albumId.toString(), folderId);
            if (ApiService.isFavoriteActionOk(moveRes)) {
              moveOk = true;
            } else {
              moveMsg = moveRes?.msg ?? '';
            }
          } catch (moveErr) {
            console.warn('[ImageViewer] moveFavoriteToFolder failed:', JSON.stringify(moveErr));
          }
        }
      }
      await AlbumDao.setFavorite(this.albumId, true);
      let tick: number = AppStorage.get<number>('feedRefreshTick') ?? 0;
      AppStorage.setOrCreate('feedRefreshTick', tick + 1);
      if (folderId !== '0' && !moveOk) {
        this.showToast(moveMsg || `已加入默认收藏夹，移动到「${folderName}」失败`);
      } else if (showFolderInToast && folderId !== '0') {
        this.showToast(`已收藏至「${folderName}」`);
      } else {
        this.showToast('已加入收藏');
      }
    } catch (err) {
      ErrorCenter.report(err, '收藏操作失败，请重试');
    } finally {
      this.favLoading = false;
    }
  }

  /** 下载时自动收藏：遵循用户「收藏方式」设置，已收藏时不重复触发 */
  private async handleAutoFavoriteOnDownload(cache: CacheManager): Promise<void> {
    if (!cache.isAutoFavoriteOnDownloadEnabled() || !this.apiService.isLoggedIn() || this.favLoading) {
      return;
    }
    await this.verifyFavorited();
    if (this.isFavorited) return;
    if (!cache.isFavoriteSelectFolderEnabled()) {
      await this.executeFavoriteToFolder('0', '默认收藏夹', false);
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
        onConfirm: (folderId: string, folderName: string) => {
          this.executeFavoriteToFolder(folderId, folderName, true);
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.favFolderDialog.open();
  }

  /**
   * 侧栏下载入口：整本所有章节加入下载队列（与详情页同管线；scrambleId 由
   * 章节图片接口在下载时取真实值）。阅读中不打断——仅 Toast 反馈，不跳下载管理页。
   */
  private async onDownloadFromReader(): Promise<void> {
    if (this.albumId <= 0) {
      this.showToast('当前章节不支持整本下载');
      return;
    }
    try {
      let svc = await DownloadService.getInstance();
      let source = this.chapters.length > 0
        ? this.chapters
        : [{ photoId: this.photoId, photoName: this.titleText } as ChapterInfo];
      let chapterList: ChapterDownloadInfo[] = source.map((ch): ChapterDownloadInfo => {
        return { photoId: ch.photoId, photoName: ch.photoName, scrambleId: 0 } as ChapterDownloadInfo;
      });
      let added = svc.addAlbumTasks(this.albumId, this.albumName || this.titleText, chapterList);
      if (added === 0) {
        this.showToast('全部章节已在下载队列中', 2500);
      } else {
        this.showToast(`已加入 ${added} 个章节到下载队列`, 2500);
        let cache = this.cache ?? await CacheManager.getInstance();
        await this.handleAutoFavoriteOnDownload(cache);
      }
    } catch (e) {
      console.error('[ImageViewer] download error:', JSON.stringify(e));
      this.showToast('加入下载队列失败');
    }
  }

  async loadImagesWithCache(): Promise<void> {
    this.isLoading = true;
    this.errorText = '';
    let gen = this.chapterGeneration;

    try {
      this.cache = await CacheManager.getInstance();
      // 热区引导：每次安装只展示一次（卸载重装 pref 清空后重新展示）
      this.hotzoneHintStage = this.cache.hasSeenReaderHotzoneHint() ? 3 : 0;
      this.isPagedMode = (this.readerMode !== 'scroll');
      this.isRtl = (this.readerMode === 'paged_rtl');
      this.library = await ComicLibrary.getInstance();

      // ① 本地秒显：先用仓库当前版本的元数据构造列表，立即显示已缓存 PNG
      let localCtx = this.library.getCurrentContext(this.photoId);
      let localLoaded = false;
      if (localCtx && localCtx.imgNames.length > 0) {
        this.applyContext(localCtx, false);
        localLoaded = true;
        console.info(`[ImageViewer] local instant load: ${this.photoId}, cached=${this.library.cachedImageCount(localCtx)}/${localCtx.imgNames.length}`);
      }

      // ② 本地 PNG 齐全就不请求服务器元数据：换版/补页只由「清空图片仓库」主动驱动，
      //    不在每次进章节时比对网络。缺页才拉一次元数据补齐（规则在 ChapterMetaService 里）
      let data: PictureData | null =
        await ChapterMetaService.getInstance().ensure(this.library, this.photoId, this.scrambleId, localCtx);

      if (gen !== this.chapterGeneration) return;
      if (!data || !data.pictures || !data.pictures.images) {
        this.isLoading = false;
        return;
      }

      // ③ 用最新服务器元数据构造目标上下文
      let imgNames: string[] = [];
      for (let img of data.pictures.images) {
        imgNames.push(img.img_name);
      }
      let freshScramble = data.pictures.scramble_id || this.scrambleId;
      let targetCtx: LibraryContext = {
        albumId: this.albumId,
        albumName: this.albumName,
        photoId: this.photoId,
        chapterName: this.photoName || data.pictures.name || '',
        scrambleId: freshScramble,
        fingerprint: ComicLibrary.chapterFingerprint(freshScramble, imgNames),
        imgNames: imgNames,
      } as LibraryContext;

      // 服务器最新 URL 入表，供缺页/预加载使用
      for (let img of data.pictures.images) {
        this.currentImageUrls.set(img.img_name, img.img_url || img.download_url);
      }

      if (localLoaded) {
        // 不比对指纹：本地能显示就用本地的。服务器改页序/增删页都不会打断当前阅读，
        // 想要最新版本走设置页「清空图片仓库」后重新进入。
        this.titleText = data.pictures.name || this.titleText;
        console.info(`[ImageViewer] keep local images: ${this.photoId}`);
      } else {
        // 本地无数据：按服务器列表建立页面并开始下载
        this.applyContext(targetCtx, true);
      }
    } catch (err) {
      let appError = ErrorCenter.describe(err, '加载图片失败，请重试');
      console.error('loadImages error:', appError.technicalMessage);
      this.errorText = appError.userMessage;
    } finally {
      this.isLoading = false;
    }
    this.cache?.markChapterRead(this.albumId, this.photoId);
  }

  /**
   * 把某个上下文应用到页面：构造图片占位列表 + 初始化 PixelMap 数组 + 预加载 + 恢复位置
   * @param withUrls true=用真实 URL（新版本下载用），false=仅文件名（本地秒显用）
   */
  private applyContext(ctx: LibraryContext, withUrls: boolean): void {
    let imgs: JmImageInfo[] = [];
    for (let name of ctx.imgNames) {
      imgs.push({
        img_name: name,
        img_url: withUrls ? this.currentImageUrls.get(name) || '' : '',
        download_url: withUrls ? this.currentImageUrls.get(name) || '' : '',
      } as JmImageInfo);
    }
    // URL 由服务器元数据统一填充到 currentImageUrls，预加载/降级时按文件名取用
    this.images = imgs;
    this.imageDataSource.reload(this.images);
    this.totalImages = this.images.length;
    this.libraryCtx = ctx;
    this.scrambleId = ctx.scrambleId;

    let arr: (image.PixelMap | null)[] = [];
    for (let i = 0; i < this.totalImages; i++) {
      arr.push(null);
    }
    this.decodedPixelMaps = arr;
    this.preloadIndex = 0;
    this.preloadActive = true;
    this.startPreloader();
    this.restoreReadPosition();
  }

  aboutToDisappear(): void {
    // 页面销毁时落盘，保证最后阅读位置不丢
    this.flushSavePosition();
  }

  onBack(): void {
    this.flushSavePosition();
    navPop();
  }

  toggleControls(): void {
    this.showControls = !this.showControls;
  }

  /**
   * 循环切换阅读方向：下滑动(竖向) -> 右翻页(国漫LTR) -> 左翻页(日漫RTL) -> 下滑动
   * 切换后重新定位到当前页，避免布局变化导致位置错乱。
   */
  cycleReaderMode(): void {
    let next = this.nextReaderMode();
    let idx = this.currentVisibleIndex;
    let gen = this.chapterGeneration;
    this.isPagedMode = (next !== 'scroll');
    this.isRtl = (next === 'paged_rtl');
    this.cache?.setReaderMode(next);
    if (next !== 'scroll') {
      // 进入/切换横向翻页：Swiper 通过 direction(Rtl) 自动镜像，索引即自然页号
      this.swiperInitialIndex = idx;
      // guard 期间锁定目标页，避免 Swiper 重建瞬间以 0 索引上报把页码冲回首页
      this.restorePageTarget = idx;
      this.restoreGuard = true;
      this.swiperToggle = !this.swiperToggle;
      setTimeout(() => {
        if (gen === this.chapterGeneration) {
          this.restoreGuard = false;
          this.restorePageTarget = -1;
        }
      }, 400);
    } else {
      // 从翻页切回竖向滚动：List 重新挂载，挂载瞬间会以 start=0 上报，
      // 必须先上 guard 再分段校正，否则页码会先退到第 1 页再跳回来
      this.scrollListTo(idx, gen);
    }
  }

  /** 按既定顺序算出下一个阅读模式：切换动作与按钮文案共用同一处推断，避免各自猜顺序导致错位 */
  private nextReaderMode(): string {
    let order: string[] = ['scroll', 'paged_ltr', 'paged_rtl'];
    return order[(order.indexOf(this.readerMode) + 1) % order.length];
  }

  /** 底栏模式钮文案：显示当前所处模式，点击后按「滚动 -> 国漫 -> 日漫」循环切换 */
  private currentModeLabel(): string {
    if (this.readerMode === 'paged_ltr') {
      return '国漫模式';
    }
    if (this.readerMode === 'paged_rtl') {
      return '日漫模式';
    }
    return '滚动模式';
  }

  build() {
    NavDestination() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.isLoading) {
        Column() {
          LoadingProgress()
            .width(48)
            .height(48)
            .color('#FF5A5F')
          Text('加载图片中...')
            .fontSize(14)
            .fontColor('#999999')
            .margin({ top: 12 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#1A1A1A')
      } else if (this.errorText.length > 0) {
        Column() {
          Text(this.errorText)
            .fontSize(16)
            .fontColor('#FF5A5F')
            .margin({ bottom: 16 })
          Button('重试')
            .fontSize(14)
            .backgroundColor('#FF5A5F')
            .fontColor('#FFFFFF')
            .borderRadius(6)
            .onClick(() => this.loadImagesWithCache())
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#1A1A1A')
      } else if (this.images.length === 0) {
        Column() {
          Text('暂无图片')
            .fontSize(16)
            .fontColor('#999999')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#1A1A1A')
      } else {
        Scroll(this.scrollScroller) {
          if (this.isPagedMode) {
            // 两个分支都渲染同一个 Swiper；借助 swiperToggle 翻转，可在切章时强制销毁并重建
            // Swiper，使其回到首页(index=0)，避免沿用上一章索引导致恢复页码错乱/后退
            if (this.swiperToggle) {
              this.swiperContent();
            } else {
              this.swiperContent();
            }
          } else {
            // 竖向滚动模式：List 连续纵向滚动
            List({ scroller: this.listScroller }) {
              LazyForEach(this.imageDataSource, (img: JmImageInfo, index: number) => {
                ListItem() {
                  if (this.decodedPixelMaps[index]) {
                    Image(this.decodedPixelMaps[index])
                      .width('100%')
                      .objectFit(ImageFit.Contain)
                      .backgroundColor('#FFFFFF')
                  } else {
                    Image($r('app.media.loading'))
                      .width('100%')
                      .objectFit(ImageFit.Contain)
                      .backgroundColor('#FFFFFF')
                  }
                }
                .width('100%')
                .onAppear(() => {
                  // 只负责加载：cachedCount(10) 会让屏外 ±10 项也触发 onAppear，
                  // 用它算页码会偏很多，页码统一交给 List.onScrollIndex 上报
                  this.loadPixelMap(index);
                  this.preloadNearbyPixelMaps(index);
                })
                .onDisAppear(() => {
                  let pm = this.decodedPixelMaps[index];
                  if (pm) {
                    pm.release();
                    this.decodedPixelMaps.splice(index, 1, null);
                  }
                })
              }, (img: JmImageInfo, index: number) => `${index}`)
            }
            .listDirection(Axis.Vertical)
            // 未缩放时由 List 纵向滚动，滑条走内层；放大后交给外层 Scroll
            .scrollBar(this.isZoomed ? BarState.Off : BarState.Auto)
            .scrollBarColor('#BBBBBB')
            .scrollBarWidth(6)
            .cachedCount(10)
            .onScrollIndex((start: number, end: number) => {
              // 首可见项变化时回调，是当前页码唯一准确的来源
              if (this.restoreGuard) {
                return;
              }
              this.reportVisibleIndex(this.resolveVisibleIndex(start, end));
            })
            .onReachEnd(() => {
              // 末页保底：isAtEnd 要到滚动的最后一帧才为真，onScrollIndex 可能来不及修正
              if (!this.restoreGuard) {
                this.reportVisibleIndex(this.totalImages - 1);
              }
              // 滚到底不自动切章：唤起工具栏由用户决定去向（参考 Cimoc 阅读器）
              if (!this.showControls) {
                this.toggleControls();
              }
            })
            .width('100%')
            .height('100%')
            .nestedScroll({
              scrollForward: NestedScrollMode.PARENT_FIRST,
              scrollBackward: NestedScrollMode.PARENT_FIRST
            })
          }
        }
        .width('100%')
        .height('100%')
        // scrollable 必须始终为 FREE：Scroll 的双指捏合缩放由组件自身的触摸处理提供，
        // 一旦在未缩放态置为 None，捏合会被完全禁用 → onDidZoom 不触发 → isZoomed 恒为 false
        // → scrollable 恒为 None，形成"永远无法放大"的死锁。
        // 未缩放时不会有抢手势问题：外层 Scroll 的内容就是内层 List/Swiper 本身（均 100% 宽高），
        // 内容高度与视口等高，外层没有可滚动范围，滚动手势仍由内层 List/Swiper 正常处理。
        .scrollable(ScrollDirection.FREE)
        .maxZoomScale(3.0)
        .minZoomScale(1.0)
        .zoomScale(this.zoomScale)
        .enableBouncesZoom(true)
        .edgeEffect(EdgeEffect.None)
        // 放大后由外层 Scroll 接管滚动（PARENT_FIRST），滑条走外层。
        // 用 On 而不用 Auto：缩放态下拖拽是"平移"，Auto 常驻判定不稳定会不显示，
        // 且 Auto 2 秒后自动隐藏，放大阅读时反而看不到进度。
        .scrollBar(this.isZoomed ? BarState.On : BarState.Off)
        .scrollBarColor('#BBBBBB')
        .scrollBarWidth(6)
        .onZoomStart(() => {
          this.onZoomStarted();
        })
        .onDidZoom((scale: number) => {
          this.zoomScale = scale;
          let zoomed = scale > 1.0;
          if (this.isZoomed !== zoomed) {
            // 缩放触发重绘时 Swiper 的 .index 会被重新应用，先同步到当前页避免跳页
            if (this.isPagedMode) {
              this.swiperInitialIndex = this.currentVisibleIndex;
            }
            this.isZoomed = zoomed;
          }
        })
        .onZoomStop(() => {
          this.onZoomStopped();
        })
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          this.pageWidth = Number(newArea.width);
          this.pageHeight = Number(newArea.height);
        })
        .onTouch((event: TouchEvent) => {
          this.handleReaderTouch(event);
        })

        // ── 悬浮工具栏：顶/底玻璃圆角卡片同步显隐；中段透传点击(收起)与捏合缩放 ──
        if (this.showControls) {
          Column() {
            this.topBar()
            Blank()
              .layoutWeight(1)
              .hitTestBehavior(HitTestMode.None)
            this.bottomBar()
          }
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.None)

          // 侧栏（与搜索页同一组件）：可拖动、松手左右吸附、位置持久化、跟随握姿换边；
          // 纵向限制在顶栏与底栏之间的空白区（topBarHeight / bottomBarHeight 由两栏实测）。
          // 与工具栏同受 showControls 驱动；包装层 Transparent 不拦截空白区点击。
          Stack() {
            SmartSideBar({
              items: [
                {
                  label: this.isFavorited ? '已收藏' : '收藏',
                  icon: this.isFavorited ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'),
                  enabled: !this.favLoading
                } as SideBarItemData,
                { label: '下载', icon: $r('sys.symbol.download') } as SideBarItemData
              ],
              onItemClick: (index: number) => {
                if (index === 0) {
                  this.onToggleFavorite();
                } else if (index === 1) {
                  this.onDownloadFromReader();
                }
              },
              defaultDock: 1,
              allowDockBottom: false,
              followGripOnMount: true,
              topInset: this.topBarHeight,
              bottomInset: this.bottomBarHeight,
              storageKey: 'readerSideBar',
              capsuleColor: '#59000000',
              capsuleBorder: { width: 0.5, color: '#33FFFFFF' } as BorderOptions,
              itemLabelColor: '#FFFFFF',
              itemIconColor: '#FFFFFF',
              itemDisabledColor: '#66FFFFFF'
            })
          }
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.Transparent)
          .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: Curve.EaseInOut }))
        }

        if (this.hotzoneHintStage < 3) {
          this.HotzoneHint()
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#1A1A1A')
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
  }

  /**
   * 滑杆跳页：滚动态直接 scrollToIndex；翻页态经 SwiperController.changeIndex 无动画直达，
   * 落点同步与进度保存由 Swiper.onChange 统一上报，此处仅即时刷新页码显示。
   */
  private seekTo(page: number): void {
    if (page < 0 || page >= this.totalImages || page === this.currentVisibleIndex) {
      return;
    }
    if (this.isPagedMode) {
      this.swiperController.changeIndex(page, false);
      this.currentVisibleIndex = page;
      this.swiperInitialIndex = page;
    } else {
      this.currentVisibleIndex = page;
      this.listScroller.scrollToIndex(page, false, ScrollAlign.START);
      this.loadPixelMap(page);
      this.preloadNearbyPixelMaps(page);
      this.scheduleSavePosition(page);
    }
  }

  /**
   * 恢复上次阅读位置
   * 关键点：必须显式 ScrollAlign.START 顶部对齐。图片等比缩放后高度常小于视口，
   * 默认的 AUTO 会把目标项贴底、上方露出上一项，导致首个可见项变成 target-1，
   * 进而每次进入记录的页码都退 1 页。
   */
  private restoreReadPosition(): void {
    let saved = this.cache ? this.cache.getReadPosition(this.albumId, this.photoId) : -1;
    let valid = saved > 0 && saved < this.totalImages;
    let target = valid ? saved : 0;
    let gen = this.chapterGeneration;

    if (this.isPagedMode) {
      // Swiper 在切章时已重建回首页(0)；无记录回到首页，有记录则逐步翻到目标页
      let t = valid ? target : 0;
      console.info(`[ImageViewer] restore target: ${t + 1}/${this.totalImages}`);
      this.beginSwiperRestore(t, gen);
      return;
    }

    if (!valid) return;
    console.info(`[ImageViewer] restored read position: ${target + 1}/${this.totalImages}`);
    this.scrollListTo(target, gen);
  }

  /**
   * 竖向滚动定位到目标页。
   * 图片解码前后 item 高度会变化，单次 scrollToIndex 容易落偏，故按 80/400ms 两段校正；
   * 定位期间保持 restoreGuard，屏蔽 List 挂载瞬间 start=0 的上报（否则页码会被冲回首页）。
   */
  private scrollListTo(target: number, gen: number): void {
    this.restoreGuard = true;
    this.currentVisibleIndex = target;
    let delays: number[] = [80, 400];
    for (let d of delays) {
      let isLast: boolean = (d === delays[delays.length - 1]);
      setTimeout(() => {
        if (gen !== this.chapterGeneration) {
          this.restoreGuard = false;
          return;
        }
        this.listScroller.scrollToIndex(target, false, ScrollAlign.START);
        this.loadPixelMap(target);
        this.preloadNearbyPixelMaps(target);
        if (isLast) {
          this.currentVisibleIndex = target;
          // 落点稳定后再开放索引上报与写盘
          setTimeout(() => {
            if (gen === this.chapterGeneration) {
              this.restoreGuard = false;
            }
          }, 400);
        }
      }, d);
    }
  }

  /**
   * 横向翻页恢复定位。
   * 本 SDK 的 SwiperController 无 changeTo，故利用 Swiper 的 index 初始索引：
   * 加载期间 Swiper 未挂载（isLoading 为真时整页是加载界面），加载完成后 Swiper 以
   * swiperInitialIndex 作为初始索引直接挂载到目标页，无滑动动画。
   */
  private beginSwiperRestore(target: number, gen: number): void {
    // Swiper 通过 direction(Rtl) 自动镜像，索引即自然页号；加载后以初始索引直接定位
    this.swiperInitialIndex = target;
    this.restorePageTarget = target;
    this.currentVisibleIndex = target;
    this.restoreGuard = true;
    // 挂载/落点稳定后再开放索引上报与写盘
    setTimeout(() => {
      if (gen === this.chapterGeneration) {
        this.restoreGuard = false;
        this.restorePageTarget = -1;
      }
    }, 400);
  }

  /**
   * 横向翻页（Swiper）内容。抽成 @Builder 以便通过 swiperToggle 翻转在两个分支间切换，
   * 从而在切章时强制销毁并重建 Swiper（回到首页），避免沿用上一章索引。
   */
  @Builder
  private swiperContent() {
    Swiper(this.swiperController) {
      LazyForEach(this.imageDataSource, (img: JmImageInfo, index: number) => {
        this.swiperItem(index)
      }, (img: JmImageInfo, index: number) => `${index}`)
    }
    .width('100%')
    .height('100%')
    .indicator(false)
    .loop(false)
    // 日漫 RTL：通用 direction 镜像能力自动反转排列与滑动方向，索引保持自然页号
    .direction(this.isRtl ? Direction.Rtl : Direction.Ltr)
    // 初始显示索引：仅挂载时生效，用于进入/切章时直接定位到目标页（无滑动动画）
    .index(this.swiperInitialIndex)
    .cachedCount(2)
    .duration(150)
    // 放大时禁用翻页，改由外层 Scroll 平移看图（避免手势冲突）
    .disableSwipe(this.isZoomed)
    .onChange((index: number) => {
      // direction 镜像下 Swiper 索引即自然页号
      let natural = index;
      if (this.restoreGuard) {
        // 恢复阶段：定位由初始索引完成，期间只维持目标页，不采信重建瞬间的瞬时索引
        if (this.restorePageTarget >= 0) {
          this.currentVisibleIndex = this.restorePageTarget;
        }
        return;
      }
      if (natural >= 0 && natural !== this.currentVisibleIndex) {
        this.currentVisibleIndex = natural;
        this.swiperInitialIndex = natural;
        this.scheduleSavePosition(natural);
      }
    })
  }

  /**
   * 由首/末可见项算出当前页。
   *
   * 末尾几页总高不足一屏时，滚到底也只能把 start 停在 total-3，页码永远到不了末页，
   * 所以当末页已在视野内、且 List 确实无法再向下滚动时，直接把当前页判为末页。
   * 单看「末页已可见」会误报：末页刚露出 1px 就把页码跳到末页，比停在倒数第三页更别扭。
   */
  private resolveVisibleIndex(start: number, end: number): number {
    if (start >= this.totalImages - 1) {
      return this.totalImages - 1;
    }
    if (end >= this.totalImages - 1 && this.listScroller.isAtEnd()) {
      return this.totalImages - 1;
    }
    return start;
  }

  /** 页码唯一的下发点：更新显示 + 防抖写盘 */
  private reportVisibleIndex(index: number): void {
    if (index < 0 || index === this.currentVisibleIndex) {
      return;
    }
    this.currentVisibleIndex = index;
    this.scheduleSavePosition(index);
  }

  /** 防抖保存阅读位置（快速滑动时不频繁落盘） */
  private scheduleSavePosition(index: number): void {
    // 恢复过程中不写盘，避免跳转产生的瞬时索引覆盖真实位置
    if (this.restoreGuard) {
      return;
    }
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.cache?.saveReadPosition(this.albumId, this.photoId, index, this.totalImages);
    }, 500);
  }

  /** 立即保存阅读位置（退出 / 切章前调用） */
  private flushSavePosition(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
    if (this.totalImages > 0) {
      this.cache?.saveReadPosition(this.albumId, this.photoId, this.currentVisibleIndex, this.totalImages);
    }
  }

  private updateChapterButtons(): void {
    this.hasPrevChapter = this.currentChapterIndex > 0;
    this.hasNextChapter = this.chapters.length > 0 && this.currentChapterIndex < this.chapters.length - 1;
  }

  goPrevChapter(): void {
    if (!this.hasPrevChapter) return;
    let prev = this.chapters[this.currentChapterIndex - 1];
    this.switchToChapter(prev, this.currentChapterIndex - 1);
  }

  goNextChapter(): void {
    if (!this.hasNextChapter) return;
    let next = this.chapters[this.currentChapterIndex + 1];
    this.switchToChapter(next, this.currentChapterIndex + 1);
  }

  private switchToChapter(chapter: ChapterInfo, index: number): void {
    // 先保存当前章节的阅读位置
    this.flushSavePosition();
    this.restoreGuard = false;
    this.chapterGeneration++;
    // 翻转以强制重建 Swiper（回到首页），避免横向翻页模式下沿用上一章索引
    this.swiperToggle = !this.swiperToggle;
    this.preloadActive = false;
    this.photoId = chapter.photoId;
    // 新章节数据尚未加载完成前清空上下文，避免命中上一章的仓库目录
    this.libraryCtx = null;
    this.currentImageUrls.clear();
    this.photoName = chapter.photoName || '';
    this.titleText = this.photoName;
    this.currentChapterIndex = index;
    this.currentVisibleIndex = 0;
    this.images = [];
    this.imageDataSource.reload([]);
    this.decodedPixelMaps = [];
    this.totalImages = 0;
    this.updateChapterButtons();
    this.zoomScale = 1.0;
    this.isZoomed = false;
    this.scrollScroller.scrollEdge(Edge.Top);
    this.loadImagesWithCache();
  }

  // ═══════════════════════════════════════════════════════
  // 后台预加载：下载 + 拼图解码 + 写 PNG 到磁盘
  // 纯 IO，不触发任何 @State 更新
  // ═══════════════════════════════════════════════════════

  private startPreloader(): void {
    if (!this.preloadActive) return;
    console.info(`[Preloader] started, total=${this.totalImages}`);
    for (let i = 0; i < this.maxPreloadConcurrent; i++) {
      this.preloadNext();
    }
  }

  private preloadNext(): void {
    if (!this.preloadActive) return;
    while (this.preloadIndex < this.totalImages) {
      let idx = this.preloadIndex;
      this.preloadIndex++;
      // 注意：这里不能用 hasImage 跳过——本地缺页时 ensureImage 要按「页」补下载，
      // 已有页由它内部直接复用，不会重复请求
      this.preloadInFlight++;
      this.preloadToDisk(idx);
      return;
    }
    // 全部完成
    if (this.preloadInFlight <= 0) {
      this.preloadActive = false;
      // 整章处理完毕：提交元数据（记录这组 PNG 已对应最新内容）
      if (this.library && this.libraryCtx) {
        this.library.commitChapter(this.libraryCtx);
      }
      console.info('[Preloader] all images preloaded');
    }
  }

  private async preloadToDisk(index: number): Promise<void> {
    try {
      if (!this.library || !this.libraryCtx) return;

      let name = this.images[index].img_name;
      let url = this.currentImageUrls.get(name) || '';
      if (!url || url.length === 0) {
        // 本地秒显场景下还没有服务器 URL；此时磁盘上的图就是唯一可用版本，直接留用
        return;
      }
      let img: JmImageInfo = {
        img_name: name,
        img_url: url,
        download_url: url,
      } as JmImageInfo;
      // ensureImage 内部判断：该页内容没变且已落盘 → 直接复用；变了 → 下载并原子覆盖
      await this.library.ensureImage(this.libraryCtx, index, img);
      console.info(`[Preloader] ensured ${index + 1}/${this.totalImages}`);
    } catch (err) {
      console.error(`[Preloader] error at ${index}: ${JSON.stringify(err)}`);
    } finally {
      this.preloadInFlight--;
      this.preloadNext();
    }
  }

  // ═══════════════════════════════════════════════════════
  // 前台加载：从磁盘 PNG 创建 PixelMap 显示
  // ═══════════════════════════════════════════════════════

  private async loadPixelMap(index: number): Promise<void> {
    if (index < 0 || index >= this.images.length) return;
    if (this.decodedPixelMaps[index]) return;
    if (this.uiLoadInFlight.has(index)) return;

    this.uiLoadInFlight.add(index);
    let gen = this.chapterGeneration;

    try {
      // 从磁盘 PNG 加载（毫秒级）
      if (this.library && this.libraryCtx && this.library.hasImage(this.libraryCtx, index)) {
        let pm = this.library ? await this.library.loadPixelMap(this.libraryCtx!, index) : null;
        if (gen !== this.chapterGeneration) {
          if (pm) pm.release();
          return;
        }
        if (pm) {
          this.decodedPixelMaps.splice(index, 1, pm);
          return;
        }
      }

      // 磁盘缓存未命中（预加载还没到），降级走网络
      await this.fallbackLoadFromNetwork(index, gen);
    } finally {
      this.uiLoadInFlight.delete(index);
    }
  }

  private async fallbackLoadFromNetwork(index: number, gen: number): Promise<void> {
    if (!this.library || !this.libraryCtx) return;
    let name = this.images[index].img_name;
    let url = this.currentImageUrls.get(name) || '';
    if (!url || url.length === 0) return;

    console.info(`[ImageViewer] fallback network load: ${index + 1}/${this.totalImages}`);
    let img: JmImageInfo = {
      img_name: name,
      img_url: url,
      download_url: url,
    } as JmImageInfo;
    // ensureImage 内部完成下载+解码+落盘，并发去重
    await this.library.ensureImage(this.libraryCtx, index, img);
    if (gen !== this.chapterGeneration) return;
    // 从仓库读回显示
    let pm = await this.library.loadPixelMap(this.libraryCtx, index);
    if (gen !== this.chapterGeneration) {
      if (pm) pm.release();
      return;
    }
    if (pm) {
      this.decodedPixelMaps.splice(index, 1, pm);
    }
  }

  // ═══════════════════════════════════════════════════════
  // 缩放回调
  // ═══════════════════════════════════════════════════════

  /**
   * 预加载视口附近的 PixelMap（消除快速滑动闪占位图）
   * 在 onAppear 时调用，提前将 cachedCount 范围内的图片从磁盘加载到内存
   */
  private preloadNearbyPixelMaps(centerIndex: number): void {
    let range = 10;
    let low = Math.max(0, centerIndex - range);
    let high = Math.min(this.totalImages - 1, centerIndex + range);
    for (let i = low; i <= high; i++) {
      if (!this.decodedPixelMaps[i] && !this.uiLoadInFlight.has(i)) {
        this.loadPixelMap(i);
      }
    }
  }

  private onZoomStarted(): void {
  }

  /**
   * Swiper 单页内容（抽出为 @Builder，避免在 LazyForEach 生成函数体内写 let 触发 UI 语法限制）。
   * 参数 index 即自然页号（RTL 由通用 direction 镜像，不再手算反转）。
   */
  @Builder
  private swiperItem(index: number) {
    Column() {
      if (this.decodedPixelMaps[index]) {
        Image(this.decodedPixelMaps[index])
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .backgroundColor('#FFFFFF')
      } else {
        Image($r('app.media.loading'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .backgroundColor('#FFFFFF')
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onAppear(() => {
      this.loadPixelMap(index);
      this.preloadNearbyPixelMaps(index);
    })
    .onDisAppear(() => {
      let pm = this.decodedPixelMaps[index];
      if (pm) {
        pm.release();
        this.decodedPixelMaps.splice(index, 1, null);
      }
    })
  }

  /** 顶栏：圆形返回钮 + 章节名 + 章节进度（玻璃圆角卡片，参考 Cimoc 阅读器顶栏） */
  @Builder
  private topBar() {
    Row({ space: 12 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(18)
          .fontColor(['#FFFFFF'])
      }
      .width(40)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .borderRadius(20)
      .backgroundColor('#33FFFFFF')
      .onClick(() => this.onBack())

      Text(this.titleText.length > 0 ? this.titleText : this.albumName)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#FFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      if (this.chapters.length > 1) {
        Text(`${this.currentChapterIndex + 1}/${this.chapters.length}章`)
          .fontSize(12)
          .fontColor('#99FFFFFF')
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: this.topSafeHeight + 8, bottom: 8 })
    .backgroundColor('#99000000')
    .borderRadius({ bottomLeft: 20, bottomRight: 20 })
    .backgroundBlurStyle(BlurStyle.Thin)
    .transition(TransitionEffect.OPACITY
      .combine(TransitionEffect.translate({ y: -32 }))
      .animation({ duration: 250, curve: Curve.EaseInOut }))
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      this.topBarHeight = Number(newArea.height);
    })
  }

  /** 底栏：页码滑杆（拖动实时跳页）+ 三等宽操作位（玻璃圆角卡片，参考 Cimoc 阅读器底栏） */
  @Builder
  private bottomBar() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        // 日漫(RTL)下滑条反向：最小值在右、最大值在左，左侧数字随之改为总页数
        Text(this.isRtl ? `${this.totalImages}` : `${this.currentVisibleIndex + 1}`)
          .fontSize(13)
          .fontWeight(this.isRtl ? FontWeight.Normal : FontWeight.Medium)
          .fontColor(this.isRtl ? '#99FFFFFF' : '#FFFFFF')
          .width(34)
          .textAlign(TextAlign.End)
        Slider({
          value: this.currentVisibleIndex + 1,
          min: 1,
          max: Math.max(this.totalImages, 1),
          step: 1,
          // 日漫(RTL)模式滑条反向：滑条方向与翻页方向一致
          reverse: this.isRtl
        })
          .selectedColor('#FF5A5F')
          .blockColor('#FF5A5F')
          .trackColor('#33FFFFFF')
          .trackThickness(3)
          .layoutWeight(1)
          .onChange((value: number) => {
            this.seekTo(Math.max(0, Math.round(value) - 1));
          })
        // 反向时当前页落在滑条右端，与右侧数字（起始侧）对应
        Text(this.isRtl ? `${this.currentVisibleIndex + 1}` : `${this.totalImages}`)
          .fontSize(13)
          .fontWeight(this.isRtl ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.isRtl ? '#FFFFFF' : '#99FFFFFF')
          .width(34)
          .textAlign(TextAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(14)
            .fontColor([this.hasPrevChapter ? '#FFFFFF' : '#66FFFFFF'])
          Text('上一章')
            .fontSize(13)
            .fontColor(this.hasPrevChapter ? '#FFFFFF' : '#66FFFFFF')
        }
        .height(40)
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .borderRadius(20)
        .backgroundColor(this.hasPrevChapter ? '#14FFFFFF' : '#0DFFFFFF')
        .onClick(() => this.goPrevChapter())

        Text(this.currentModeLabel())
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .textAlign(TextAlign.Center)
          .height(40)
          .layoutWeight(1)
          .borderRadius(20)
          .backgroundColor('#14FFFFFF')
          .onClick(() => this.cycleReaderMode())

        Row({ space: 6 }) {
          Text('下一章')
            .fontSize(13)
            .fontColor(this.hasNextChapter ? '#FFFFFF' : '#66FFFFFF')
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(14)
            .fontColor([this.hasNextChapter ? '#FFFFFF' : '#66FFFFFF'])
        }
        .height(40)
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .borderRadius(20)
        .backgroundColor(this.hasNextChapter ? '#14FFFFFF' : '#0DFFFFFF')
        .onClick(() => this.goNextChapter())
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: this.bottomSafeHeight + 14 })
    .backgroundColor('#99000000')
    .borderRadius({ topLeft: 20, topRight: 20 })
    .backgroundBlurStyle(BlurStyle.Thin)
    .transition(TransitionEffect.OPACITY
      .combine(TransitionEffect.translate({ y: 48 }))
      .animation({ duration: 250, curve: Curve.EaseInOut }))
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      this.bottomBarHeight = Number(newArea.height);
    })
  }

  private onZoomStopped(): void {
    if (this.isZoomed !== this.zoomScale > 1.0) {
      if (this.isPagedMode) {
        this.swiperInitialIndex = this.currentVisibleIndex;
      }
      this.isZoomed = this.zoomScale > 1.0;
    }
  }

  /** 热区标签：半透明黑底胶囊文字 */
  @Builder
  HotzoneLabel(label: string) {
    Text(label)
      .fontSize(14)
      .fontWeight(FontWeight.Bold)
      .fontColor('#FFFFFF')
      .backgroundColor('#99000000')
      .borderRadius(6)
      .padding({
        left: 10,
        right: 10,
        top: 4,
        bottom: 4
      })
  }

  /** 热区引导（测试用：每次启动展示）：滚动 → 国漫翻页 → 日漫翻页 → 点击关闭 */
  @Builder
  HotzoneHint() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.hotzoneHintStage === 1 || this.hotzoneHintStage === 2) {
        Row() {
          Column() {
            this.HotzoneLabel(this.hotzoneHintStage === 2 ? '下一页' : '上一页')
          }
          .layoutWeight(3)
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .backgroundColor('#33FF5A5F')
          .border({ width: 1, color: '#80FFFFFF' })

          Column() {
            this.HotzoneLabel('菜单')
          }
          .layoutWeight(4)
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .backgroundColor('#3344CCFF')
          .border({ width: 1, color: '#80FFFFFF' })

          Column() {
            this.HotzoneLabel(this.hotzoneHintStage === 2 ? '上一页' : '下一页')
          }
          .layoutWeight(3)
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .backgroundColor('#33FF5A5F')
          .border({ width: 1, color: '#80FFFFFF' })
        }
        .width('100%')
        .height('100%')
      } else {
        Column() {
          Column() {
            this.HotzoneLabel('上一屏')
          }
          .layoutWeight(3)
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 24 })
          .backgroundColor('#33FF5A5F')
          .border({ width: 1, color: '#80FFFFFF' })

          Column() {
            this.HotzoneLabel('菜单')
          }
          .layoutWeight(4)
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 24 })
          .backgroundColor('#3344CCFF')
          .border({ width: 1, color: '#80FFFFFF' })

          Column() {
            this.HotzoneLabel('下一屏')
          }
          .layoutWeight(3)
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 24 })
          .backgroundColor('#33FF5A5F')
          .border({ width: 1, color: '#80FFFFFF' })
        }
        .width('100%')
        .height('100%')
      }

      Text(this.hotzoneModeTitle())
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .backgroundColor('#99000000')
        .borderRadius(14)
        .padding({
          left: 12,
          right: 12,
          top: 6,
          bottom: 6
        })
        .margin({ top: this.topSafeHeight + 56 })

      Text(this.hotzoneHintCaption())
        .fontSize(12)
        .fontColor('#FFFFFF')
        .backgroundColor('#99000000')
        .borderRadius(12)
        .padding({
          left: 10,
          right: 10,
          top: 4,
          bottom: 4
        })
        .margin({ top: this.topSafeHeight + 96 })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Block)
    .zIndex(20)
    .onClick(() => {
      this.hotzoneHintStage++;
      if (this.hotzoneHintStage >= 3) {
        this.cache?.markReaderHotzoneHintSeen();
      }
    })
  }

  /** 原始触摸判定单击：避免平滑滚动动画期间 click 手势被滚动手势吞掉 */
  private handleReaderTouch(event: TouchEvent): void {
    if (event.touches.length > 1) {
      this.tapMoved = true;
      return;
    }
    if (event.type === TouchType.Down) {
      let t = event.touches[0];
      this.tapDownX = t.x;
      this.tapDownY = t.y;
      this.tapDownAt = Date.now();
      this.tapMoved = false;
    } else if (event.type === TouchType.Move) {
      let t = event.touches[0];
      if (Math.abs(t.x - this.tapDownX) > 10 || Math.abs(t.y - this.tapDownY) > 10) {
        this.tapMoved = true;
      }
    } else if (event.type === TouchType.Up) {
      if (this.tapMoved || Date.now() - this.tapDownAt > 350) {
        return;
      }
      let t = event.changedTouches.length > 0 ? event.changedTouches[0] : null;
      let x: number = t !== null ? t.x : this.tapDownX;
      let y: number = t !== null ? t.y : this.tapDownY;
      this.handleReaderTap(x, y);
    }
  }

  private handleReaderTap(x: number, y: number): void {
    // 缩放态严禁翻页热区，单击只切换工具栏
    if (!this.isZoomed) {
      let action: string = this.pageTurnAction(x, y);
      if (action === 'next') {
        this.turnPage(true);
        return;
      }
      if (action === 'prev') {
        this.turnPage(false);
        return;
      }
    }
    this.toggleControls();
  }

  /** 指示器阶段标题：0 滚动模式，1 翻页国漫(LTR)，2 翻页日漫(RTL) */
  private hotzoneModeTitle(): string {
    if (this.hotzoneHintStage === 0) {
      return '滚动模式 · 上/下翻屏';
    }
    if (this.hotzoneHintStage === 1) {
      return '翻页模式 · 国漫（LTR）';
    }
    return '翻页模式 · 日漫（RTL）';
  }

  private hotzoneHintCaption(): string {
    if (this.hotzoneHintStage === 0) {
      return '点击切换国漫翻页指示';
    }
    if (this.hotzoneHintStage === 1) {
      return '点击切换日漫翻页指示';
    }
    return '点击关闭';
  }

  /**
   * 单击热区（经典三区）：
   * - 翻页模式：左/右各 30% 翻页（RTL 镜像），中间 40% 呼出/收起工具栏；
   * - 滚动模式：上 30% 上一页、下 30% 下一页，中间 40% 工具栏；
   * - 缩放态由调用方直接跳过，返回 'menu'。
   */
  private pageTurnAction(x: number, y: number): string {
    if (this.pageWidth <= 0 || this.pageHeight <= 0) {
      return 'menu';
    }
    if (this.isPagedMode) {
      if (x < this.pageWidth * 0.3) {
        return this.isRtl ? 'next' : 'prev';
      }
      if (x > this.pageWidth * 0.7) {
        return this.isRtl ? 'prev' : 'next';
      }
      return 'menu';
    }
    if (y < this.pageHeight * 0.3) {
      return 'prev';
    }
    if (y > this.pageHeight * 0.7) {
      return 'next';
    }
    return 'menu';
  }

  private turnPage(next: boolean): void {
    if (this.restoreGuard) {
      return;
    }
    if (this.isPagedMode) {
      // direction 镜像下索引即自然页号，showNext/showPrevious 与阅读方向一致
      if (next) {
        this.swiperController.showNext();
      } else {
        this.swiperController.showPrevious();
      }
      return;
    }
    // 官方 Scroller.scrollPage：按当前滚动位置翻一屏（相对滚动，连续调用自然累计）
    this.listScroller.scrollPage({ next: next, animation: true });
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function ImageViewerPageBuilder() {
  ImageViewerPage();
}
