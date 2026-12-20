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

interface ForumModeItem {
  key: string;
  label: string;
}


// ═══════════════════════════════════════════
// 讨论区
// ═══════════════════════════════════════════
@Component
export struct ForumPage {
  @State comments: CommentInfo[] = [];
  @State isLoading: boolean = true;
  @State isLoadingMore: boolean = false;
  @State currentPage: number = 1;
  @State totalComments: number = 0;
  @State hasMore: boolean = true;
  @State currentMode: string = COMMENT_MODE_ALL;
  @State loadFailed: boolean = false;
  /** 下拉刷新指示器：用户显式拉取，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 切回讨论区时递增，按新的 TTL 重新判断 */
  @StorageProp('feedRefreshTick') @Watch('onFeedRefreshTick') feedRefreshTick: number = 0;
  private apiService: ApiService = ApiService.getInstance();

  private modes: ForumModeItem[] = [
    { key: COMMENT_MODE_ALL, label: COMMENT_MODE_NAME_MAP[COMMENT_MODE_ALL] } as ForumModeItem,
    { key: COMMENT_MODE_MANHUA, label: COMMENT_MODE_NAME_MAP[COMMENT_MODE_MANHUA] } as ForumModeItem,
    { key: COMMENT_MODE_CHAT, label: COMMENT_MODE_NAME_MAP[COMMENT_MODE_CHAT] } as ForumModeItem,
  ];

  private cache: CacheManager | null = null;
  private repo: DataRepository = DataRepository.getInstance();
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 讨论区 Tab 自己的导航栈 */
  pathStack: NavPathStack = new NavPathStack();

  async aboutToAppear(): Promise<void> {
    this.cache = await CacheManager.getInstance();
    await this.loadComments();
  }

  onFeedRefreshTick(): void {
    if (this.isLoading || this.isLoadingMore) return;
    this.loadComments();
  }

  /** 论坛评论按模式分别缓存，ownerId 固定为 forum */
  private renderFromStore(): boolean {
    if (!this.cache) return false;
    let comments: CommentInfo[] = [];
    let total = 0;
    for (let page of this.cache.getCommentPages(this.currentMode, 'forum')) {
      let entry = this.cache.loadCommentPage(this.currentMode, 'forum', page);
      if (entry === null) continue;
      total = Math.max(total, entry.total);
      let raws = JSON.parse(entry.data) as CommentInfoRaw[];
      for (let raw of raws) {
        comments.push(parseCommentRaw(raw));
      }
    }
    // 本地没有这个模式的数据时不覆盖屏上评论：切模式时旧评论留到新数据落库，
    // 否则 comments 被清空，就会退回整页加载态
    if (comments.length > 0) {
      this.comments = comments;
    }
    if (total > 0) {
      this.totalComments = total;
    }
    this.hasMore = this.comments.length < this.totalComments;
    return comments.length > 0;
  }

