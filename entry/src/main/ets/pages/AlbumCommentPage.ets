import { ApiService } from '../network/ApiService';
import { CommentInfo, parseCommentRaw } from '../models/ComicAlbum';
import { CommentInfoRaw } from '../models/dto/ApiDto';
import { CacheManager } from '../services/CacheManager';
import { CommentItemComponent } from '../components/CommentItem';
import { navPop } from '../common/NavHelper';
import { CommentPageParams } from '../common/RouteParams';
import { HAIRLINE_BORDER } from '../utils/UiEffects';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { CommentPageSnapshot } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { ErrorCenter } from '../common/ErrorCenter';

@Component
struct AlbumCommentPage {
  @State comments: CommentInfo[] = [];
  @State isLoading: boolean = true;
  @State isLoadingMore: boolean = false;
  @State currentPage: number = 1;
  @State totalComments: number = 0;
  @State hasMore: boolean = true;
  @State sendText: string = '';
  /** 评论/回复请求中：防止 Enter 与按钮连点造成重复留言 */
  @State isSending: boolean = false;
  @State albumName: string = '评论';
  @State loadFailed: boolean = false;
  /** 下拉刷新指示器：用户显式拉取，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 底部输入区实际高度（用于渐变模糊层精确贴合，避免 height('100%') 撑满全屏） */
  @State inputBarHeight: number = 88;
  private albumId: number = 0;
  private apiService: ApiService = ApiService.getInstance();
  private repo: DataRepository = DataRepository.getInstance();
  private cache: CacheManager | null = null;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;

