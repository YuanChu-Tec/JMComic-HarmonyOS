import { fileIo } from '@kit.CoreFileKit';
import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { UIContext } from '@kit.ArkUI';
import { ApiService } from './ApiService';
import { DownloadTask, DownloadStatus, IDownloadTaskJSON } from '../models/Album';
import { JmImageInfo, PictureData } from '../models/dto/ApiDto';
import { CacheManager } from '../common/CacheManager';
import { ComicLibrary, LibraryContext } from '../common/ComicLibrary';
import { DownloadNotifier, DownloadAggregateStats } from '../common/DownloadNotifier';

/** 加入下载队列的章节描述（详情页构建） */
export interface ChapterDownloadInfo {
  photoId: string;
  photoName: string;
  scrambleId: number;
}

/**
 * 下载服务（全局单例）
 *
 * 章节级任务队列：后台逐章下载，支持暂停/继续/删除，任务经 CacheManager 持久化
 * （应用重启后非终态任务恢复为已暂停，可手动继续，已下载文件按序号断点续传）。
 *
 * 图片管线：优先复用阅读器已解码缓存 → 网络拉取原图 → scramble 解码还原 →
 * 重编码 PNG 落盘 → 回写解码缓存。
 *
 * 图片落盘由 ComicLibrary 统一管理：filesDir/JMComic/library/{专辑}_{ID}/{章节}_{photoId}/{序号}.png
 * 下载器只登记任务清单并标记「已下载」，不再自己复制或落盘图片。
 *
 * 专辑全部章节完成时经 DownloadNotifier 发布通知并 toast 提醒；
 * 导出 zip 由下载管理页手动触发（见 common/ZipExporter）。
 */
export class DownloadService {
  private static instance: DownloadService | null = null;
  private static initPromise: Promise<DownloadService> | null = null;

  private tasks: Map<string, DownloadTask> = new Map();
  private running: boolean = false;
  /** 任务状态变化监听器列表（下载管理页等注册；组件销毁须移除，防泄漏与悬挂回调） */
  private taskUpdatedListeners: (() => void)[] = [];
  private cache: CacheManager | null = null;
  private library: ComicLibrary | null = null;
  // ── 后台长时任务（DATA_TRANSFER + 实况通知）状态 ──
  /** 连续任务 ID（startBackgroundRunning 返回；<0 表示未申请） */
  private bgTaskId: number = -1;
  private bgStarting: boolean = false;
  /** 用户划掉实况通知触发 continuousTaskCancel 后置位：同步暂停全部任务，恢复下载时复位 */
  private bgUserCancelled: boolean = false;
  private cancelListenerRegistered: boolean = false;

  private constructor() {
  }

  /** 获取全局单例（首次调用时初始化下载目录与任务缓存恢复） */
  static getInstance(): Promise<DownloadService> {
    if (DownloadService.instance !== null) {
      return Promise.resolve(DownloadService.instance);
    }
    if (DownloadService.initPromise === null) {
      DownloadService.initPromise = (async (): Promise<DownloadService> => {
        let svc = new DownloadService();
        await svc.init();
        DownloadService.instance = svc;
        return svc;
      })();
    }
    return DownloadService.initPromise;
  }

  private async init(): Promise<void> {
    this.library = await ComicLibrary.getInstance();
    await this.initCache();
  }

  /** 从缓存恢复任务；非终态任务恢复为已暂停（等待手动继续） */
  private async initCache(): Promise<void> {
    this.cache = await CacheManager.getInstance();
    let raw = this.cache.loadDownloadTasks();
    try {
      let items = JSON.parse(raw) as IDownloadTaskJSON[];
      for (let item of items) {
        let task = DownloadTask.fromJSON(item);
        if (task.status === DownloadStatus.DOWNLOADING || task.status === DownloadStatus.QUEUED) {
          task.status = DownloadStatus.PAUSED;
        }
        this.tasks.set(task.taskId, task);
      }
    } catch {
      // 缓存内容异常时忽略，视为空任务列表
    }
  }

