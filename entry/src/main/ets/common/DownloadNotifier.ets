import { common, wantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';

/** 全局下载汇总进度快照（DownloadService 构建传入），实况/进度通知内容来源 */
export interface DownloadAggregateStats {
  /** 当前专辑章节总数 */
  totalChapters: number;
  /** 当前专辑已完成章节数 */
  doneChapters: number;
  /** 当前章节已落盘图片数 */
  currentImages: number;
  /** 当前章节图片总数 */
  currentTotalImages: number;
  /** 平滑计算后的总进度百分比（0–100） */
  percent: number;
  /** 当前正在下载的章节名 */
  currentChapter: string;
}

/**
 * 下载系统通知（静默形态：仅通知栏展示，不弹窗打断，点击回到应用）
 *
 * 后台下载口径：DownloadService 申请长时任务（DATA_TRANSFER）成功后，
 * 系统代建实况（Live View）通知——三方不能自建实况，只能用返回的同一通知 ID
 * 配合对应 slotType/contentType 发布更新刷新进度；不支持实况或无长时任务时，
 * 自动回退为带 downloadTemplate 进度条的普通通知。
 * 进度更新按最低间隔节流，避免逐图刷新。
 */
export class DownloadNotifier {
  private static wantAgentObj: object | null = null;
  private static lastProgressTick: number = 0;
  private static readonly THROTTLE_MS = 1000;
  /** 长时任务实况通知 ID（申请成功后写入；<0 表示无实况任务，进度走普通通知兜底） */
  static liveNotificationId: number = -1;
  private static liveSlotType: notificationManager.SlotType | null = null;
  private static liveContentType: notificationManager.ContentType | null = null;
  private static templateSupported: boolean | null = null;

  /** 记录长时任务返回的实况通知上下文 */
  static setLiveTaskNotification(
    notificationId: number,
    slotType: notificationManager.SlotType,
    contentType: notificationManager.ContentType
  ): void {
    DownloadNotifier.liveNotificationId = notificationId;
    DownloadNotifier.liveSlotType = slotType;
    DownloadNotifier.liveContentType = contentType;
    DownloadNotifier.lastProgressTick = 0;
  }

  /** 清空长时任务实况通知上下文 */
  static clearLiveTaskNotification(): void {
    DownloadNotifier.liveNotificationId = -1;
    DownloadNotifier.liveSlotType = null;
    DownloadNotifier.liveContentType = null;
    DownloadNotifier.lastProgressTick = 0;
  }

  private static async ensureWantAgent(): Promise<object | null> {
    if (DownloadNotifier.wantAgentObj) {
      return DownloadNotifier.wantAgentObj;
    }
    try {
      let context = getContext() as common.UIAbilityContext;
      let info: wantAgent.WantAgentInfo = {
        wants: [{
          bundleName: context.abilityInfo.bundleName,
          abilityName: context.abilityInfo.name
        }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.CONSTANT_FLAG]
      };
      DownloadNotifier.wantAgentObj = await wantAgent.getWantAgent(info);
    } catch (e) {
      console.warn('[DownloadNotifier] wantAgent error: ' + JSON.stringify(e));
    }
    return DownloadNotifier.wantAgentObj;
  }

  private static async checkTemplateSupport(): Promise<boolean> {
    if (DownloadNotifier.templateSupported !== null) {
      return DownloadNotifier.templateSupported;
    }
    try {
      DownloadNotifier.templateSupported = await notificationManager.isSupportTemplate('downloadTemplate');
    } catch (e) {
      console.warn('[DownloadNotifier] isSupportTemplate error: ' + JSON.stringify(e));
      DownloadNotifier.templateSupported = true;
    }
    return DownloadNotifier.templateSupported;
  }

  /** 普通通知 id：按专辑隔离，同一专辑的进度/完成通知互相覆盖 */
  private static id(albumId: number): number {
    return 200000 + albumId;
  }

  /** 发布通知；系统未授权等场景静默失败，不影响下载本身 */
  private static async publish(request: notificationManager.NotificationRequest): Promise<boolean> {
    try {
      let agent = await DownloadNotifier.ensureWantAgent();
      if (agent) {
        request.wantAgent = agent as Record<string, Object>;
      }
      await notificationManager.publish(request);
      return true;
    } catch (e) {
      console.warn('[DownloadNotifier] publish error: ' + JSON.stringify(e));
      return false;
    }
  }

  /** 全局汇总进度（实况/普通进度条通知自动适配），按最低间隔节流 */
  static notifyAggregateProgress(
    albumId: number,
    albumName: string,
    stats: DownloadAggregateStats,
    force: boolean = false
  ): void {
    let now = Date.now();
    if (!force && now - DownloadNotifier.lastProgressTick < DownloadNotifier.THROTTLE_MS) {
      return;
    }
    DownloadNotifier.lastProgressTick = now;

    // 进行中钳位在 [0, 99]，避免 99.6% 四舍五入为 100 导致系统提前隐藏进度条
    let percent = Math.max(0, Math.min(100, Math.floor(stats.percent)));
    if (stats.doneChapters < stats.totalChapters && percent >= 100) {
      percent = 99;
    }

    let title = `正在下载：${albumName}`;
    let pagePart = stats.currentTotalImages > 0
      ? `${stats.currentImages}/${stats.currentTotalImages} 页`
      : '准备中';
    let detail = stats.totalChapters > 1
      ? `第 ${Math.min(stats.doneChapters + 1, stats.totalChapters)}/${stats.totalChapters} 章 · ${pagePart} · ${percent}%`
      : `${stats.currentChapter} · ${pagePart} · ${percent}%`;

    DownloadNotifier.publishProgress(albumId, title, detail, percent);
  }

  private static async publishProgress(
    albumId: number,
    title: string,
    detail: string,
    percent: number
  ): Promise<void> {
    let supportTemplate = await DownloadNotifier.checkTemplateSupport();
    let template: notificationManager.NotificationTemplate | undefined = supportTemplate ? {
      name: 'downloadTemplate',
      data: {
        title: title,
        fileName: detail,
        progressValue: percent
      }
    } : undefined;

    let isLive = DownloadNotifier.liveNotificationId >= 0
      && DownloadNotifier.liveContentType === notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW;

    if (isLive) {
      try {
        let liveReq: notificationManager.NotificationRequest = {
          id: DownloadNotifier.liveNotificationId,
          notificationSlotType: DownloadNotifier.liveSlotType ?? notificationManager.SlotType.LIVE_VIEW,
          template: template,
          content: {
            notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
            systemLiveView: {
              typeCode: 8,
              title: title,
              text: detail,
              additionalText: `${percent}%`,
              capsule: {
                title: `${percent}%`
              },
              progress: {
                maxValue: 100,
                currentValue: percent,
                isPercentage: true
              }
            }
          }
        };
        let ok = await DownloadNotifier.publish(liveReq);
        if (ok) return;
      } catch (e) {
        console.warn('[DownloadNotifier] build live progress req error: ' + JSON.stringify(e));
      }
    }

    try {
      let normalReq: notificationManager.NotificationRequest = {
        id: DownloadNotifier.liveNotificationId >= 0 ? DownloadNotifier.liveNotificationId : DownloadNotifier.id(albumId),
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        template: template,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: detail,
            additionalText: `${percent}%`
          }
        }
      };
      await DownloadNotifier.publish(normalReq);
    } catch (e) {
      console.warn('[DownloadNotifier] build progress req error: ' + JSON.stringify(e));
    }
  }

  /** 专辑全部章节下载完成通知（独立于实况通知 ID，不被进度刷新覆盖） */
  static notifyAlbumDone(albumId: number, albumName: string, totalChapters: number): void {
    try {
      let req: notificationManager.NotificationRequest = {
        id: DownloadNotifier.id(albumId),
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: `下载完成：${albumName}`,
            text: `共 ${totalChapters} 个章节，可到「下载管理」导出压缩包`,
            additionalText: '完成'
          }
        }
      };
      DownloadNotifier.publish(req);
    } catch (e) {
      console.warn('[DownloadNotifier] build done req error: ' + JSON.stringify(e));
    }
  }

  /** 单章节下载失败通知 */
  static notifyTaskError(albumId: number, albumName: string, chapterName: string, msg: string): void {
    try {
      let req: notificationManager.NotificationRequest = {
        id: DownloadNotifier.id(albumId),
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: `下载失败：${albumName}`,
            text: `${chapterName}：${msg}`,
            additionalText: '失败'
          }
        }
      };
      DownloadNotifier.publish(req);
    } catch (e) {
      console.warn('[DownloadNotifier] build error req error: ' + JSON.stringify(e));
    }
  }
}
