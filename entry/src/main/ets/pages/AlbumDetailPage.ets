import { uiMaterial } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { ApiService } from '../network/ApiService';
import { ChapterDownloadInfo, DownloadService } from '../services/DownloadService';
import { CacheManager } from '../services/CacheManager';
import { MemoryCache } from '../services/MemoryCache';
import { PhotoViewModel } from '../models/Album';
import { ComicAlbum, CommentInfo, detailFromAlbum } from '../models/ComicAlbum';
import { AlbumDao } from '../storage/AlbumDao';
import {
  FavoriteAlbumItem, FavoriteFolderItem, JmAlbumDetail, JmRelatedWork
} from '../models/dto/ApiDto';
import {
  clearRelatedQuery,
  getNavPathStack,
  getRelatedQuery,
  navPop,
  navPush,
  navReplace,
  setRelatedQuery
} from '../common/NavHelper';
import { AlbumDetailParams, ImageViewerParams, SearchPageParams } from '../common/RouteParams';
import {
  FavoriteFolderDialog,
  loadLatestFavoriteFolders,
  normalizeFavoriteFolders
} from '../components/FavoriteFolderDialog';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { AlbumDetailSnapshot, CommentPageSnapshot } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { ErrorCenter } from '../common/ErrorCenter';
import { CommentItemComponent } from '../components/CommentItem';
import { LoadingDialog } from '../components/LoadingDialog';
import { BackTopButton } from '../components/BackTopButton';
import { PagedGridList } from '../components/PagedGridList';
import { ShareSheet } from '../components/ShareSheet';
import { NewTopicSheet } from '../components/NewTopicSheet';
import { getDialogMaterial } from '../utils/UiEffects';