  /** 同步任务到缓存 */
  syncToCache(): void {
    if (!this.cache) return;
    let items: IDownloadTaskJSON[] = [];
    this.tasks.forEach((task) => items.push(task.toJSON()));
    this.cache.saveDownloadTasks(JSON.stringify(items));
  }

  /** 注册任务状态变化监听；卸载时须以同一引用调 removeTaskUpdatedListener */
  addTaskUpdatedListener(listener: () => void): void {
    if (this.taskUpdatedListeners.indexOf(listener) < 0) {
      this.taskUpdatedListeners.push(listener);
    }
  }

  removeTaskUpdatedListener(listener: () => void): void {
    let idx = this.taskUpdatedListeners.indexOf(listener);
    if (idx >= 0) {
      this.taskUpdatedListeners.splice(idx, 1);
    }
  }

  /** 获取所有任务（副本，供 UI 使用） */
  getTasks(): DownloadTask[] {
    let list: DownloadTask[] = [];
    this.tasks.forEach((task) => list.push(task));
    return list;
  }

  /**
   * 将整本漫画的全部章节批量加入下载队列（已存在的章节任务自动跳过）
   * @returns 新增的任务数
   */
  addAlbumTasks(albumId: number, albumName: string, chapters: ChapterDownloadInfo[]): number {
    let added = 0;
    // 本地章节目录已不存在（如导出后自动清理过）时，已完成任务重置为待下载，支持重新下载
    let filesMissing = !fileIo.accessSync(`${this.getAlbumDir(albumId, albumName)}/chapters`);
    for (let ch of chapters) {
      let taskId = `${albumId}_${ch.photoId}`;
      let existing = this.tasks.get(taskId);
      if (existing) {
        if (filesMissing && (existing.status as string) === (DownloadStatus.DONE as string)) {
          existing.status = DownloadStatus.QUEUED;
          existing.completedImages = 0;
          existing.errorMsg = '';
          added++;
        }
        continue;
      }
      let task = new DownloadTask();
      task.taskId = taskId;
      task.albumId = albumId;
      task.albumName = albumName;
      task.photoId = ch.photoId;
      task.chapterName = ch.photoName;
      task.scrambleId = ch.scrambleId;
      task.status = DownloadStatus.QUEUED;
      task.addTime = Date.now();
      this.tasks.set(taskId, task);
      added++;
    }
    if (added > 0) {
      // 专辑加入了新章节，此前"已导出"的压缩包不再完整，重置导出状态
      this.cache?.setAlbumExported(albumId, false);
      this.notifyUpdate();
      this.processQueue();
    }
    return added;
  }

  /** 删除整本漫画的下载任务与本地已下载文件（下载管理页专辑删除/管理态批量删除用） */
  deleteAlbumTasks(albumId: number, albumName: string): void {
    let ids: string[] = [];
    let photoIds: string[] = [];
    this.tasks.forEach((task: DownloadTask) => {
      if (task.albumId === albumId) {
        // 正在下载的先置暂停，让执行循环在当前图片后停下
        if (task.status === DownloadStatus.DOWNLOADING) {
          task.status = DownloadStatus.PAUSED;
        }
        ids.push(task.taskId);
        photoIds.push(task.photoId);
      }
    });
    for (let id of ids) {
      this.tasks.delete(id);
    }
    if (ids.length > 0) {
      this.notifyUpdate();
      this.processQueue();
    }
    // 连带删除统一仓库中该专辑的图片与清单
    this.library?.removeAlbum(albumId, albumName);
  }

  /** 仅删除整本漫画的仓库图片，保留实体与任务记录（「导出成功后自动删除下载缓存」设置开启时调用） */
  deleteAlbumFiles(albumId: number, albumName: string): void {
    this.library?.removeAlbumImages(albumId, albumName);
  }