  // NavDestination 标准入口：参数与数据加载移入 onReady（原 router.getParams 时代在 aboutToAppear）
  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    let params = ctx.pathInfo.param as CommentPageParams | null;
    if (params) {
      this.albumId = params.albumId;
      this.albumName = params.albumName || '评论';
    }
    this.cache = await CacheManager.getInstance();
    await this.loadComments();
  }

  private ownerId(): string {
    return this.albumId.toString();
  }

  /** 从库里读出已落库的评论页并拼接渲染，返回本地是否有内容 */
  private renderFromStore(): boolean {
    if (!this.cache) return false;
    let comments: CommentInfo[] = [];
    let total = 0;
    for (let page of this.cache.getCommentPages('manhua', this.ownerId())) {
      let entry = this.cache.loadCommentPage('manhua', this.ownerId(), page);
      if (entry === null) continue;
      total = Math.max(total, entry.total);
      let raws = JSON.parse(entry.data) as CommentInfoRaw[];
      for (let raw of raws) {
        comments.push(parseCommentRaw(raw));
      }
    }
    // 本地读不到评论时不覆盖屏上内容，旧评论留到新数据落库
    if (comments.length > 0) {
      this.comments = comments;
    }
    if (total > 0) {
      this.totalComments = total;
    }
    this.hasMore = this.comments.length < this.totalComments;
    return comments.length > 0;
  }

  /** Toast 统一走 ErrorCenter（全局 UIContext + 去重） */
  private showToast(message: string, duration: number = 2000): void {
    ErrorCenter.toast(message, duration);
  }

  aboutToDisappear(): void {
    // 不要销毁单例，让其他组件继续使用
    // this.apiService.destroy();
  }

  async loadComments(): Promise<void> {
    this.loadFailed = false;
    // 1. 本地优先
    if (this.renderFromStore()) {
      this.isLoading = false;
      return;
    }
    // 2. 本地缺失或已过期才走网络；页面上已有评论时静默替换，不再进加载态
    this.isLoading = this.comments.length === 0;
    try {
      let page = this.currentPage;
      // 走到这里说明本地没有可用数据（renderFromStore 用 TTL 判断过），强制下载
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments('manhua', this.ownerId(), page), DataPolicy.RefreshBlocking);
      if (!this.renderFromStore() && snap !== null) {
        this.totalComments = snap.total;
        this.comments = snap.comments;
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[AlbumCommentPage] loadComments error:', JSON.stringify(err));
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
    if (this.cache !== null && this.cache.loadCommentPage('manhua', this.ownerId(), page) !== null) {
      this.currentPage = page;
      this.renderFromStore();
      return;
    }
    this.isLoadingMore = true;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments('manhua', this.ownerId(), page), DataPolicy.RefreshBlocking);
      if (snap === null) {
        return;
      }
      this.currentPage = page;
      if (!this.renderFromStore()) {
        this.comments = this.comments.concat(snap.comments);
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[AlbumCommentPage] loadMoreComments error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.isLoadingMore = false;
    }
  }

  build() {
    NavDestination() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        if (this.isLoading) {
          Column() {
            LoadingProgress()
              .width(40)
              .height(40)
              .color($r('app.color.og'))
            Text($r('app.string.comic_loading'))
              .fontSize(14)
              .fontColor($r('app.color.lgy'))
              .margin({ top: 12 })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.comments.length === 0 && this.loadFailed) {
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
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.comments.length === 0) {
          Column() {
            Text($r('app.string.forum_no_comments_yet'))
              .fontSize(16)
              .fontColor($r('app.color.lgy'))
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
                  onDeleteComment: this.handleDeleteComment,
                  currentAlbumId: this.albumId,
                  linkClickable: false,  // 评论页关联漫画不可点击
                })
                  .margin({ top: 8, left: 12, right: 12 })
              }, (comment: CommentInfo) => comment.id)

              // 加载更多 / 没有更多
              if (this.isLoadingMore) {
                Row() {
                  LoadingProgress()
                    .width(24)
                    .height(24)
                    .color($r('app.color.og'))
                  Text($r('app.string.comic_load_more'))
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
                Text($r('app.string.setting_pagination_infinite'))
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
            .width('100%')
            // 评论不足一屏时撑满视口并顶部对齐：否则 Scroll 会把矮内容垂直居中
            .constraintSize({ minHeight: '100%' })
            .padding({ top: this.topSafeHeight + 56, bottom: this.bottomSafeHeight + 88 })  // 避开顶栏与底部浮层输入区
            .justifyContent(FlexAlign.Start)
          }
          .layoutWeight(1)
          .width('100%')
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
      .backgroundColor($r('app.color.default_bg'))

      // ── 底部悬浮评论输入区（平滑渐变遮罩 + 左右留白圆角浮起卡片） ──
      Stack({ alignContent: Alignment.Bottom }) {
        // 纯渐变遮罩层：使用与 bg_page 同色系的透明起点，避免 #00000000 插值导致上下发灰不一致
        Column()
          .width('100%')
          .height(this.inputBarHeight)
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [
              [$r('app.color.default_bg_transparent'), 0.0],
              [$r('app.color.default_bg'), 0.45],
              [$r('app.color.default_bg'), 1.0]
            ]
          })
          .hitTestBehavior(HitTestMode.None)

        // 外层 Row 用 padding 留出左右 16vp 边距，避免卡片顶满屏幕宽度
        Row() {
          Row({ space: 8 }) {
            TextArea({ placeholder: '写评论...', text: this.sendText })
              .layoutWeight(1)
              .constraintSize({ minHeight: 38, maxHeight: 100 })
              .fontSize(14)
              .fontColor($r('app.color.fg'))
              .placeholderColor($r('app.color.lgy'))
              .caretColor($r('app.color.og'))
              .backgroundColor(Color.Transparent)
              .padding({ left: 6, right: 4, top: 8, bottom: 8 })
              .enterKeyType(EnterKeyType.Send)
              .onChange((value: string) => { this.sendText = value; })
              .onSubmit(() => this.onSendComment())

            Button() {
              SymbolGlyph($r('sys.symbol.paperplane_fill'))
                .fontSize(16)
                .fontColor([this.sendText.trim().length > 0
                  ? $r('app.color.on_og')
                  : $r('app.color.lgy')])
            }
            .width(34)
            .height(34)
            .borderRadius(17)
            .backgroundColor(this.sendText.trim().length > 0
              ? $r('app.color.og')
              : $r('app.color.page_alt'))
            .shadow({
              radius: 8,
              color: this.sendText.trim().length > 0 ? '#4D000000' : '#00000000',
              offsetY: 2
            })
            .enabled(this.sendText.trim().length > 0 && !this.isSending)
            .onClick(() => this.onSendComment())
          }
          .width('100%')
          .alignItems(VerticalAlign.Bottom)
          .padding({ left: 10, right: 8, top: 6, bottom: 6 })
          .backgroundColor($r('app.color.white_bbk'))
          .borderRadius(24)
          .border(HAIRLINE_BORDER)
          .shadow({
            radius: 12,
            color: '#26000000',
            offsetY: 3
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 16, bottom: this.bottomSafeHeight + 12 })
        .onAreaChange((_oldVal: Area, newVal: Area) => {
          let h = Number(newVal.height);
          if (h > 0 && Math.abs(h - this.inputBarHeight) > 0.5) {
            this.inputBarHeight = h;
          }
        })
      }
      .width('100%')
      .hitTestBehavior(HitTestMode.Transparent)
      .zIndex(10)

      // ── 顶部导航栏 ──
      Row() {
        // 返回：40×40 标准点击体（裸 SymbolGlyph 字形宽仅约 13vp，不达 24vp 规范；
        // 玻璃圆底 + 发丝描边提供可视化边缘）
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(24)
            .fontColor([$r('app.color.fg')])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor($r('app.color.white_90'))
        .border(HAIRLINE_BORDER)
        .onClick(() => this.onBack())

        Column() {
          Text(this.albumName)
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_og'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(`${this.totalComments} 条评论`)
            .fontSize(11)
            .fontColor($r('app.color.lgy'))
            .margin({ top: 1 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 8 })

        // 占位保持对称
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(24)
          .fontColor([Color.Transparent])
      }
      .position({ x: 0, y: 0 })
      .width('100%')
      .padding({ left: 12, right: 12, top: this.topSafeHeight + 4, bottom: 4 })
      .backgroundColor($r('app.color.bbk'))
      .backdropBlur(20)
      .zIndex(10)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.white_bbk'))
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
  }

  async onSendComment(): Promise<void> {
    if (this.isSending || !this.sendText.trim()) return;
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    this.isSending = true;
    try {
      let msg = await this.apiService.forumSend(this.albumId.toString(), this.sendText.trim(), '');
      console.info('[AlbumCommentPage] sendComment ok, msg=' + msg);
      this.sendText = '';
      // 发送成功后作废本地评论页再重载，保证拿到新评论
      if (this.cache) {
        this.cache.clearCommentPages('manhua', this.ownerId());
      }
      this.currentPage = 1;
      await this.loadComments();
      this.showToast(msg || '评论成功');
    } catch (err) {
      ErrorCenter.report(err, '评论失败，请重试');
    } finally {
      this.isSending = false;
    }
  }

  async handleSendReply(commentId: string, albumId: string, text: string): Promise<void> {
    if (this.isSending) return;
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    this.isSending = true;
    try {
      let msg = await this.apiService.forumSend(this.albumId.toString(), text, commentId);
      // 回复成功后作废本地评论页再重载
      if (this.cache) {
        this.cache.clearCommentPages('manhua', this.ownerId());
      }
      this.currentPage = 1;
      await this.loadComments();
      this.showToast(msg || '回复成功', 1500);
    } catch (err) {
      console.error('[AlbumCommentPage] handleSendReply error:', JSON.stringify(err), (err as Error)?.stack);
      ErrorCenter.report(err, '回复失败，请重试');
    } finally {
      this.isSending = false;
    }
  }

  /** 官方 comment_delete：删除自己的评论/子评论后重载评论列表 */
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
      this.showToast(String(data?.msg ?? resp?.message ?? ''));
      if (resp?.code === 200) {
        if (this.cache) {
          this.cache.clearCommentPages('manhua', this.ownerId());
        }
        this.currentPage = 1;
        await this.loadComments();
      }
    } catch (err) {
      ErrorCenter.report(err, '删除失败');
    }
  }

  onBack(): void {
    navPop();
  }

  /**
   * 下拉刷新：该漫画的评论从第一页重拉。
   * 与首页同款：不清 this.comments，旧内容留在屏上，落库后由 renderFromStore 整体替换。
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
      this.cache?.clearCommentPages('manhua', this.ownerId());
      await this.repo.clearPrefix('comments:');
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments('manhua', this.ownerId(), 1), DataPolicy.RefreshBlocking);
      this.currentPage = 1;
      if (snap !== null) {
        this.totalComments = snap.total;
      }
      if (!this.renderFromStore() && snap !== null) {
        this.comments = snap.comments;
        this.hasMore = this.comments.length < this.totalComments;
      }
    } catch (err) {
      console.error('[AlbumCommentPage] pull refresh error:', JSON.stringify(err));
      this.showToast('刷新失败，已保留本地内容');
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function AlbumCommentPageBuilder() {
  AlbumCommentPage();
}