  async loadComments(): Promise<void> {
    this.loadFailed = false;
    // 1. 本地优先
    if (this.renderFromStore()) {
      this.isLoading = false;
      return;
    }
    // 2. 本地缺失才走网络
    // 只有页面上还没有评论（首次启动）才进加载态；切模式时已有内容静默替换
    this.isLoading = this.comments.length === 0;
    try {
      let page = this.currentPage;
      // 走到这里说明本地没有可用数据（renderFromStore 用 TTL 判断过），强制下载
      let snap = await this.repo.get<CommentPageSnapshot>('commentPage',
        CommentPageProvider.key(this.currentMode, FORUM_OWNER_ID, page), DataPolicy.RefreshBlocking);
      if (!this.renderFromStore() && snap !== null) {
        this.totalComments = snap.total;
        this.comments = snap.comments;
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[ForumPage] loadComments error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.isLoading = false;
    }
  }

  async loadMoreComments(): Promise<void> {
    if (!this.hasMore || this.isLoadingMore) return;
    this.loadFailed = false;
    let page = this.currentPage + 1;
    // 本地已有这一页（未过期）就直接用，不再请求
    if (this.cache !== null
      && this.cache.loadCommentPage(this.currentMode, FORUM_OWNER_ID, page) !== null) {
      this.currentPage = page;
      this.renderFromStore();
      return;
    }
    this.isLoadingMore = true;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>('commentPage',
        CommentPageProvider.key(this.currentMode, FORUM_OWNER_ID, page), DataPolicy.RefreshBlocking);
      if (snap === null) {
        return;
      }
      this.currentPage = page;
      if (!this.renderFromStore()) {
        this.comments = this.comments.concat(snap.comments);
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[ForumPage] loadMoreComments error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.isLoadingMore = false;
    }
  }

  async onModeChange(mode: string): Promise<void> {
    if (this.currentMode === mode) return;
    this.currentMode = mode;
    this.currentPage = 1;
    // 不清 comments：旧模式的评论留在屏上，新模式落库后由 renderFromStore 整体替换
    this.hasMore = true;
    await this.loadComments();
  }

  /**
   * 下拉刷新：当前模式的评论从第一页重拉。
   * 不走 TTL，也不清 this.comments：旧内容留在屏上，落库后由 renderFromStore 整体替换。
   * 旧分页整批作废，否则新第 1 页会和旧分页拼出重复条目（ForEach 用 comment.id 做 key）。
   */
  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      this.isRefreshing = false;
      return;
    }
    this.isPulling = true;
    try {
      // 旧分页整批作废，否则新第 1 页会和旧分页拼出重复条目
      this.cache?.clearCommentPages(this.currentMode, FORUM_OWNER_ID);
      this.repo.clearType('commentPage');
      let snap = await this.repo.get<CommentPageSnapshot>('commentPage',
        CommentPageProvider.key(this.currentMode, FORUM_OWNER_ID, 1), DataPolicy.RefreshBlocking);
      this.currentPage = 1;
      if (snap !== null) {
        this.totalComments = snap.total;
      }
      if (!this.renderFromStore() && snap !== null) {
        this.comments = snap.comments;
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[ForumPage] pull refresh error:', JSON.stringify(err));
      ErrorCenter.toast('刷新失败，已保留本地内容');
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  build() {
    Navigation(this.pathStack) {
      NavDestination() {
        Column() {
      // ── 模式筛选栏 ──
      Row() {
        ForEach(this.modes, (item: ForumModeItem) => {
          Text(item.label)
            .fontSize(13)
            .fontColor(this.currentMode === item.key ? $r('app.color.brand') : $r('app.color.text_secondary'))
            .fontWeight(this.currentMode === item.key ? FontWeight.Bold : FontWeight.Normal)
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .backgroundColor(this.currentMode === item.key ? $r('app.color.brand_bg') : $r('app.color.bg_page'))
            .borderRadius(14)
            .margin({ right: 8 })
            .onClick(() => this.onModeChange(item.key))
        })

        Blank()

        Text(`${this.totalComments} 条`)
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .backgroundColor($r('app.color.bg_card'))

      // ── 评论列表 ──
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
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.comments.length === 0 && this.loadFailed) {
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
            .onClick(() => this.loadComments())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.comments.length === 0) {
        Column() {
          Text('暂无评论')
            .fontSize(16)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Refresh({ refreshing: $$this.isRefreshing }) {
        Scroll() {
          Column() {
            ForEach(this.comments, (comment: CommentInfo, index: number) => {
              CommentItemComponent({
                comment: comment,
                index: index + 1,
                onSendReply: this.handleSendReply,
              })
                .margin({ top: 8, left: 12, right: 12 })
            }, (comment: CommentInfo) => comment.id)

            if (this.isLoadingMore) {
              Row() {
                LoadingProgress()
                  .width(24)
                  .height(24)
                  .color($r('app.color.brand'))
                Text('加载更多...')
                  .fontSize(13)
                  .fontColor($r('app.color.text_tertiary'))
                  .margin({ left: 8 })
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding({ top: 16, bottom: 16 })
            } else if (this.loadFailed) {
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
              .justifyContent(FlexAlign.Center)
              .padding({ top: 16, bottom: 16 })
              .onClick(() => this.loadMoreComments())
            } else if (this.hasMore) {
              Text('上拉加载更多')
                .fontSize(13)
                .fontColor($r('app.color.text_disabled'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 16, bottom: 16 })
            } else {
              Text('没有更多了')
                .fontSize(13)
                .fontColor($r('app.color.text_disabled'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 16, bottom: 16 })
            }
          }
          // 内容尾部留白：视口撑满全屏（延伸到悬浮 TabBar/导航条背后），由内容垫高避让
          .padding({ bottom: this.bottomSafeHeight + 100 })
        }
        .layoutWeight(1)
        .width('100%')
        // 评论只有一两条时不足一屏，Scroll 会垂直居中，这里显式顶部对齐
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .onReachEnd(() => {
          if (!this.isLoadingMore && this.hasMore) {
            this.loadMoreComments();
          }
        })
        }
        .onRefreshing(() => {
          this.pullRefresh();
        })
        .layoutWeight(1)
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topSafeHeight + 64 })
    .backgroundColor($r('app.color.bg_page'))
        }
        .hideTitleBar(true)
      }
      .hideTitleBar(true)
      .mode(NavigationMode.Stack)
      .width('100%')
      .height('100%')
  }

  async handleSendReply(commentId: string, albumId: string, text: string): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin('请先登录后再回复');
      return;
    }
    try {
      let msg = await this.apiService.forumSend(albumId, text, commentId);
      console.info('[ForumPage] 回复成功:', msg);
      ErrorCenter.toast(msg || '回复成功');
    } catch (err) {
      ErrorCenter.report(err, '回复失败，请重试');
    }
  }
}



/** NavDestination 路由入口：与 TabContent 共用同一 ForumPage 组件 */
@Builder
export function ForumPageBuilder() {
  NavDestination() {
    ForumPage()
  }
  .hideTitleBar(true)
}