  /** 暂停任务（当前正在下载的图片完成后停下，进度已持久化） */
  pauseTask(taskId: string): void {
    let task = this.tasks.get(taskId);
    if (task && task.status === DownloadStatus.DOWNLOADING) {
      task.status = DownloadStatus.PAUSED;
      this.notifyUpdate();
    }
  }

  /** 继续任务（已暂停/失败的任务重新排队，已下载文件按序号断点续传） */
  resumeTask(taskId: string): void {
    let task = this.tasks.get(taskId);
    if (task && (task.status === DownloadStatus.PAUSED || task.status === DownloadStatus.ERROR)) {
      task.status = DownloadStatus.QUEUED;
      task.errorMsg = '';
      this.notifyUpdate();
      this.processQueue();
    }
  }

  /** 删除任务记录（已下载的图片文件保留，供后续导出） */
  removeTask(taskId: string): void {
    let task = this.tasks.get(taskId);
    if (task && task.status === DownloadStatus.DOWNLOADING) {
      task.status = DownloadStatus.PAUSED;
    }
    this.tasks.delete(taskId);
    this.notifyUpdate();
    this.processQueue();
  }

  /** 处理下载队列（串行逐章执行） */
  private async processQueue(): Promise<void> {
    if (this.running) return;
    this.running = true;

    try {
      while (this.hasPendingTasks()) {
        let task = this.getNextQueuedTask();
        if (!task) break;

        task.status = DownloadStatus.DOWNLOADING;
        this.notifyUpdate();

        try {
          await this.executeDownload(task);
          if ((task.status as string) === (DownloadStatus.DOWNLOADING as string)) {
            task.status = DownloadStatus.DONE;
            this.notifyUpdate();
            if (this.isAlbumAllDone(task.albumId)) {
              let count = this.albumTaskCount(task.albumId);
              await DownloadNotifier.notifyAlbumDone(task.albumId, task.albumName, count);
              this.toastAlbumDone(task.albumName);
            }
          } else if (!this.hasActiveAlbumTasks(task.albumId)) {
            await DownloadNotifier.cancelAlbumProgress(task.albumId);
          }
        } catch (err) {
          if ((task.status as string) !== (DownloadStatus.PAUSED as string)) {
            task.status = DownloadStatus.ERROR;
            task.errorMsg = (err as Error).message || '未知错误';
            this.notifyUpdate();
            await DownloadNotifier.notifyTaskError(task.albumId, task.albumName, task.chapterName, task.errorMsg);
          } else if (!this.hasActiveAlbumTasks(task.albumId)) {
            await DownloadNotifier.cancelAlbumProgress(task.albumId);
          }
        }
        // 注意：单个章节被暂停/删除后不再 break——继续处理其余排队章节。
        // 旧实现在此 break，暂停/删除正在下载的章节会让整个队列停摆，
        // 表现为「通知写着下载中，实际没有在下」（2026-11-26 修复）
      }
    } finally {
      // 队列排空立即释放长时任务，实况通知随之撤销（先 flush 确保完成通知已发出）
      if (!this.hasPendingTasks()) {
        await this.stopBackgroundTask();
      }
      this.running = false;
      if (this.hasPendingTasks()) {
        this.processQueue();
      }
    }
  }

  // ═══════════════════════════════════════════════════════
  // 后台长时任务（DATA_TRANSFER）+ 实况进度通知
  // 硬约束（SDK 声明实证，2026-11-26）：三方不能自建实况通知，只能申请长时任务由系统代建，
  // 之后用返回的同一通知 ID 发布更新刷新进度；用户划掉实况通知会连带取消长时任务。
  // ═══════════════════════════════════════════════════════

