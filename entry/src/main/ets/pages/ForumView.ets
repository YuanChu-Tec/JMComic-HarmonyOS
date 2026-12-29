import { uiMaterial } from '@kit.ArkUI';
import { ErrorCenter } from '../common/ErrorCenter';
import { ApiService } from '../network/ApiService';
import { NewTopicSheet } from '../components/NewTopicSheet';
import { getDialogMaterial } from '../utils/UiEffects';
import {
  COMMENT_MODE_ALL, COMMENT_MODE_CHAT, COMMENT_MODE_MANHUA, CommentInfo
} from '../models/ComicAlbum';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { CommentPageSnapshot, FORUM_OWNER_ID } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { CommentItemComponent } from '../components/CommentItem';
import { LoadingDialog } from '../components/LoadingDialog';
import { PagedGridList } from '../components/PagedGridList';
import { BackTopButton } from '../components/BackTopButton';

interface ForumModeItem {
  key: string;
  label: ResourceStr;
}


// ═══════════════════════════════════════════
// 讨论区
// ═══════════════════════════════════════════
@Component
export struct ForumView {
  @State comments: CommentInfo[] = [];
  @State isLoading: boolean = true;
  @State isLoadingMore: boolean = false;
  @State currentPage: number = 1;
  @State totalComments: number = 0;
  @State hasMore: boolean = true;
  @State currentMode: string = COMMENT_MODE_ALL;
  @State loadFailed: boolean = false;
  /** 评论列表内容版本：驱动 PagedGridList 增量刷新 */
  @State commentDataVersion: number = 0;
  /** 评论每页条数：按第一页实际返回条数对齐服务端分页 */
  @State commentPageSize: number = 10;
  /** 全局列表模式：false 翻页，true 滑动（设置页统一控制，评论区同口径） */
  @StorageProp('pref_list_scroll_mode') @Watch('onListModeChanged') listScrollMode: boolean = false;
  /** 下拉刷新指示器：用户显式拉取，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 官方 77397：滚动超过 500 显示回顶浮层按钮 */
  @State showBackTop: boolean = false;
  /** 切回讨论区时递增，按新的 TTL 重新判断 */
  @StorageProp('feedRefreshTick') @Watch('onFeedRefreshTick') feedRefreshTick: number = 0;
  /** 官方 9630 的 chat 模式固定新话题输入行 + 新话题弹窗 */
  @State showNewTopicSheet: boolean = false;
  @State newTopicText: string = '';
  private dialogMaterial: uiMaterial.ImmersiveMaterial | undefined = getDialogMaterial();
  private communityDialogId: number = -1;
  private apiService: ApiService = ApiService.getInstance();

  // 官方 47271.hz()：全部 / 漫画评论 / 闲聊大厅
  private modes: ForumModeItem[] = [
    { key: COMMENT_MODE_ALL, label: $r('app.string.forum_showAll') } as ForumModeItem,
    { key: COMMENT_MODE_MANHUA, label: $r('app.string.forum_mangaComments') } as ForumModeItem,
    { key: COMMENT_MODE_CHAT, label: $r('app.string.forum_chatHall') } as ForumModeItem,
  ];

  private repo: DataRepository = DataRepository.getInstance();
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  private commentsLoading: boolean = false;
  private forumScroller: Scroller = new Scroller();

  async aboutToAppear(): Promise<void> {
    await this.loadComments();
  }

  onFeedRefreshTick(): void {
    if (this.isLoading || this.isLoadingMore) return;
    this.loadComments();
  }