/** 官方评论分页器每页条数（模块 1681 默认 pageSize = 10） */
const COMMENT_PAGE_SIZE: number = 10;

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
  /** 官方目录：默认展开第 0 组，按 10 话分组 */
  @State expandedEpisode: number = 0;
  @State activeChapterId: number = -1;
  /** 评论分页：复用 CommentItemComponent 与 comments 资源 */
  @State comments: CommentInfo[] = [];
  @State commentPage: number = 1;
  @State commentTotal: number = 0;
  @State commentLoading: boolean = false;
  @State commentLoadFailed: boolean = false;
  /** 评论区列表内容版本：驱动 PagedGridList 增量刷新 */
  @State commentDataVersion: number = 0;
  /** 评论每页条数：按第一页实际返回条数对齐服务端分页 */
  @State commentPageSize: number = COMMENT_PAGE_SIZE;
  /** 全局列表模式：false 翻页，true 滑动（设置页统一控制，评论区同口径） */
  @StorageProp('pref_list_scroll_mode') @Watch('onListModeChanged') listScrollMode: boolean = false;
  /** 评论触底加载单次锁：离开底部后重新武装 */
  private commentLoadArmed: boolean = true;
  @State newTopicText: string = '';
  @State showAllTags: boolean = false;
  /** 官方本地 likedItems 去重 + 相关作品点赞/收藏态 */
  @State likedIds: number[] = [];
  @State relatedLikedIds: number[] = [];
  @State relatedFavoritedIds: number[] = [];
  /** 官方连载通知按钮仅在已追踪（trackList 含本作）时出现 */
  @State isTracked: boolean = false;
  /** 官方三页签：0 漫画介绍 / 1 目录 / 2 评论 */
  @State activeTab: number = 0;
  /** 页签 header 是否已吸顶（仅用于状态栏背景补缝，不承载 Tab 逻辑） */
  @State headerStuck: boolean = false;
  @State tabBarStuck: boolean = false;
  /** 官方分享弹窗（bindSheet 对等实现） */
  @State showShareSheet: boolean = false;
  @State shareUrl: string = '';
  /** 官方开启新话题弹窗（bindSheet 对等实现） */
  @State showNewTopicSheet: boolean = false;
  private commentsLoaded: boolean = false;
  private commentsLoading: boolean = false;
  private isSendingReply: boolean = false;
  private dialogMaterial: uiMaterial.ImmersiveMaterial | undefined = getDialogMaterial();
  private helpDialogId: number = -1;
  @State isFavorited: boolean = false;
  @State favLoading: boolean = false;
  @State refreshTrigger: number = 0;
  /** 下拉刷新指示器：用户显式拉取，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 官方 77397：滚动超过 500 显示回顶浮层按钮 */
  @State showBackTop: boolean = false;
  @StorageProp('isLoggedIn') isLoggedIn: boolean = false;
  @State hasRead: boolean = false;
  /** 首次使用下载功能时的引导半模态 */
  @State showDownloadGuideSheet: boolean = false;
  private communityDialogId: number = -1;
  private resultScroller: Scroller = new Scroller();
  /** 评论区入口定位：翻页后滚回评论区顶部（对齐官方 scrollIntoView） */
  private scrollViewportY: number = 0;
  private tabRowGlobalY: number = 0;
  private tabsController: TabsController = new TabsController();
  /** 收藏夹选择弹窗控制器（NavDestination 页必须可空并在回调中创建） */
  private favFolderDialog: CustomDialogController | null = null;
  private lastReadChapterId: string = '';
  private albumId: number = 0;
  private apiService: ApiService = ApiService.getInstance();
  /** 顶部大图固定高（按实际观感对齐官方）；宽度 100%，比例随屏宽自然变化 */
  private readonly bannerHeightValue: number = 350;

  private repo: DataRepository = DataRepository.getInstance();
  private cacheManager: CacheManager | null = null;
  private favCheckedId: number = -1; // 已经做过二次校验的 albumId，避免重复请求
  /** 进行中的收藏态校验：供点击收藏时 await，避免与进页时的异步校验互相覆盖 */
  private favVerifyPromise: Promise<void> | null = null;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;

  // 每次页面显示（含子页 pop 返回）时重新校验收藏/已读状态，经 .onShown 绑定
  onPageShow(): void {
    this.syncRelatedQuery();
    // 每次页面显示时重新校验收藏状态和已读状态
    if (this.isLoggedIn && this.album) {
      this.verifyFavorited();
    }
    if (this.chapters.length > 0) {
      this.loadReadStatus();
    }
  }

  /** 官方漫画介绍页（V 组件） */
  @Builder
  IntroPage() {
    Column() {
      // ── 官方 V 组件：统计操作行 + JM 信息区 ──
      Row() {
        // 喜欢
        Row({ space: 4 }) {
          SymbolGlyph(this.likedIds.includes(this.albumId) || this.album!.liked
            ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'))
            .fontSize(20)
            .fontColor([this.likedIds.includes(this.albumId) || this.album!.liked
              ? $r('app.color.og') : $r('app.color.gy')])
          Text(`${this.album!.likes} ${this.resourceText($r('app.string.detail_like'))}`)
            .fontSize(13)
            .fontColor($r('app.color.gy'))
        }
        .onClick(() => this.onToggleLike())

        // 评论 → 切到评论页签
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.ellipsis_message'))
            .fontSize(20)
            .fontColor([$r('app.color.gy')])
          Text(`${this.album!.comment_total || 0} ${this.resourceText($r('app.string.detail_comments'))}`)
            .fontSize(13)
            .fontColor($r('app.color.gy'))
        }
        .onClick(() => {
          this.activeTab = 2;
        })

        // 观看
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.eye'))
            .fontSize(20)
            .fontColor([$r('app.color.gy')])
          Text(`${this.album!.total_views} ${this.resourceText($r('app.string.detail_watch'))}`)
            .fontSize(13)
            .fontColor($r('app.color.gy'))
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceAround)
      .alignItems(VerticalAlign.Center)
      .padding({ top: 8, bottom: 12 })
      .border({ width: { bottom: 1 }, color: $r('app.color.gray_300') })

      // 第二行：收藏 / 下载
      Row() {
        Column({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.bookmark'))
            .fontSize(22)
            .fontColor([this.isFavorited ? $r('app.color.og') : $r('app.color.gy')])
          Text($r('app.string.detail_favorites'))
            .fontSize(13)
            .fontColor($r('app.color.gy'))
        }
        .alignItems(HorizontalAlign.Center)
        .enabled(!this.favLoading)
        .onClick(() => this.onToggleFavorite())

        Column({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.arrow_down_circle'))
            .fontSize(22)
            .fontColor([$r('app.color.gy')])
          Text($r('app.string.detail_download'))
            .fontSize(13)
            .fontColor($r('app.color.gy'))
        }
        .alignItems(HorizontalAlign.Center)
        .onClick(() => this.onDownload())

        // 官方 ve = trackList.includes(id)：仅已追踪时显示橙色通知按钮
        if (this.isTracked) {
          Column({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.bell_fill'))
              .fontSize(22)
              .fontColor([$r('app.color.og')])
            Text($r('app.string.detail_notification'))
              .fontSize(13)
              .fontColor($r('app.color.gy'))
          }
          .alignItems(HorizontalAlign.Center)
          .onClick(() => this.onToggleTrack())
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceAround)
      .alignItems(VerticalAlign.Center)
      .padding({ top: 12, bottom: 12 })

      // 禁漫车 / JM{id}（可复制）/ 总页数
      Text($r('app.string.detail_forbidden_comics'))
        .fontSize(14)
        .fontColor($r('app.color.fg'))
        .margin({ bottom: 16 })
      Text(`JM${this.album!.id}`)
        .fontSize(13)
        .fontColor($r('app.color.gy'))
        .onClick(() => this.onCopyJmId())
      Text(`${this.resourceText($r('app.string.detail_page_count'))}：${this.formatPageCount(this.album!.total_photos)}`)
        .fontSize(13)
        .fontColor($r('app.color.gy'))
        .margin({ top: 16, bottom: 16 })

      // 官方：detail.description + description.split(/(\r\n\r\n\r\n)/) 全文段落
      Text($r('app.string.detail_description'))
        .fontSize(14)
        .fontColor($r('app.color.fg'))
        .width('100%')
        .margin({ top: 16, bottom: 16 })

      if (this.album!.description && this.album!.description.length > 0) {
        Column() {
          ForEach(this.album!.description.split(/(\r\n\r\n\r\n)/), (part: string) => {
            Text(part)
              .fontSize(13)
              .fontColor($r('app.color.gy'))
              .lineHeight(20)
              .width('100%')
          }, (part: string, idx: number) => `${idx}_${part.length}`)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      // 官方标签：#tag，默认 8 个，超出展开/收起
      if (this.album!.tags && this.album!.tags.length > 0) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          ForEach(this.showAllTags ? this.album!.tags : this.album!.tags.slice(0, 8), (tag: string) => {
            Text(`#${tag}`)
              .fontSize(13)
              .fontColor($r('app.color.gy'))
              .padding({
                left: 6,
                right: 6,
                top: 4,
                bottom: 4
              })
              .borderRadius(4)
              .border({ width: 1, color: $r('app.color.gy') })
              .margin({
                left: 4,
                right: 4,
                top: 4,
                bottom: 4
              })
              .onClick(() => {
                if (tag) {
                  navPush('SearchPage', { keyword: tag } as SearchPageParams);
                }
              })
          }, (tag: string) => tag)

          if (this.album!.tags.length > 8) {
            Text(this.resourceText(this.showAllTags
              ? $r('app.string.detail_show_less') : $r('app.string.detail_show_all')))
              .fontSize(13)
              .fontColor($r('app.color.og'))
              .padding({
                left: 6,
                right: 6,
                top: 4,
                bottom: 4
              })
              .borderRadius(4)
              .border({ width: 1, color: $r('app.color.og') })
              .margin({
                left: 4,
                right: 4,
                top: 4,
                bottom: 4
              })
              .onClick(() => {
                this.showAllTags = !this.showAllTags;
              })
          }

          // 官方标签末尾 HelpOutline（text-og text-3xl mx-3）→ 收藏帮助弹窗
          SymbolGlyph($r('sys.symbol.questionmark_circle'))
            .fontSize(24)
            .fontColor([$r('app.color.og')])
            .margin({ left: 12, right: 12 })
            .onClick(() => this.openDetailHelpDialog())
        }
        .width('100%')
        .margin({ top: 16 })
      }

      // 官方：作者 / 登场人物 / 作品，均为 #chip 形式
      this.ChipSection($r('app.string.detail_author'), this.parseAuthorList(this.album?.author ?? ''))
      this.ChipSection($r('app.string.detail_actors'), this.album?.actors ?? [])
      this.ChipSection($r('app.string.detail_works'), this.album?.works ?? [])
      // 官方：更多相关作品白底卡片 + 横向 128×171 封面（slidesPerView 3）
      if (this.album!.related_list && this.album!.related_list.length > 0) {
        Column() {
          Text($r('app.string.detail_more_related'))
            .fontSize(14)
            .fontColor($r('app.color.fg'))
            .width('100%')
            .margin({ bottom: 8 })

          List() {
            ForEach(this.album!.related_list, (work: JmRelatedWork) => {
              ListItem() {
                Column() {
                  Stack({ alignContent: Alignment.TopStart }) {
                    Stack({ alignContent: Alignment.BottomStart }) {
                      Image(this.apiService.coverSource(work.id, '', work.image))
                        .width('100%')
                        .height(171)
                        .objectFit(ImageFit.Cover)
                        .borderRadius(6)
                        .backgroundColor($r('app.color.page_alt'))
                        .onClick(() => {
                          // 官方 7890：相关推荐封面点击同样记录 relatedQuery
                          setRelatedQuery(String(this.albumId));
                          navPush('AlbumDetailPage',
                            { albumId: work.id, albumName: work.name } as AlbumDetailParams);
                        })

                      Stack() {
                        Image($r('app.media.cover_favorite'))
                          .width(24)
                          .height(24)
                          .fillColor(this.relatedLikedIds.includes(work.id)
                            ? $r('app.color.red_600') : $r('app.color.og'))
                      }
                      .padding(2)
                      .borderRadius(2)
                      .backgroundColor($r('app.color.cover_action_bg'))
                      .margin({ left: 8, bottom: 8 })
                      .onClick(() => this.toggleLike(work.id))
                    }
                    .width('100%')
                    .height(171)
                    .hitTestBehavior(HitTestMode.Transparent)

                    Stack({ alignContent: Alignment.BottomEnd }) {
                      Column() {
                        SymbolGlyph(this.relatedFavoritedIds.includes(work.id)
                          ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'))
                          .fontSize(24)
                          .fontColor([this.relatedFavoritedIds.includes(work.id)
                            ? $r('app.color.og') : $r('app.color.on_og')])
                      }
                      .padding(2)
                      .borderRadius(2)
                      .backgroundColor($r('app.color.cover_action_bg'))
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => this.onToggleRelatedMark(work))
                    }
                    .width('100%')
                    .height(171)
                    .hitTestBehavior(HitTestMode.Transparent)
                  }
                  .width('100%')
                  .height(171)

                  Text(work.name)
                    .fontSize(13)
                    .fontColor($r('app.color.fg'))
                    .width('100%')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 4 })
                  Text(work.author)
                    .fontSize(11)
                    .fontColor($r('app.color.gy'))
                    .width('100%')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding(4)
                .alignItems(HorizontalAlign.Start)
              }
              .width('33.33%')
            }, (work: JmRelatedWork) => `${work.id}`)
          }
          .listDirection(Axis.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')
        .padding(12)
        .margin({ top: 16 })
        .backgroundColor($r('app.color.white_bbk'))
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .padding(12)
    .alignItems(HorizontalAlign.Start)
  }

  /** 官方标签后的 HelpOutline 弹窗（detail_help，含 /images/help_cover.webp） */
  @Builder
  DetailHelpDialogContent() {
    Column({ space: 12 }) {
      Text($r('app.string.detail_help_title'))
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.fg'))
        .textAlign(TextAlign.Center)
        .width('100%')

      Image($r('app.media.help_cover'))
        .width('66%')
        .objectFit(ImageFit.Contain)

      Column({ space: 10 }) {
        Text($r('app.string.detail_help_section1'))
          .fontSize(14)
          .fontColor($r('app.color.gy'))
          .width('100%')
        Text($r('app.string.detail_help_section2'))
          .fontSize(14)
          .fontColor($r('app.color.gy'))
          .width('100%')
      }
      .width('100%')

      Button($r('app.string.detail_help_btn_text'))
        .fontSize(14)
        .fontColor($r('app.color.on_og'))
        .backgroundColor($r('app.color.og'))
        .borderRadius(6)
        .width('100%')
        .margin({ top: 8 })
        .onClick(() => this.closeDetailHelpDialog())
    }
    .width('100%')
    .padding({
      left: 16,
      right: 16,
      top: 16,
      bottom: 24
    })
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

  async loadDetail(force: boolean = false): Promise<void> {
    let key = DataResource.album(this.albumId);
    try {
      // 1. 本地优先：有章节目录就先渲染，过期才刷新
      let local = await this.repo.get<AlbumDetailSnapshot>(key, DataPolicy.LocalOnly);
      let album = local !== null ? local.album : null;
      let hasLocal = album !== null;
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
      let snap = await this.repo.get<AlbumDetailSnapshot>(key, DataPolicy.RefreshBlocking);
      if (snap !== null) {
        this.renderAlbum(snap.album);
      }
    } catch (err) {
      // 初次加载失败由页面内联“加载失败 + 重新加载”承接；下拉刷新失败保留旧内容并提示
      if (force) {
        ErrorCenter.report(err, '刷新失败，已保留本地内容');
      } else {
        ErrorCenter.reportSilent(err, '加载失败，请重试');
      }
    } finally {
      this.isLoading = false;
    }
  }

  onChapterClick(photo: PhotoViewModel): void {
    this.activeChapterId = photo.id;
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

  /** 官方分享弹窗（66511）：URL = ${main_web_host}/album/{id}，bindSheet 对等实现 */
  onShare(): void {
    let host = this.apiService.getMainWebHost();
    if (host.length === 0) {
      this.showToast('主站域名未获取');
      return;
    }
    this.shareUrl = `${host}/album/${this.albumId}`;
    this.showShareSheet = true;
  }

  /** 官方详情页顶部大图：整幅封面 + 渐变遮罩 + 左上返回/右上分享 + 底部标题作者 */
  @Builder
  DetailBanner() {
    Stack({ alignContent: Alignment.BottomStart }) {
      // 大图（官方 /media/albums/{id}_3x4.jpg?v=addtime，h-96 / w-screen object-cover）
      Image(this.apiService.coverSource(this.album!.id, '_3x4', this.album!.image))
        .width('100%')
        .height(this.bannerHeightValue)
        .objectFit(ImageFit.Cover)
        .backgroundColor($r('app.color.page_alt'))

      // 官方渐变：#323232 0% → transparent 30% → transparent 60% → #323232 90%
      Column()
        .width('100%')
        .height(this.bannerHeightValue)
        .linearGradient({
          direction: GradientDirection.Bottom,
          // 官方 opacity-90 + linear-gradient(to bottom, #323232 0%, transparent 30%, transparent 60%, #323232 90%)
          // ArkUI 色标第二项是位置，透明度须写进颜色本身（nbk_90 / nbk_transparent）
          colors: [
            [$r('app.color.nbk_90'), 0.0],
            [$r('app.color.nbk_transparent'), 0.3],
            [$r('app.color.nbk_transparent'), 0.6],
            [$r('app.color.nbk_90'), 0.9],
            [$r('app.color.nbk_90'), 1.0]
          ]
        })

      // 左上返回 / 右上分享（叠在大图上）
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.arrow_left'))
            .fontSize(24)
            .fontColor([$r('app.color.on_og')])
        }
        .width(40)
        .height(40)
        .onClick(() => this.onBack())

        Blank()

        Stack() {
          SymbolGlyph($r('sys.symbol.share'))
            .fontSize(24)
            .fontColor([$r('app.color.on_og')])
        }
        .width(40)
        .height(40)
        .onClick(() => this.onShare())
      }
      .position({ x: 0, y: 0 })
      .width('100%')
      .padding({
        left: 12,
        right: 12,
        top: this.topSafeHeight + 8,
        bottom: 8
      })

      // 底部标题 + 作者
      Column() {
        // 官方继承 body 14px/20px，无 bold
        Text(this.album!.name)
          .fontSize(14)
          .lineHeight(20)
          .fontColor($r('app.color.on_og'))
        // 官方：de.author?.map(e => <span className="text-og">{e}</span>)，多 span 横排自然换行
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
          ForEach(this.parseAuthorList(this.album!.author), (name: string) => {
            Text(name)
              .fontSize(14)
              .lineHeight(20)
              .fontColor($r('app.color.og'))
          }, (name: string, index: number) => `${name}_${index}`)
        }
        .width('100%')
        .margin({ top: 2 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(this.bannerHeightValue)
  }

  /** 官方 nav：三等分，选中项橙色 2px 下划线；floating=true 为吸顶副本，不参与吸顶判定 */
  @Builder
  TabBarHeader(floating: boolean = false) {
    Row() {
      ForEach([
        this.resourceText($r('app.string.detail_menu_items_0')),
        this.resourceText($r('app.string.detail_menu_items_1')),
        this.resourceText($r('app.string.detail_menu_items_2'))
      ], (label: string, index: number) => {
        Column() {
          Text(label)
            .fontSize(14)
            .fontColor(this.activeTab === index ? $r('app.color.og') : $r('app.color.fg'))
            .padding({ top: 8, bottom: 8 })
          Row()
            .width('100%')
            .height(2)
            .backgroundColor(this.activeTab === index ? $r('app.color.og') : Color.Transparent)
        }
        .layoutWeight(1)
        .onClick(() => {
          animateTo({ duration: 200 }, () => {
            this.activeTab = index;
          });
          if (index === 2 && !this.commentsLoaded) {
            this.loadComments();
          }
        })
      }, (label: string) => label)
    }
    .width('100%')
    .height(40)
    .backgroundColor($r('app.color.default_bg'))
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      if (!floating) {
        this.tabRowGlobalY = Number(newArea.globalPosition.y);
        // 用窗口绝对坐标判断 header 是否已吸顶到 topSafeHeight
        // 去掉 +1 容差：header 顶边未贴合 topSafeHeight 前不显示，避免露出细缝
        this.headerStuck = Number(newArea.globalPosition.y) <= this.topSafeHeight;
      }
    })
  }

  /** 官方 #chip 分组（作者 / 登场人物 / 作品） */
  @Builder
  ChipSection(title: Resource, items: string[]) {
    if (items.length > 0) {
      Column() {
        Text(title)
          .fontSize(14)
          .fontColor($r('app.color.fg'))
          .width('100%')
          .margin({ bottom: 6 })
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(items, (item: string) => {
            Text(`#${item}`)
              .fontSize(13)
              .fontColor($r('app.color.gy'))
              .padding({
                left: 6,
                right: 6,
                top: 4,
                bottom: 4
              })
              .borderRadius(4)
              .border({ width: 1, color: $r('app.color.gy') })
              .margin({
                left: 4,
                right: 4,
                top: 4,
                bottom: 4
              })
              .onClick(() => {
                if (item) {
                  navPush('SearchPage', { keyword: item } as SearchPageParams);
                }
              })
          }, (item: string) => item)
        }
      }
      .width('100%')
      .margin({ top: 16 })
      .alignItems(HorizontalAlign.Start)
    }
  }

  /** 官方评论分页头部：遵守社区规范提示行 + 开启新话题行 */
  @Builder
  CommentsHeader() {
    Column() {
      // 官方：bg-white flex justify-center text-bbk py-4，
      // 按官方 [0,3) / [3,9) / [9,30) 切片 common_q.communityGuidelines，中间橙色加粗可点
      // 官方 :root font-size:.8rem = 12.8px，提示行无左右 padding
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
      .backgroundColor($r('app.color.white_bbk'))

      // 官方中心话题输入行：sticky bottom-0 bg-bbk h-20，输入框无浅色背景（浏览器默认白）+ dark:bg-bk
      Row() {
        Row() {
          Text($r('app.string.forum_start_new_topic'))
            .fontSize(13)
            .fontColor($r('app.color.lgy'))
        }
        .width('83.3%')
        .height(32)
        .backgroundColor($r('app.color.white_bk'))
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
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** 官方目录：p-3，按 10 话分组，只展开一组，两列网格，选中橙色/已读白底橙字 */
  @Builder
  CatalogPage() {
    Column() {
      if (this.chapterGroups().length > 0) {
        ForEach(this.chapterGroups(), (group: PhotoViewModel[], episode: number) => {
          Column() {
            // 分组头：第{首话}话~第{10*ceil(首话/10)}话
            Text(`${this.resourceText($r('app.string.detail_episode_prefix'))}${group[0].index}${this.resourceText(
              $r('app.string.detail_episode_suffix'))}~${this.resourceText(
              $r('app.string.detail_episode_prefix'))}${10 *
              Math.ceil((group[0].index > 0 ? group[0].index : 1) / 10)}${this.resourceText(
              $r('app.string.detail_episode_suffix'))}`)
              .fontSize(14)
              .fontColor(this.expandedEpisode === episode ? $r('app.color.on_og') : $r('app.color.fg'))
              .border({ width: 1, color: '#cccccc' })
              .borderRadius(6)
              .padding(12)
              .width('100%')
              .backgroundColor(this.expandedEpisode === episode ? $r('app.color.og') : Color.Transparent)
              .margin({ bottom: 16 })
              .onClick(() => {
                this.expandedEpisode = episode;
              })

            if (this.expandedEpisode === episode) {
              Grid() {
                ForEach(group, (photo: PhotoViewModel) => {
                  GridItem() {
                    Text(`${this.resourceText($r('app.string.detail_episode_prefix'))}${photo.index}${this.resourceText(
                      $r('app.string.detail_episode_suffix'))}\u00a0${photo.name}`)
                      .fontSize(14)
                      .fontColor(
                        this.activeChapterId === photo.id ? $r('app.color.on_og') :
                          photo.isRead ? $r('app.color.og') : $r('app.color.fg'))
                      .border({ width: 1, color: '#bbbbbb' })
                      .borderRadius(6)
                      .padding(12)
                      .width('100%')
                      .backgroundColor(
                        this.activeChapterId === photo.id ? $r('app.color.og') :
                          photo.isRead ? $r('app.color.on_og') : Color.Transparent)
                      .onClick(() => this.onChapterClick(photo))
                  }
                }, (photo: PhotoViewModel) => `${photo.id}_${photo.isRead}`)
              }
              .columnsTemplate('1fr 1fr')
              .columnsGap(8)
              .rowsGap(8)
              .width('100%')
              .margin({ bottom: 40 })
            }
          }
          .width('100%')
        }, (group: PhotoViewModel[]) => `${group[0].id}`)
      } else {
        Text($r('app.string.detail_no_more_chapters'))
          .fontSize(14)
          .fontColor($r('app.color.lgy'))
          .textAlign(TextAlign.Center)
          .width('100%')
          .margin({ top: 32 })
      }
    }
    .width('100%')
    .padding(12)
    .alignItems(HorizontalAlign.Start)
  }

  /** 评论卡片调用 */
  @Builder
  CommentItemView(comment: CommentInfo, index: number) {
    CommentItemComponent({
      comment: comment,
      index: index + 1,
      onSendReply: (commentId: string, text: string): void => {
        this.handleSendReply(commentId, comment.linkBookId, text);
      },
      onDeleteComment: this.handleDeleteComment,
      currentAlbumId: this.albumId,
      linkClickable: false
    })
      .margin({ top: 8, left: 12, right: 12 })
  }

  /** 首屏空态 / 加载中 / 加载失败 */
  @Builder
  CommentEmpty() {
    if (this.commentLoading && this.listScrollMode) {
      // 官方 1681 非 click 模式：列表下方居中显示 80px loading.gif（无文案）
      Row() {
        Image($r('app.media.loading'))
          .width(80)
          .height(80)
          .objectFit(ImageFit.Contain)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 24, bottom: 24 })
    } else if (this.commentLoadFailed && this.comments.length === 0) {
      Column() {
        Text('加载失败')
          .fontSize(16).fontColor($r('app.color.lgy'))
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
    } else if (!this.commentLoading) {
      Text($r('app.string.forum_no_comments_yet'))
        .fontSize(16)
        .fontColor($r('app.color.lgy'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 40 })
    }
  }

  /** 加载更多 / 失败 / 没有更多：滑动模式显示底部提示；翻页模式仅失败时显示重试 */
  @Builder
  CommentFooter() {
    if (!this.listScrollMode) {
      if (this.commentLoadFailed) {
        Row() {
          Text('加载失败')
            .fontSize(13).fontColor($r('app.color.lgy'))
          Text($r('app.string.crash_reload'))
            .fontSize(13).fontColor($r('app.color.og')).margin({ left: 12 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 16, bottom: 16 })
        .onClick(() => {
          this.loadCommentPage(this.commentPage, true);
        })
      }
    } else if (this.commentLoading) {
      // 官方 1681 滑动模式底部：小 spinner + comic.pull_to_load
      Row() {
        LoadingProgress()
          .width(12)
          .height(12)
          .color($r('app.color.lgy'))
        Text($r('app.string.comic_pull_to_load'))
          .fontSize(13).fontColor($r('app.color.lgy')).margin({ left: 8 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 16, bottom: 16 })
    } else if (this.commentLoadFailed) {
      Row() {
        Text('加载失败')
          .fontSize(13).fontColor($r('app.color.lgy'))
        Text($r('app.string.crash_reload'))
          .fontSize(13).fontColor($r('app.color.og')).margin({ left: 12 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 16, bottom: 16 })
      .onClick(() => {
        this.loadMoreComments(true);
      })
    } else if (this.comments.length < this.commentTotal) {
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

  build() {
    NavDestination() {
      Stack() {
        Column() {
          // ── 全屏内容 ──
          if (this.isLoading) {
            Column() {
              this.DetailNavTitle()
              // 首屏加载由外层 LoadingDialog 覆盖层承担，这里仅占位
              Column()
                .width('100%')
                .layoutWeight(1)
            }
            .width('100%')
            .layoutWeight(1)
          } else if (this.album) {
            Refresh({ refreshing: $$this.isRefreshing }) {
              Scroll(this.resultScroller) {
                Column() {
                  // 大图从屏幕顶部开始，延伸进状态栏
                  this.DetailBanner()

                  // 官方：图片区外紧接通栏「开始阅读/继续阅读」，直角
                  if (this.album) {
                    Button(this.hasRead
                      ? $r('app.string.detail_continue_reading') : $r('app.string.detail_start_reading'))
                      .width('100%')
                      .height(56)
                      .borderRadius(0)
                      .fontSize(18)
                      .fontColor($r('app.color.on_og'))
                      .backgroundColor($r('app.color.og'))
                      .onClick(() => this.readCurrentChapter())
                  }

                  this.TabBarHeader()

                  if (this.activeTab === 0) {
                    this.IntroPage()
                  } else if (this.activeTab === 1) {
                    this.CatalogPage()
                  } else {
                    this.CommentsHeader()
                    // 官方 click 模式：列表上方居中显示 loading.gif（80px）
                    if (!this.listScrollMode && this.commentLoading) {
                      Row() {
                        Image($r('app.media.loading'))
                          .width(80)
                          .height(80)
                          .objectFit(ImageFit.Contain)
                      }
                      .width('100%')
                      .justifyContent(FlexAlign.Center)
                      .padding({ top: 24, bottom: 24 })
                    }
                    // 评论区复用 PagedGridList：scrollMode 跟随全局翻页设置，
                    // 翻页模式内置 PageNavigationBar；滑动模式由外层 Scroll 触底加载
                    PagedGridList({
                      itemCount: this.comments.length,
                      dataVersion: this.commentDataVersion,
                      columnsTemplate: '1fr',
                      rowsGap: 0,
                      contentLeft: 0,
                      contentRight: 0,
                      contentTop: 0,
                      contentBottom: 0,
                      scrollMode: this.listScrollMode,
                      useOwnScroll: false,
                      loadMoreLocked: this.commentLoading,
                      currentPage: this.commentPage,
                      totalPages: this.commentPages(),
                      itemBuilder: (index: number) => {
                        this.CommentItemView(this.comments[index], index)
                      },
                      emptyBuilder: () => {
                        this.CommentEmpty()
                      },
                      footerBuilder: () => {
                        this.CommentFooter()
                      },
                      keyBuilder: (index: number) => this.comments[index]?.id ?? `${index}`,
                      onPageChange: (page: number): void => {
                        this.loadCommentPage(page);
                      }
                    })
                  }

                  Column().height(this.bottomSafeHeight + 24)
                }
                .width('100%')
                .constraintSize({ minHeight: '100%' })
                .justifyContent(FlexAlign.Start)
              }
              .width('100%')
              .height('100%')
              .scrollBar(BarState.Off)
              .onAreaChange((_oldArea: Area, newArea: Area) => {
                this.scrollViewportY = Number(newArea.globalPosition.y);
              })
              .onDidScroll(() => {
                // 离开底部时解锁下一次触底加载
                if (this.activeTab === 2 && !this.resultScroller.isAtEnd()) {
                  this.commentLoadArmed = true;
                }
                this.showBackTop = this.resultScroller.currentOffset().yOffset > 500;
              })
              .onReachEnd(() => {
                if (this.activeTab === 2 && this.listScrollMode) {
                  this.loadMoreComments();
                }
              })
            }
            .onRefreshing(() => {
              this.pullRefresh();
            })
            .width('100%')
            .layoutWeight(1)
          } else {
            Column() {
              this.DetailNavTitle()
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
                  .onClick(() => this.loadDetail())
              }
              .width('100%')
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
            }
            .width('100%')
            .layoutWeight(1)
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.default_bg'))

        // 首屏加载：复用 LoadingDialog 覆盖层（对应官方 25764）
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

        // 吸顶态：补状态栏缺口并固定 TabBar（替代 List.sticky）
        if (this.headerStuck) {
          Column() {
            Row()
              .width('100%')
              .height(this.topSafeHeight)
              .backgroundColor($r('app.color.default_bg'))
              .hitTestBehavior(HitTestMode.None)
            this.TabBarHeader(true)
          }
          .width('100%')
          .position({ x: 0, y: 0 })
        }
        ShareSheet({ isShow: $showShareSheet, shareUrl: $shareUrl })
        NewTopicSheet({
          isShow: $showNewTopicSheet,
          queryId: this.albumId,
          onPublish: (text: string) => {
            this.newTopicText = text;
            this.onSendNewTopic();
          }
        })

        BackTopButton({
          visible: this.showBackTop,
          onTap: () => {
            this.resultScroller.scrollTo({
              xOffset: 0,
              yOffset: 0,
              animation: { duration: 300, curve: Curve.EaseInOut }
            });
          }
        })
      }
      .width('100%')
      .height('100%')
      .bindSheet(this.showDownloadGuideSheet!!, this.DownloadGuideSheetBuilder(), {
        height: SheetSize.FIT_CONTENT,
        dragBar: false,
        showClose: true,
        preferType: SheetType.BOTTOM,
        backgroundColor: Color.Transparent,
        systemMaterial: this.dialogMaterial
      })
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
    .onShown(() => this.onPageShow())
  }

  onBack(): void {
    let related = getRelatedQuery();
    if (related.length > 0 && related !== String(this.albumId)) {
      let targetId = parseInt(related) || 0;
      if (targetId > 0) {
        if (this.hasRelatedInStack(targetId)) {
          navPop();
        } else {
          clearRelatedQuery();
          navReplace('AlbumDetailPage', { albumId: targetId, albumName: '' } as AlbumDetailParams);
        }
        return;
      }
    }
    navPop();
  }

  /** 加载中 / 失败态的简易返回栏 */
  @Builder
  DetailNavTitle() {
    Row() {
      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(24)
          .fontColor([$r('app.color.on_og')])
      }
      .width(40)
      .height(40)
      .onClick(() => this.onBack())

      Blank()

      Stack() {
        SymbolGlyph($r('sys.symbol.share'))
          .fontSize(24)
          .fontColor([$r('app.color.on_og')])
      }
      .width(40)
      .height(40)
      .onClick(() => this.onShare())
    }
    .width('100%')
    .height(48 + this.topSafeHeight)
    .padding({
      left: 12,
      right: 12,
      top: this.topSafeHeight + 4,
      bottom: 4
    })
    .backgroundColor($r('app.color.nbk'))
  }

  /** 翻页后回到评论区入口顶部（对齐官方 scrollIntoView） */
  private jumpToComments(): void {
    let targetY: number = this.tabRowGlobalY - this.scrollViewportY
      + this.resultScroller.currentOffset().yOffset;
    if (targetY > 0) {
      this.resultScroller.scrollTo({
        xOffset: 0,
        yOffset: targetY,
        animation: { duration: 300, curve: Curve.EaseInOut }
      });
    }
  }

  /** 评论首屏：DataResource.comments + LoadIfMissing */
  private async loadComments(): Promise<void> {
    if (this.commentsLoading) {
      return;
    }
    this.commentsLoading = true;
    this.commentLoading = true;
    this.commentLoadFailed = false;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments('manhua', this.albumId.toString(), 1), DataPolicy.LoadIfMissing);
      if (snap !== null) {
        this.comments = snap.comments;
        this.commentTotal = snap.total;
        this.commentPage = 1;
        // 每页条数按第一页实际返回对齐服务端分页；单页时直接取总数
        this.commentPageSize = snap.comments.length > 0 && snap.total > snap.comments.length
          ? snap.comments.length : Math.max(1, snap.total);
        this.commentDataVersion++;
        this.commentLoadArmed = true;
        this.commentsLoaded = true;
      }
    } catch (err) {
      console.error('[AlbumDetailPage] loadComments error:', JSON.stringify(err));
      this.commentLoadFailed = true;
    } finally {
      this.commentsLoading = false;
      this.commentLoading = false;
    }
  }

  /** 评论总页数（官方 ceil(total / pageSize)） */
  private commentPages(): number {
    return Math.max(1, Math.ceil(this.commentTotal / Math.max(1, this.commentPageSize)));
  }

  /** 翻页模式：加载指定页并整体替换评论列表；切换后回到评论区入口 */
  private async loadCommentPage(page: number, force: boolean = false): Promise<void> {
    let target: number = Math.min(Math.max(page, 1), this.commentPages());
    if ((target === this.commentPage && !force) || this.commentsLoading) {
      return;
    }
    this.commentsLoading = true;
    this.commentLoading = true;
    this.commentLoadFailed = false;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments('manhua', this.albumId.toString(), target), DataPolicy.LoadIfMissing);
      if (snap !== null) {
        this.comments = snap.comments;
        this.commentTotal = snap.total;
        this.commentPage = target;
        this.commentDataVersion++;
        this.jumpToComments();
      }
    } catch (err) {
      console.error('[AlbumDetailPage] loadCommentPage error:', JSON.stringify(err));
      this.commentLoadFailed = true;
    } finally {
      this.commentsLoading = false;
      this.commentLoading = false;
    }
  }

  /** 设置页切换「翻页 / 滑动」：重置到第 1 页重载评论区 */
  private onListModeChanged(): void {
    if (!this.commentsLoaded) {
      return;
    }
    this.commentPage = 1;
    this.commentLoadArmed = true;
    this.loadComments();
  }

  /** 滑动模式：追加下一页到评论列表，Scroll 的 yOffset 不变，新页自然落在下方 */
  private async loadMoreComments(force: boolean = false): Promise<void> {
    if ((!this.commentLoadArmed && !force) || this.commentsLoading || this.comments.length >= this.commentTotal) {
      return;
    }
    this.commentLoadArmed = false;
    let next = this.commentPage + 1;
    this.commentsLoading = true;
    this.commentLoading = true;
    this.commentLoadFailed = false;
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.comments('manhua', this.albumId.toString(), next), DataPolicy.LoadIfMissing);
      if (snap !== null) {
        this.comments = this.comments.concat(snap.comments);
        this.commentTotal = snap.total;
        this.commentPage = next;
        this.commentDataVersion++;
        // 布局更新后再解锁；加载完成瞬间仍贴底时不解锁，避免同一次触底连发下一页
        setTimeout(() => {
          if (this.activeTab !== 2 || !this.resultScroller.isAtEnd()) {
            this.commentLoadArmed = true;
          }
        }, 0);
      } else {
        this.commentLoadArmed = true;
      }
    } catch (err) {
      console.error('[AlbumDetailPage] loadMoreComments error:', JSON.stringify(err));
      this.commentLoadFailed = true;
    } finally {
      this.commentsLoading = false;
      this.commentLoading = false;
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
        await this.repo.clearPrefix('comments:');
        await this.loadComments();
      }
    } catch (err) {
      ErrorCenter.report(err, '删除失败');
    }
  }

  /** 评论回复：登录检查 + 发送 + 清空本地评论页重载 */
  private async handleSendReply(commentId: string, _albumId: string, text: string): Promise<void> {
    if (this.isSendingReply) {
      return;
    }
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    this.isSendingReply = true;
    try {
      let msg = await this.apiService.forumSend(this.albumId.toString(), text, commentId);
      // 写操作后清内存态，loadComments 自带 commentsLoading 锁，这里不能再持有同一把锁
      await this.repo.clearPrefix('comments:');
      await this.loadComments();
      this.showToast(msg || '回复成功', 1500);
    } catch (err) {
      console.error('[AlbumDetailPage] handleSendReply error:', JSON.stringify(err), (err as Error)?.stack);
      ErrorCenter.report(err, '回复失败，请重试');
    } finally {
      this.isSendingReply = false;
    }
  }

  /** 官方 Re('like', K)：本地 likedItems 去重 + addLike + toast 服务端 msg */
  private async toggleLike(id: number): Promise<void> {
    if (this.likedIds.includes(id)) {
      this.showToast(this.resourceText($r('app.string.snack_already_rated')));
      return;
    }
    let cache = this.cacheManager ?? await CacheManager.getInstance();
    // 官方：先写本地 likedItems，再请求服务端
    cache.addLikedItem(id);
    this.likedIds = [...this.likedIds, id];
    if (id !== this.albumId) {
      this.relatedLikedIds = [...this.relatedLikedIds, id];
    }
    try {
      let res = await this.apiService.addLike({ 'id': id.toString() });
      let data = res?.data as Record<string, Object> | undefined;
      this.showToast(String(data?.msg ?? res?.message ?? ''));
    } catch (err) {
      ErrorCenter.report(err, '点赞失败，请重试');
    }
  }

  private onToggleLike(): void {
    this.toggleLike(this.albumId);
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
      this.favVerifyPromise = null;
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
   * 直接查询收藏列表确认当前漫画是否已收藏
   */
  async verifyFavorited(): Promise<void> {
    // 进页时的异步校验可能还在跑；点击收藏必须等它结束，否则状态会被旧结果覆盖
    if (this.favVerifyPromise !== null) return this.favVerifyPromise;
    if (this.favCheckedId === this.albumId) return;
    let pending = this.fetchFavoriteState();
    this.favVerifyPromise = pending;
    try {
      await pending;
    } finally {
      this.favVerifyPromise = null;
    }
  }

  /**
   * 分页确认收藏态：第一页可能不含当前作品，误判为未收藏会让 toggle 变成取消收藏。
   * 参考客户端从收藏列表取权威状态，这里保持同一口径（详情 API 的 is_favorite 不可靠）。
   */
  private async fetchFavoriteState(): Promise<void> {
    this.favCheckedId = this.albumId;
    let page = 1;
    let found = false;
    try {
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
        // 校验结果写回库，避免下次读库时被旧值覆盖
        await AlbumDao.setFavorite(this.albumId, found);
      }
    } catch (err) {
      console.error('[AlbumDetailPage] verifyFavorited error:', JSON.stringify(err));
    }
  }

  /** 官方连载通知按钮：仅已追踪时显示，点击触发 album_sertracking 取消追踪 */
  private async onToggleTrack(): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    try {
      let resp = await this.apiService.postNotificationsSertrack({ 'id': this.albumId.toString() });
      let data = resp?.data as Record<string, Object> | undefined;
      this.showToast(String(data?.msg ?? this.resourceText($r('app.string.member_v2_track_updated'))));
      if (resp?.code === 200) {
        this.isTracked = false;
      }
    } catch (err) {
      ErrorCenter.report(err, '操作失败，请稍后再试');
    }
  }

  /** 官方相关作品右下角标：Re('mark', id) 的核心收藏行为 */
  private async onToggleRelatedMark(work: JmRelatedWork): Promise<void> {
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    try {
      let result = await this.apiService.addFavorite(String(work.id));
      if (ApiService.isFavoriteActionOk(result)) {
        this.relatedFavoritedIds = [...this.relatedFavoritedIds, work.id];
        this.showToast(String(result?.msg ?? this.resourceText($r('app.string.snack_add_to_favorites_success'))));
      } else {
        this.showToast(String(result?.msg ?? '收藏操作失败，请重试'));
      }
    } catch (err) {
      ErrorCenter.report(err, '收藏操作失败，请重试');
    }
  }

  async onToggleFavorite(): Promise<void> {
    if (this.favLoading) return;
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    // 先拿到权威收藏态再决定 toggle 是收藏还是取消，避免旧状态导致反向操作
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

  /** 下载时自动收藏：遵循用户「收藏方式」设置，已收藏时不重复触发 */
  private async handleAutoFavoriteOnDownload(cache: CacheManager, onDone: () => void): Promise<void> {
    if (!cache.isAutoFavoriteOnDownloadEnabled() || !this.apiService.isLoggedIn() || this.favLoading) {
      onDone();
      return;
    }
    await this.verifyFavorited();
    if (this.isFavorited) {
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
        // 参考客户端是「先收藏、再由用户选夹」才有自然间隔；本端先选夹再连续两步请求，
        // 服务端收藏态可能未同步，失败后补一次短延迟重试。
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
            console.warn('[AlbumDetailPage] moveFavoriteToFolder failed:', JSON.stringify(moveErr));
          }
        }
      }
      // 收藏态写回库（详情页读库渲染，内存改了库不改会被旧值覆盖）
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

  /** 从本地专辑库与追踪列表恢复点赞/收藏/追踪态（官方 likedItems / trackList 对位） */
  private async loadAuxStates(): Promise<void> {
    let related = this.album?.related_list ?? [];
    let ids: number[] = [this.albumId];
    for (let work of related) {
      if (!ids.includes(work.id)) {
        ids.push(work.id);
      }
    }
    let liked = new Set<number>();
    let favorited = new Set<number>();
    try {
      let summaries = await MemoryCache.getInstance().summaries(ids);
      for (let summary of summaries) {
        if (summary.liked) {
          liked.add(summary.id);
        }
        if (summary.isFavorite) {
          favorited.add(summary.id);
        }
      }
    } catch (err) {
      console.warn('[AlbumDetailPage] loadAuxStates summaries failed:', JSON.stringify(err));
    }
    if (this.album?.liked) {
      liked.add(this.albumId);
    }
    let cache = await CacheManager.getInstance();
    for (let id of cache.getLikedItems()) {
      liked.add(id);
    }
    this.likedIds = Array.from(liked);
    console.info(`[AlbumDetailPage] loadAuxStates albumId=${this.albumId} liked=${JSON.stringify(this.likedIds)}`);
    this.relatedLikedIds = related.filter((work: JmRelatedWork): boolean => liked.has(work.id))
      .map((work: JmRelatedWork): number => work.id);
    this.relatedFavoritedIds = related.filter((work: JmRelatedWork): boolean => favorited.has(work.id))
      .map((work: JmRelatedWork): number => work.id);

    if (!this.apiService.isLoggedIn()) {
      return;
    }
    try {
      let resp = await this.apiService.notificationsTrackList({ 'page': '1' });
      let data = resp?.data as Record<string, Object> | undefined;
      let items = (data?.item ?? data?.list) as Array<Record<string, Object>> | undefined;
      this.isTracked = Array.isArray(items)
        && items.some((item: Record<string, Object>): boolean => String(item['id']) === String(this.albumId));
    } catch (err) {
      console.warn('[AlbumDetailPage] loadAuxStates track list failed:', JSON.stringify(err));
    }
  }

  // NavDestination 标准入口：参数与数据加载移入 onReady（原 router.getParams 时代在 aboutToAppear）
  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    let params = ctx.pathInfo.param as AlbumDetailParams | null;
    if (params) {
      this.albumId = params.albumId;
      this.albumName = params.albumName || '详情';
    }
    this.syncRelatedQuery();
    this.cacheManager = await CacheManager.getInstance();
    this.loadDetail();
  }

  /** 官方 Me === M && sessionStorage.removeItem("relatedQuery") */
  private syncRelatedQuery(): void {
    if (this.albumId > 0 && getRelatedQuery() === String(this.albumId)) {
      clearRelatedQuery();
    }
  }

  /** 来源详情页是否已在导航栈中（当前页之下） */
  private hasRelatedInStack(albumId: number): boolean {
    let stack = getNavPathStack();
    if (!stack) {
      return false;
    }
    let params: Array<AlbumDetailParams> =
      stack.getParamByName('AlbumDetailPage') as Array<AlbumDetailParams>;
    for (let i = 0; i < params.length - 1; i++) {
      let p = params[i];
      if (p && p.albumId === albumId) {
        return true;
      }
    }
    return false;
  }

  /** Toast 统一走 ErrorCenter（全局 UIContext + 去重） */
  private showToast(message: string, duration: number = 2000): void {
    ErrorCenter.toast(message, duration);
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

  /** 与 CategoryView / SearchPage 同款沉浸光感自定义弹窗 */
  private openDetailHelpDialog(): void {
    this.getUIContext().getPromptAction().openCustomDialog({
      builder: () => {
        this.DetailHelpDialogContent();
      },
      autoCancel: true,
      alignment: DialogAlignment.Center,
      width: '90%',
      cornerRadius: 16,
      backgroundColor: Color.Transparent,
      backgroundBlurStyle: BlurStyle.NONE,
      systemMaterial: this.dialogMaterial
    }).then((id: number) => {
      this.helpDialogId = id;
    });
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
        .fill($r('app.color.og'))
        .margin({ top: 9 })

      Text(text)
        .fontSize(14)
        .fontColor($r('app.color.gy'))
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
        .fontColor($r('app.color.fg'))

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
          .fontColor($r('app.color.gy'))
          .backgroundColor($r('app.color.page_alt'))
          .borderRadius(20)
          .padding({ left: 20, right: 20 })
          .onClick(() => {
            this.showDownloadGuideSheet = false;
          })

        Button('前往下载管理页')
          .height(40)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.on_og'))
          .backgroundColor($r('app.color.og'))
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

  @Builder
  statItem(symbol: Resource, text: string, hasRightMargin: boolean = true) {
    Row({ space: 4 }) {
      SymbolGlyph(symbol)
        .fontSize(13)
        .fontColor([$r('app.color.lgy')])
      Text(text)
        .fontSize(12)
        .fontColor($r('app.color.lgy'))
    }
    .alignItems(VerticalAlign.Center)
    .margin({ right: hasRightMargin ? 16 : 0 })
  }

  private closeDetailHelpDialog(): void {
    if (this.helpDialogId >= 0) {
      this.getUIContext().getPromptAction().closeCustomDialog(this.helpDialogId);
      this.helpDialogId = -1;
    }
  }

  /** 页数是整数，接口偶发带小数（如 1234.0），按整数显示 */
  private formatPageCount(raw?: string): string {
    if (!raw) {
      return '0';
    }
    let n = Number(raw);
    if (!Number.isFinite(n)) {
      return raw;
    }
    return `${Math.round(n)}`;
  }

  /** 官方 JM{id} 点击复制并提示 snack.copy_success */
  private onCopyJmId(): void {
    try {
      let data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, String(this.albumId));
      pasteboard.getSystemPasteboard().setData(data);
      this.showToast(this.resourceText($r('app.string.snack_copy_success')));
    } catch (err) {
      ErrorCenter.report(err, '复制失败');
    }
  }

  /** 开启新话题：发表后清空本地评论页重载 */
  private async onSendNewTopic(): Promise<void> {
    let text = this.newTopicText.trim();
    if (!text || this.isSendingReply) {
      return;
    }
    if (!this.apiService.isLoggedIn()) {
      ErrorCenter.promptLogin();
      return;
    }
    this.isSendingReply = true;
    try {
      let msg = await this.apiService.forumSend(this.albumId.toString(), text, '');
      this.newTopicText = '';
      await this.repo.clearPrefix('comments:');
      await this.loadComments();
      this.showToast(msg || '评论成功', 1500);
    } catch (err) {
      ErrorCenter.report(err, '评论失败，请重试');
    } finally {
      this.isSendingReply = false;
    }
  }

  /** 字符串资源取文本（与 HomeView.resourceText 同款，供按官方下标切片用） */
  private resourceText(resource: Resource): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  /** 官方社区规范公告弹窗（common_q.communityGuidelines + 1~9，同款沉浸光感材质） */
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

  private ruleText(index: number): string {
    try {
      return getContext(this).resourceManager.getStringByNameSync(`common_q_communityGuidelines${index}`);
    } catch (err) {
      return '';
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
    let host = this.apiService.getMainWebHost();
    this.shareUrl = host.length > 0 ? `${host}/album/${this.albumId}` : '';
    this.loadAuxStates();
  }

  /** 官方目录按 10 话一组（第 1~10 话、第 11~20 话…） */
  private chapterGroups(): PhotoViewModel[][] {
    let groups: PhotoViewModel[][] = [];
    let current: PhotoViewModel[] = [];
    let lastKey: number = -1;
    for (const photo of this.chapters) {
      let sort = photo.index > 0 ? photo.index : 1;
      let key = Math.ceil(sort / 10);
      if (lastKey !== -1 && key !== lastKey) {
        groups.push(current);
        current = [];
      }
      lastKey = key;
      current.push(photo);
    }
    if (current.length > 0) {
      groups.push(current);
    }
    return groups;
  }

  /** 阅读入口：优先续读上次章节（内容区「开始阅读」按钮与握姿胶囊共用） */
  private readCurrentChapter(): void {
    // 官方：无 series 时用 albumId 直接作为 readId 进入阅读
    if (this.chapters.length === 0) {
      navPush('ImageViewerPage', {
        photoId: String(this.albumId),
        photoName: this.albumName,
        scrambleId: 0,
        albumId: this.albumId,
        albumName: this.albumName,
        chaptersStr: '[]',
        currentChapterIndex: 0
      } as ImageViewerParams);
      return;
    }
    if (this.hasRead && this.lastReadChapterId) {
      let idx = this.chapters.findIndex(ch => ch.photoId === this.lastReadChapterId);
      this.onChapterClick(this.chapters[idx >= 0 ? idx : 0]);
    } else {
      this.onChapterClick(this.chapters[0]);
    }
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function AlbumDetailPageBuilder() {
  AlbumDetailPage();
}