  /** 申请长时任务（幂等）：申请成功后系统代建实况通知，进度经 DownloadNotifier 同 ID 更新 */
  private async ensureBackgroundRunning(): Promise<void> {
    if (this.bgTaskId >= 0 || this.bgStarting) return;
    this.bgUserCancelled = false;
    this.bgStarting = true;
    try {
      let context = getContext() as common.UIAbilityContext;
      // 通知授权：首次下载弹系统授权框；拒绝后发布静默失败，不影响下载本身
      await DownloadNotifier.ensureNotificationEnabled();

      let info: wantAgent.WantAgentInfo = {
        wants: [{
          bundleName: context.abilityInfo.bundleName,
          abilityName: context.abilityInfo.name
        }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.CONSTANT_FLAG]
      };
      let agent = await wantAgent.getWantAgent(info);
      // 返回对象带 slotType/contentType/notificationId/continuousTaskId，是实况进度更新的键
      let taskNotification: backgroundTaskManager.ContinuousTaskNotification =
        await backgroundTaskManager.startBackgroundRunning(context, ['dataTransfer'], agent);
      this.bgTaskId = taskNotification.continuousTaskId ?? -1;
      DownloadNotifier.setLiveTaskNotification(
        taskNotification.notificationId,
        taskNotification.slotType,
        taskNotification.contentType
      );
      this.registerCancelListener();
      console.info(`[DownloadService] background running started, notificationId=${taskNotification.notificationId}`);
    } catch (e) {
      console.warn('[DownloadService] start background running failed: ' + JSON.stringify(e));
    } finally {
      this.bgStarting = false;
    }
  }

  /** 监听长时任务被取消（用户划掉实况通知）：同步暂停全部任务，避免「通知已撤、下载照跑」 */
  private registerCancelListener(): void {
    if (this.cancelListenerRegistered) return;
    this.cancelListenerRegistered = true;
    try {
      backgroundTaskManager.on('continuousTaskCancel', (info: backgroundTaskManager.ContinuousTaskCancelInfo) => {
        if (DownloadNotifier.liveNotificationId < 0) {
          return; // 本应用当前没有在册的长时任务，忽略（防御其他场景的事件）
        }
        console.info('[DownloadService] continuous task canceled by user: ' + JSON.stringify(info));
        this.bgTaskId = -1;
        DownloadNotifier.clearLiveTaskNotification();
        this.bgUserCancelled = true;
        this.pauseAllForTaskCancel();
      });
    } catch (e) {
      this.cancelListenerRegistered = false;
      console.warn('[DownloadService] register cancel listener failed: ' + JSON.stringify(e));
    }
  }

  /** 用户取消后台任务后的状态同步：全部非终态任务置暂停，可从下载管理页手动继续 */
  private pauseAllForTaskCancel(): void {
    let changed = false;
    this.tasks.forEach((task: DownloadTask) => {
      if (task.status === DownloadStatus.DOWNLOADING || task.status === DownloadStatus.QUEUED) {
        task.status = DownloadStatus.PAUSED;
        changed = true;
      }
    });
    if (changed) {
      this.notifyUpdate();
    }
  }

  /** 释放长时任务（队列排空时调用）；先等待通知串行队列排空再撤销实况通知 */
  private async stopBackgroundTask(): Promise<void> {
    if (this.bgTaskId < 0 && DownloadNotifier.liveNotificationId < 0) return;
    await DownloadNotifier.flush();
    if (this.hasPendingTasks() || (this.bgTaskId < 0 && DownloadNotifier.liveNotificationId < 0)) {
      return;
    }
    let taskId = this.bgTaskId;
    this.bgTaskId = -1;
    DownloadNotifier.clearLiveTaskNotification();
    let context = getContext() as common.UIAbilityContext;
    try {
      if (taskId >= 0) {
        // 与 string[] 形式 startBackgroundRunning 配对的是带 continuousTaskId 的 stop（API 15+）
        await backgroundTaskManager.stopBackgroundRunning(context, taskId);
      } else {
        await backgroundTaskManager.stopBackgroundRunning(context);
      }
    } catch (e) {
      console.warn('[DownloadService] stop background running failed: ' + JSON.stringify(e));
    }
  }