  /** 对齐官方：进程内内存态复用，内存缺失才从服务端拉第 1 页 */
  async loadComments(showLoading: boolean = false, forceRefresh: boolean = false): Promise<void> {
    if (this.commentsLoading) {
      return;
    }
    this.commentsLoading = true;
    this.loadFailed = false;
    this.isLoading = showLoading || this.comments.length === 0;
    this.currentPage = 1;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments(this.currentMode, FORUM_OWNER_ID, 1),
        forceRefresh ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
      if (snap !== null) {
        this.totalComments = snap.total;
        this.comments = snap.comments;
        this.commentPageSize = snap.comments.length > 0 && snap.total > snap.comments.length
          ? snap.comments.length : Math.max(1, snap.total);
        this.commentDataVersion++;
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[ForumView] loadComments error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.commentsLoading = false;
      this.isLoading = false;
    }
  }

  /** 滑动模式：追加下一页评论（官方 1681 触底 button / IntersectionObserver） */
  async loadMoreComments(): Promise<void> {
    if (!this.hasMore || this.isLoadingMore || this.commentsLoading) {
      return;
    }
    this.loadFailed = false;
    let page = this.currentPage + 1;
    this.isLoadingMore = true;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments(this.currentMode, FORUM_OWNER_ID, page), DataPolicy.LoadIfMissing);
      if (snap === null) {
        return;
      }
      this.currentPage = page;
      this.comments = this.comments.concat(snap.comments);
      this.totalComments = snap.total;
      this.hasMore = this.comments.length < this.totalComments;
      this.commentDataVersion++;
    } catch (err) {
      console.error('[ForumView] loadMoreComments error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.isLoadingMore = false;
    }
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
    Column() {
      // ── 官方 41937 讨论区 tab 行：h-14 text-tgy bg-nbk，选中 text-og + 底部橙条 ──
      Row() {
        ForEach(this.modes, (item: ForumModeItem) => {
          Column() {
            Text(item.label)
              .fontSize(14)
              .fontColor(this.currentMode === item.key ? $r('app.color.og') : $r('app.color.tgy'))
              .padding({
                left: 16,
                right: 16,
                top: 6,
                bottom: this.currentMode === item.key ? 6 : 10
              })
            if (this.currentMode === item.key) {
              Column()
                .width('100%')
                .height(3)
                .borderRadius(2)
                .backgroundColor($r('app.color.og'))
            }
          }
          .width(92)
          .justifyContent(FlexAlign.End)
          .height('100%')
          .onClick(() => this.onModeChange(item.key))
        }, (item: ForumModeItem) => item.key)
      }
      .width('100%')
      .height(45)
      .alignItems(VerticalAlign.Bottom)
      .backgroundColor($r('app.color.nbk'))
      .padding({ top: 6 })

      // 官方 9630：仅 chat 模式显示社区规范提示行
      if (this.currentMode === COMMENT_MODE_CHAT) {
        this.CommunityGuidelinesRow()
      }

      // ── 评论列表：复用 PagedGridList，滑动/翻页跟随全局设置 ──
      Refresh({ refreshing: $$this.isRefreshing }) {
        PagedGridList({
          scroller: this.forumScroller,
          onScrollOffset: (offset: number) => {
            this.showBackTop = offset > 500;
          },
          itemCount: this.comments.length,
          dataVersion: this.commentDataVersion,
          columnsTemplate: '1fr',
          rowsGap: 0,
          contentLeft: 0,
          contentRight: 0,
          contentTop: 0,
          contentBottom: 0,
          scrollMode: this.listScrollMode,
          // 内容尾部留白：视口撑满全屏（延伸到悬浮 TabBar/导航条背后），chat 模式再避让底部新话题栏
          scrollBottomPadding: this.bottomSafeHeight
            + (this.currentMode === COMMENT_MODE_CHAT ? 164 : 100),
          loadMoreLocked: this.isLoading || this.isLoadingMore,
          currentPage: this.currentPage,
          totalPages: this.commentPages(),
          itemBuilder: (index: number) => {
            this.ForumCommentItem(this.comments[index], index);
          },
          emptyBuilder: () => {
            this.ForumEmpty();
          },
          footerBuilder: () => {
            this.ForumFooter();
          },
          keyBuilder: (index: number) => this.comments[index]?.id ?? `${index}`,
          onLoadMore: () => {
            this.loadMoreComments();
          },
          onPageChange: (page: number): void => {
            this.loadCommentPage(page);
          }
        })
      }
      .onRefreshing(() => {
        this.pullRefresh();
      })
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ top: 0 })
    .backgroundColor($r('app.color.default_bg'))

      // 官方 9630：仅 chat 模式显示底部固定开启新话题输入行（fixed bottom-16 bg-bbk h-20）
      if (this.currentMode === COMMENT_MODE_CHAT) {
        Row() {
          Row() {
            Text($r('app.string.forum_start_new_topic'))
              .fontSize(13)
              .fontColor($r('app.color.lgy'))
          }
          .width('83.3%')
          .height(40)
          .backgroundColor($r('app.color.white'))
          .borderRadius(4)
          .padding({ left: 8, right: 8 })
          .onClick(() => {
            this.showNewTopicSheet = true;
          })

          Button() {
            SymbolGlyph($r('sys.symbol.paperplane_fill'))
              .fontSize(18)
              .fontColor([$r('app.color.on_og')])
              .rotate({ angle: 90 })
          }
          .width(34)
          .height(34)
          .borderRadius(17)
          .backgroundColor($r('app.color.og'))
          .margin({ left: 8 })
          .onClick(() => {
            this.showNewTopicSheet = true;
          })
        }
        .width('100%')
        .height(64)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.bbk'))
        .margin({ bottom: this.bottomSafeHeight + 64 })
      }

      NewTopicSheet({
        isShow: $showNewTopicSheet,
        queryId: 0,
        onPublish: (text: string): void => {
          this.onSendNewTopic(text);
        }
      })

      // 官方 9630：整页加载浮层（模块 25764），section="forum" 评论组件本身不显示 gif
      if (this.isLoading) {
        Column() {
          LoadingDialog()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .zIndex(40)
        .hitTestBehavior(HitTestMode.None)
      }

      BackTopButton({
        visible: this.showBackTop,
        onTap: () => {
          this.forumScroller.scrollTo({
            xOffset: 0,
            yOffset: 0,
            animation: { duration: 300, curve: Curve.EaseInOut }
          });
        }
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ForumCommentItem(comment: CommentInfo, index: number) {
    CommentItemComponent({
      comment: comment,
      index: index + 1,
      onSendReply: (commentId: string, text: string): void => {
        this.handleSendReply(commentId, comment.linkBookId, text);
      },
      onDeleteComment: this.handleDeleteComment
    })
      .margin({ top: 8, left: 12, right: 12 })
  }

  /** 空态：加载中由根 Stack 的 LoadingDialog 覆盖层承担，这里留空 */
  @Builder
  ForumEmpty() {
    if (!this.isLoading) {
      if (this.loadFailed && this.comments.length === 0) {
        Column() {
          Text('加载失败')
            .fontSize(16)
            .fontColor($r('app.color.lgy'))
          Button($r('app.string.crash_reload'))
            .fontSize(14)
            .fontColor($r('app.color.on_og'))
            .backgroundColor($r('app.color.og'))
            .borderRadius(18)
            .padding({ left: 24, right: 24 })
            .height(36)
            .margin({ top: 16 })
            .onClick(() => this.loadComments())
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 40 })
      } else {
        Text($r('app.string.forum_no_comments_yet'))
          .fontSize(16)
          .fontColor($r('app.color.lgy'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 40 })
      }
    }
  }

  async onModeChange(mode: string): Promise<void> {
    if (this.currentMode === mode) return;
    this.currentMode = mode;
    this.currentPage = 1;
    // 不清 comments：旧模式的评论留在屏上，新模式服务端返回后整体替换
    this.hasMore = true;
    // 官方 9630：切 tab 立即显示加载覆盖层并强制请求服务端，不复用内存
    await this.loadComments(true, true);
  }

  /** 官方 9630 chat 模式的社区规范提示行（与详情页相同切片） */
  @Builder
  CommunityGuidelinesRow() {
    Row() {
      Text(this.resourceText($r('app.string.common_q_communityGuidelines')).slice(0, 3))
        .fontSize(13)
        .fontColor($r('app.color.fg'))
      Text(this.resourceText($r('app.string.common_q_communityGuidelines')).slice(3, 9))
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.og'))
        .margin({ left: 2 })
        .onClick(() => this.openCommunityRulesDialog())
      Text(this.resourceText($r('app.string.common_q_communityGuidelines')).slice(9, 30))
        .fontSize(13)
        .fontColor($r('app.color.fg'))
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: 16, bottom: 16 })
    .margin({ top: 12, left: 10, right: 10 })
    .backgroundColor($r('app.color.white_bbk'))
  }

  /** 翻页模式分页器由 PagedGridList 内置；滑动模式按官方 1681 显示 spinner + 上拉加载/没有更多 */
  @Builder
  ForumFooter() {
    if (!this.listScrollMode) {
      if (this.loadFailed) {
        Row() {
          Text('加载失败')
            .fontSize(13)
            .fontColor($r('app.color.lgy'))
          Text($r('app.string.crash_reload'))
            .fontSize(13)
            .fontColor($r('app.color.og'))
            .margin({ left: 12 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 16, bottom: 16 })
        .onClick(() => this.loadCommentPage(this.currentPage, true))
      }
    } else if (this.isLoadingMore) {
      Row() {
        LoadingProgress()
          .width(12)
          .height(12)
          .color($r('app.color.lgy'))
        Text($r('app.string.comic_pull_to_load'))
          .fontSize(13)
          .fontColor($r('app.color.lgy'))
          .margin({ left: 8 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 16, bottom: 16 })
    } else if (this.loadFailed) {
      Row() {
        Text('加载失败')
          .fontSize(13)
          .fontColor($r('app.color.lgy'))
        Text($r('app.string.crash_reload'))
          .fontSize(13)
          .fontColor($r('app.color.og'))
          .margin({ left: 12 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 16, bottom: 16 })
      .onClick(() => this.loadMoreComments())
    } else if (this.hasMore) {
      Text($r('app.string.comic_pull_to_load'))
        .fontSize(13)
        .fontColor($r('app.color.fg_disabled'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 16, bottom: 16 })
    } else {
      Text($r('app.string.comic_no_more'))
        .fontSize(13)
        .fontColor($r('app.color.fg_disabled'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 16, bottom: 16 })
    }
  }

  /** 评论总页数（官方 ceil(total / pageSize)） */
  private commentPages(): number {
    return Math.max(1, Math.ceil(this.totalComments / Math.max(1, this.commentPageSize)));
  }

  /** 翻页模式：加载指定页并整体替换评论列表（官方 1681 onChange + loadList） */
  private async loadCommentPage(page: number, force: boolean = false): Promise<void> {
    let target = Math.min(Math.max(page, 1), this.commentPages());
    if ((target === this.currentPage && !force) || this.commentsLoading) {
      return;
    }
    this.commentsLoading = true;
    this.loadFailed = false;
    this.isLoading = true;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments(this.currentMode, FORUM_OWNER_ID, target), DataPolicy.LoadIfMissing);
      if (snap !== null) {
        this.totalComments = snap.total;
        this.comments = snap.comments;
        this.currentPage = target;
        this.hasMore = target < this.commentPages();
        this.commentDataVersion++;
      }
    } catch (err) {
      console.error('[ForumView] loadCommentPage error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.commentsLoading = false;
      this.isLoading = false;
    }
  }

  /** 设置页切换「翻页 / 滑动」：重置到第 1 页重载当前模式评论区 */
  private onListModeChanged(): void {
    this.currentPage = 1;
    this.hasMore = true;
    this.loadComments();
  }

  @Builder
  CommunityRulesDialogContent() {
    Column() {
      Row() {
        Text($r('app.string.common_q_communityGuidelines'))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.fg'))
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(20)
          .fontColor([$r('app.color.gy')])
          .onClick(() => this.closeCommunityRulesDialog())
      }
      .width('100%')

      Scroll() {
        Column({ space: 10 }) {
          ForEach([1, 2, 3, 4, 5, 6, 7, 8, 9], (i: number) => {
            Text(this.ruleText(i))
              .fontSize(13)
              .fontColor($r('app.color.gy'))
              .width('100%')
          }, (i: number) => `${i}`)
        }
        .width('100%')
      }
      .constraintSize({ maxHeight: '55%' })
      .margin({ top: 12 })
    }
    .width('100%')
    .padding({
      left: 16,
      right: 16,
      top: 16,
      bottom: 24
    })
  }

  async handleSendReply(commentId: string, albumId: string, text: string): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    try {
      let msg = await this.apiService.forumSend(albumId, text, commentId);
      console.info('[ForumView] 回复成功:', msg);
      ErrorCenter.toast(msg || '回复成功');
    } catch (err) {
      ErrorCenter.report(err, '回复失败，请重试');
    }
  }

  /** 下拉刷新：强制从服务端重拉当前模式第 1 页 */
  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      this.isRefreshing = false;
      return;
    }
    this.isPulling = true;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments(this.currentMode, FORUM_OWNER_ID, 1), DataPolicy.RefreshBlocking);
      this.currentPage = 1;
      if (snap !== null) {
        this.totalComments = snap.total;
        this.comments = snap.comments;
        this.commentPageSize = snap.comments.length > 0 && snap.total > snap.comments.length
          ? snap.comments.length : Math.max(1, snap.total);
        this.commentDataVersion++;
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[ForumView] pull refresh error:', JSON.stringify(err));
      ErrorCenter.toast('刷新失败，已保留当前内容');
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  /** 官方 9630 handleSendNewTopic：aid 为空 */
  private async onSendNewTopic(text: string): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    try {
      let msg = await this.apiService.forumSend('', text, '');
      await this.repo.clearPrefix('comments:');
      await this.loadComments();
      ErrorCenter.toast(msg || '评论成功', 1500);
    } catch (err) {
      ErrorCenter.report(err, '评论失败，请重试');
    }
  }

  /** 官方 61681 删除确认后调用 comment_delete */
  private async handleDeleteComment(commentId: string, aid: string): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    try {
      let resp = await this.apiService.commentDelete({
        'comment_id': commentId,
        'aid': aid,
        'bid': '',
        'nid': ''
      });
      let data = resp?.data as Record<string, Object> | undefined;
      ErrorCenter.toast(String(data?.msg ?? resp?.message ?? ''));
      if (resp?.code === 200) {
        await this.repo.clearPrefix('comments:');
        await this.loadComments();
      }
    } catch (err) {
      ErrorCenter.report(err, '删除失败');
    }
  }

  private resourceText(resource: Resource): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  private ruleText(index: number): string {
    try {
      return getContext(this).resourceManager.getStringByNameSync(`common_q_communityGuidelines${index}`);
    } catch (err) {
      return '';
    }
  }

  private openCommunityRulesDialog(): void {
    this.getUIContext().getPromptAction().openCustomDialog({
      builder: () => {
        this.CommunityRulesDialogContent();
      },
      autoCancel: true,
      alignment: DialogAlignment.Center,
      width: '90%',
      cornerRadius: 16,
      backgroundColor: Color.Transparent,
      backgroundBlurStyle: BlurStyle.NONE,
      systemMaterial: this.dialogMaterial
    }).then((id: number) => {
      this.communityDialogId = id;
    });
  }

  private closeCommunityRulesDialog(): void {
    if (this.communityDialogId >= 0) {
      this.getUIContext().getPromptAction().closeCustomDialog(this.communityDialogId);
      this.communityDialogId = -1;
    }
  }
}