  /** 构建当前专辑汇总进度快照（按章节加权平滑计算，避免排队章节未拉取页数时百分比跳变） */
  private buildProgressStats(current: DownloadTask): DownloadAggregateStats {
    let totalChapters = 0;
    let doneChapters = 0;
    let weighted = 0;
    this.tasks.forEach((task: DownloadTask) => {
      if (task.albumId !== current.albumId) return;
      totalChapters++;
      if (task.status === DownloadStatus.DONE) {
        doneChapters++;
        weighted += 1;
      } else if (task.taskId === current.taskId && task.totalImages > 0) {
        weighted += Math.min(task.completedImages / task.totalImages, 1);
      }
    });
    let percent = totalChapters > 0 ? Math.floor((weighted / totalChapters) * 100) : 0;
    return {
      totalChapters: Math.max(totalChapters, 1),
      doneChapters: doneChapters,
      currentImages: current.completedImages,
      currentTotalImages: current.totalImages,
      percent: percent,
      currentChapter: current.chapterName
    };
  }

  /** 实际执行下载一个章节的所有图片（失败时抛出，由队列标记 ERROR） */
  private async executeDownload(task: DownloadTask): Promise<void> {
    let apiService = ApiService.getInstance();

    // 1. 获取图片列表（含真实 scramble_id）
    let pictureData: PictureData = await apiService.getChapterPictures(task.photoId, task.scrambleId);
    let images: JmImageInfo[] = pictureData.pictures.images;
    let scrambleId: number = pictureData.pictures.scramble_id || task.scrambleId;
    // 与阅读器用同一份元数据构造上下文，命中同一份仓库文件
    let imgNames: string[] = [];
    for (let img of images) {
      imgNames.push(img.img_name);
    }
    let ctx: LibraryContext = {
      albumId: task.albumId,
      albumName: task.albumName,
      photoId: task.photoId,
      chapterName: task.chapterName,
      scrambleId: scrambleId,
      fingerprint: ComicLibrary.chapterFingerprint(scrambleId, imgNames),
      imgNames: imgNames,
    } as LibraryContext;
    task.totalImages = images.length;
    // 先预扫本地仓库（阅读缓存/已下载文件），计算真正缺失的图片索引
    let missingIndices: number[] = [];
    if (this.library) {
      for (let i = 0; i < images.length; i++) {
        if (!this.library.hasImage(ctx, i)) {
          missingIndices.push(i);
        }
      }
    } else {
      for (let i = 0; i < images.length; i++) {
        missingIndices.push(i);
      }
    }
    task.completedImages = images.length - missingIndices.length;
    this.notifyUpdate();

    // 全部图片已命中阅读缓存：跳过长时任务与进度通知，直接提交并标记为已下载
    if (missingIndices.length === 0) {
      if (this.library) {
        this.library.commitChapter(ctx);
        this.library.markDownloaded(ctx);
      }
      return;
    }

    if ((task.status as string) === (DownloadStatus.PAUSED as string)) {
      return;
    }
    // 确有缺失图片需要网络拉取时才按需申请长时任务
    await this.ensureBackgroundRunning();
    if ((task.status as string) === (DownloadStatus.PAUSED as string)) {
      return;
    }

    DownloadNotifier.notifyAggregateProgress(task.albumId, task.albumName,
      this.buildProgressStats(task), true);

    // 2. 逐张下载缺失图片并落盘
    for (let idx of missingIndices) {
      if ((task.status as string) === (DownloadStatus.PAUSED as string)) {
        break;
      }

      let img: JmImageInfo = images[idx];
      task.currentImageName = img.img_name;
      this.notifyUpdate();

      try {
        await this.downloadImage(ctx, idx, img);
        task.completedImages++;
        this.notifyUpdate();
        // 实况/普通进度通知：节流在通知器内部
        DownloadNotifier.notifyAggregateProgress(task.albumId, task.albumName,
          this.buildProgressStats(task), false);
      } catch (err) {
        console.error(`[DownloadService] image failed: ${img.img_name}, ${(err as Error).message}`);
        // 单张失败不中断整体，继续下一张
      }
    }

    // 全部完成后：提交章节元数据（标记这组 PNG 已对应最新内容）+ 登记手动下载（永不自动清理）
    if (task.completedImages === task.totalImages && this.library) {
      this.library.commitChapter(ctx);
      this.library.markDownloaded(ctx);
    }

    // 缺页校验：仍有未落盘的图片时标记失败（用户点「继续」可断点补齐），避免静默产出空包/缺页包
    if ((task.status as string) === (DownloadStatus.DOWNLOADING as string)
      && task.totalImages > 0 && task.completedImages < task.totalImages) {
      throw new Error(`有 ${task.totalImages - task.completedImages} 张图片下载失败`);
    }
  }

  /**
   * 下载单张图片：只委托统一仓库。
   * 仓库内部完成「查本地 → 网络拉取 → scramble 还原 → PNG 落盘 → 记录清单」，
   * 同一图片与阅读/导出共用唯一物理副本，且并发请求自动合并。
   */
  private async downloadImage(ctx: LibraryContext, index: number, img: JmImageInfo): Promise<void> {
    if (!this.library) {
      throw new Error('图片仓库未初始化');
    }
    await this.library.ensureImage(ctx, index, img);
  }

  /** 专辑根目录（兼容旧调用：实际目录由统一仓库管理） */
  getAlbumDir(albumId: number, albumName: string): string {
    return ComicLibrary.albumDir(albumId, albumName);
  }

  /** 专辑章节任务是否已全部完成（至少有一个任务才算） */
  private isAlbumAllDone(albumId: number): boolean {
    let total = 0;
    let allDone = true;
    this.tasks.forEach((task: DownloadTask) => {
      if (task.albumId === albumId) {
        total++;
        if (task.status !== DownloadStatus.DONE) {
          allDone = false;
        }
      }
    });
    return total > 0 && allDone;
  }

  private albumTaskCount(albumId: number): number {
    let total = 0;
    this.tasks.forEach((task: DownloadTask) => {
      if (task.albumId === albumId) total++;
    });
    return total;
  }

  /** 专辑下载完成的应用内 toast（经全局 UIContext，服务层无页面上下文） */
  private toastAlbumDone(albumName: string): void {
    let uiContext = AppStorage.get<UIContext>('globalUIContext') ?? null;
    if (!uiContext) return;
    try {
      uiContext.getPromptAction().showToast({
        message: `《${albumName}》下载完成，可到「下载管理」导出压缩包`,
        duration: 3000
      });
    } catch (e) {
      console.warn('[DownloadService] toast error: ' + JSON.stringify(e));
    }
  }

  private notifyUpdate(): void {
    this.syncToCache();
    for (let listener of this.taskUpdatedListeners) {
      listener();
    }
  }

  private hasPendingTasks(): boolean {
    for (let task of this.tasks.values()) {
      if (task.status === DownloadStatus.QUEUED) return true;
    }
    return false;
  }

  private hasActiveAlbumTasks(albumId: number): boolean {
    for (let task of this.tasks.values()) {
      if (task.albumId === albumId
        && (task.status === DownloadStatus.QUEUED || task.status === DownloadStatus.DOWNLOADING)) {
        return true;
      }
    }
    return false;
  }

  private getNextQueuedTask(): DownloadTask | null {
    for (let task of this.tasks.values()) {
      if (task.status === DownloadStatus.QUEUED) return task;
    }
    return null;
  }

  /** 清理文件名中的非法字符（目录/文件名统一入口） */
  static sanitizeFileName(name: string): string {
    return name.replace(/[\/\\:*?"<>|]/g, '_').trim();
  }
}
