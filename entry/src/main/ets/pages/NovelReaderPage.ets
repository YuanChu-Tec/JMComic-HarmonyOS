import { ApiService } from '../network/ApiService';
import { CacheManager } from '../services/CacheManager';
import { ErrorCenter } from '../common/ErrorCenter';
import { navPop, navPush, openInBrowser } from '../common/NavHelper';
import { NovelDetailParams, NovelReaderParams } from '../common/RouteParams';
import {
  FavoriteFolderItem, NovelActionData, NovelFavoritesData
} from '../models/dto/ApiDto';
import { CommentInfo } from '../models/ComicAlbum';
import { CommentItemComponent } from '../components/CommentItem';
import { CoverImageView } from '../components/CoverImageView';
import { FolderSelectDialog } from '../components/FolderSelectDialog';
import { LoadingDialog } from '../components/LoadingDialog';
import { BackTopButton } from '../components/BackTopButton';
import { Novel, NovelChapter, NovelChapterText, NovelRelatedRef } from '../models/Novel';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { DataResource } from '../repository/Resource';
import {
  CommentPageSnapshot,
  NovelChapterTextSnapshot,
  NovelDetailSnapshot
} from '../repository/ResourceProvider';
import { NovelBuyDialog } from './NovelDetailPage';

const NOVEL_LIKE_PREF: string = 'pref_novel_like_items';
const NOVEL_MARK_PREF: string = 'pref_novel_mark_items';
const NOVEL_READ_PREF: string = 'pref_novel_read';
const NOVEL_FONT_SIZE_PREF: string = 'pref_novel_font_size';
const NOVEL_LANG_PREF: string = 'pref_novel_lang';

/** 官方字号档位：text-base / text-lg / text-xl / text-2xl / text-3xl */
const FONT_SIZES: number[] = [16, 18, 20, 24, 30];
const FONT_LABELS: string[] = ['极小', '小', '一般', '大', '超大'];

/** 官方 /novels/detail/read（模块 36193）：小说阅读页 */
@Component
struct NovelReaderPage {
  @State title: string = '';
  @State novel: Novel | null = null;
  @State chapter: NovelChapterText | null = null;
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State fontSizeValue: number = 50;
  @State lang: string = 'cn';
  @State tab: number = 1;
  @State likedIds: Set<string> = new Set<string>();
  @State markedIds: Set<string> = new Set<string>();
  @State readNcids: Set<string> = new Set<string>();
  @State folderList: FavoriteFolderItem[] = [];
  @State comments: CommentInfo[] = [];
  @State commentTotal: number = 0;
  @State commentText: string = '';
  @State captchaProblem: string = '';
  @State captchaAnswer: string = '';
  @State captchaInput: string = '';
  @State captchaError: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 官方 77397：滚动超过 500 显示回顶浮层按钮 */
  @State showBackTop: boolean = false;
  @StorageProp('isLoggedIn') loggedIn: boolean = false;

  private api: ApiService = ApiService.getInstance();
  private repo: DataRepository = DataRepository.getInstance();
  private cache: CacheManager | null = null;
  private scroller: Scroller = new Scroller();
  private nid: string = '';
  private ncid: string = '';
  private filter: string = '';
  private novelReadMap: Record<string, string[]> = {};
  private pendingMarkAid: string = '';
  private buyChapterNcid: string = '';
  private folderDialogController: CustomDialogController | null = null;
  private buyDialogController: CustomDialogController | null = null;
  private fontDialogController: CustomDialogController | null = null;
  private moreDialogController: CustomDialogController | null = null;
  private isPulling: boolean = false;
  /** 评论区入口定位：用于点击底部「评论区」时滚到正文末尾（对齐官方 scrollIntoView） */
  private scrollViewportY: number = 0;
  private tabRowGlobalY: number = 0;
  /** 正文 HTML 渲染：TextController + StyledString.fromHtml（官方 dangerouslySetInnerHTML 的鸿蒙等价） */
  private bodyController: TextController = new TextController();
  private styledBody: StyledString | null = null;
  private bodyTextMounted: boolean = false;
  private bodySeq: number = 0;

  // ─── 辅助 ───

  @Builder
  BottomBarItem(symbol: Resource, label: Resource, active: boolean, onClick: () => void) {
    Column({ space: 2 }) {
      SymbolGlyph(symbol)
        .fontSize(26)
        .fontColor([active ? $r('app.color.og') : $r('app.color.gy')])
      Text(label)
        .fontSize(12)
        .fontColor(active ? $r('app.color.og') : $r('app.color.gy'))
    }
    .layoutWeight(1)
    .onClick(onClick)
  }

  @Builder
  BottomBar() {
    Row() {
      this.BottomBarItem($r('sys.symbol.textformat'), $r('app.string.setting_font'), false,
        () => {
          this.openFontDialog();
        })
      this.BottomBarItem($r('sys.symbol.chevron_forward'), $r('app.string.novel_next_chapter'), false,
        () => {
          this.openNextChapter();
        })
      this.BottomBarItem($r('sys.symbol.ellipsis_message'), $r('app.string.nav_forum'), false,
        () => {
          this.jumpToComments();
        })
      this.BottomBarItem(
        this.markedIds.has(this.nid)
          ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'),
        $r('app.string.detail_favorites'),
        this.markedIds.has(this.nid),
        () => {
          this.onMark();
        })
      this.BottomBarItem($r('sys.symbol.ellipsis_circle'), $r('app.string.novel_more'), false,
        () => {
          this.moreDialogController = new CustomDialogController({
            builder: NovelMoreDialog({
              liked: this.likedIds.has(this.nid),
              onLike: (): void => {
                this.onLike();
              },
              onCommunity: (): void => {
                openInBrowser('https://discord.com/invite/V74p7HM');
              }
            }),
            autoCancel: true,
            alignment: DialogAlignment.Bottom,
            customStyle: false
          });
          this.moreDialogController.open();
        })
    }
    .width('100%')
    .constraintSize({ minHeight: 80 })
    .padding({ top: 12, bottom: this.bottomSafeHeight + 8 })
    .backgroundColor($r('app.color.bbk'))
    .justifyContent(FlexAlign.SpaceAround)
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  RelatedCard(item: NovelRelatedRef) {
    Column() {
      CoverImageView({
        src: this.relatedCover(item),
        imageAlt: `${item.id}`,
        viewWidth: 110,
        viewHeight: 152,
        onImageClick: () => navPush('NovelDetailPage',
          { nid: `${item.id}`, filter: this.filter } as NovelDetailParams)
      })
        .borderRadius(6)
        .clip(true)

      Text(item.name)
        .fontSize(13)
        .fontColor($r('app.color.gy'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(110)
        .margin({ top: 4 })
        .onClick(() => navPush('NovelDetailPage',
          { nid: `${item.id}`, filter: this.filter } as NovelDetailParams))
    }
    .width(110)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ReaderHeaderAction(_comment: CommentInfo) {
    Row({ space: 2 }) {
      SymbolGlyph($r('sys.symbol.minus_circle'))
        .fontSize(16)
        .fontColor([$r('app.color.og')])
      Text($r('app.string.novel_report'))
        .fontSize(12)
        .fontColor($r('app.color.og'))
    }
  }

  @Builder
  ReaderFooter(_comment: CommentInfo) {
    Row() {
      Blank()
      Text(`NVL${this.nid}`)
        .fontSize(12)
        .fontColor($r('app.color.gy'))
    }
    .width('100%')
    .margin({ top: 6 })
  }

  // ─── 加载 ───

  @Builder
  ReaderContent(comment: CommentInfo, fontSize: number, fontColor: Resource,
    lineHeight: number, marginTop: number) {
    Text(comment.content)
      .fontSize(fontSize)
      .fontColor(fontColor)
      .lineHeight(lineHeight)
      .width('100%')
      .margin({ top: marginTop })
  }

  @Builder
  EmptyReplyExtra() {
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          // 顶栏（官方 sticky top-safe，h-14 bg-bbk）
          Row() {
            Stack() {
              SymbolGlyph($r('sys.symbol.chevron_left'))
                .fontSize(24)
                .fontColor([$r('app.color.on_og')])
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor($r('app.color.nbk'))
            .onClick(() => navPop())

            Text(this.title)
              .fontSize(18)
              .fontColor($r('app.color.og'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .textAlign(TextAlign.End)
              .margin({ left: 8, right: 16 })
          }
          .width('100%')
          .padding({
            left: 12,
            right: 16,
            top: this.topSafeHeight + 4,
            bottom: 8
          })
          .backgroundColor($r('app.color.bbk'))

          Refresh({ refreshing: $$this.isRefreshing }) {
            Scroll(this.scroller) {
              Column() {
                // 官方小说名段落：bg-white text-2xl mt-4 p-4 dark:bg-gy
                Text(this.title)
                  .fontSize(24)
                  .fontColor($r('app.color.fg'))
                  .width('100%')
                  .padding(16)
                  .margin({ top: 16 })
                  .backgroundColor($r('app.color.white_bbk'))

                // 官方正文卡：bg-white p-4 text-2xl dark:bg-bbk（不迁广告位）
                Column() {
                  Text(this.chapter?.name ?? '')
                    .fontSize(this.fontSize())
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.fg_tgy'))
                    .width('100%')
                    .padding({ top: 20, bottom: 20 })

                  // 官方 dangerouslySetInnerHTML 的鸿蒙等价：fromHtml 自动解析标签与 HTML 实体
                  Text('', { controller: this.bodyController })
                    .fontSize(this.fontSize())
                    .lineHeight(Math.round(this.fontSize() * 1.6))
                    .fontColor($r('app.color.fg_tgy'))
                    .width('100%')
                    .onAppear(() => {
                      this.bodyTextMounted = true;
                      if (this.styledBody !== null) {
                        this.bodyController.setStyledString(this.styledBody);
                      }
                    })
                    .onDisAppear(() => {
                      this.bodyTextMounted = false;
                    })
                }
                .width('100%')
                .padding(16)
                .backgroundColor($r('app.color.white_bbk'))
                .constraintSize({ minHeight: 200 })

                // 相关小说 / 评论 Tab（官方模块 20720）
                Row() {
                  Text($r('app.string.novel_related_novels'))
                    .fontSize(14)
                    .fontColor(this.tab === 1 ? $r('app.color.on_og') : $r('app.color.gy'))
                    .padding({
                      left: 16,
                      right: 16,
                      top: 8,
                      bottom: 8
                    })
                    .backgroundColor(this.tab === 1 ? $r('app.color.og') : Color.Transparent)
                    .onClick(() => {
                      this.tab = 1;
                    })

                  Row({ space: 4 }) {
                    Text($r('app.string.detail_comments'))
                      .fontSize(14)
                      .fontColor(this.tab === 2 ? $r('app.color.on_og') : $r('app.color.gy'))
                    if (this.commentTotal > 0) {
                      Text(`${this.commentTotal}`)
                        .fontSize(12)
                        .fontColor(this.tab === 2 ? $r('app.color.on_og') : $r('app.color.og'))
                        .backgroundColor(this.tab === 2 ? $r('app.color.og') : $r('app.color.on_og'))
                        .borderRadius(10)
                        .padding({ left: 6, right: 6 })
                    }
                  }
                  .padding({
                    left: 16,
                    right: 16,
                    top: 8,
                    bottom: 8
                  })
                  .backgroundColor(this.tab === 2 ? $r('app.color.og') : Color.Transparent)
                  .onClick(() => {
                    this.tab = 2;
                  })
                }
                .width('100%')
                .margin({ top: 12 })
                .onAreaChange((_oldArea: Area, newArea: Area) => {
                  this.tabRowGlobalY = Number(newArea.globalPosition.y);
                })

                if (this.tab === 1) {
                  Column() {
                    if (this.chapter !== null && this.chapter.related.length > 0) {
                      Scroll() {
                        Row({ space: 10 }) {
                          ForEach(this.chapter.related, (item: NovelRelatedRef) => {
                            this.RelatedCard(item)
                          }, (item: NovelRelatedRef) => `reader_related_${item.id}`)
                        }
                        .padding({ left: 12, right: 12 })
                      }
                      .scrollable(ScrollDirection.Horizontal)
                      .scrollBar(BarState.Off)
                      .width('100%')
                    } else {
                      Text($r('app.string.search_no_data_found'))
                        .fontSize(13)
                        .fontColor($r('app.color.lgy'))
                        .padding({ top: 24 })
                    }
                  }
                  .width('100%')
                } else {
                  Column() {
                    ForEach(this.comments, (item: CommentInfo) => {
                      CommentItemComponent({
                        comment: item,
                        headerActionBuilder: (c: CommentInfo): void => {
                          this.ReaderHeaderAction(c);
                        },
                        footerBuilder: (c: CommentInfo): void => {
                          this.ReaderFooter(c);
                        },
                        contentBuilder: (c: CommentInfo, fSize: number, fColor: Resource,
                          lHeight: number, mTop: number): void => {
                          this.ReaderContent(c, fSize, fColor, lHeight, mTop);
                        },
                        replyExtraBuilder: (): void => {
                          this.EmptyReplyExtra();
                        },
                        onSendReply: (commentId: string, text: string): void => {
                          this.sendNovelReply(commentId, text);
                        },
                        prefillBookId: false
                      })
                        .margin({ top: 8 })
                    }, (item: CommentInfo) => `reader_comment_${item.id}`)

                    Column({ space: 8 }) {
                      TextInput({ text: this.commentText, placeholder: '发表评论...' })
                        .width('100%')
                        .height(40)
                        .fontSize(14)
                        .backgroundColor($r('app.color.page_alt'))
                        .borderRadius(6)
                        .onChange((value: string) => {
                          this.commentText = value;
                        })

                      Row({ space: 8 }) {
                        Text(this.captchaProblem)
                          .fontSize(13)
                          .fontColor(this.captchaError ? '#FF5A5F' : $r('app.color.gy'))
                        TextInput({ text: this.captchaInput })
                          .width(80)
                          .height(32)
                          .fontSize(13)
                          .backgroundColor($r('app.color.page_alt'))
                          .borderRadius(4)
                          .onChange((value: string) => {
                            this.captchaInput = value;
                          })
                        Button('发送')
                          .height(32)
                          .fontSize(13)
                          .fontColor($r('app.color.on_og'))
                          .backgroundColor($r('app.color.og'))
                          .borderRadius(4)
                          .onClick(() => {
                            this.sendComment();
                          })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .margin({ top: 16 })
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12 })
                }
              }
              .width('100%')
              .constraintSize({ minHeight: '100%' })
              .justifyContent(FlexAlign.Start)
              .padding({ bottom: 24 })
            }
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Off)
            .onDidScroll(() => {
              this.showBackTop = this.scroller.currentOffset().yOffset > 500;
            })
            .onAreaChange((_oldArea: Area, newArea: Area) => {
              this.scrollViewportY = Number(newArea.globalPosition.y);
            })
          }
          .onRefreshing(() => {
            this.pullRefresh();
          })
          .layoutWeight(1)
          .width('100%')

          this.BottomBar()
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.default_bg'))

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
            this.scroller.scrollTo({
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
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
  }

  private fontSize(): number {
    let idx: number = Math.round(this.fontSizeValue / 25);
    if (idx < 0) {
      idx = 0;
    }
    if (idx > FONT_SIZES.length - 1) {
      idx = FONT_SIZES.length - 1;
    }
    return FONT_SIZES[idx];
  }

  private resText(name: string): string {
    try {
      return getContext(this).resourceManager.getStringByNameSync(name);
    } catch (err) {
      return '';
    }
  }

  private sortedChapters(): NovelChapter[] {
    if (this.novel === null) {
      return [];
    }
    let list: NovelChapter[] = this.novel.chapters.slice();
    list.sort((a: NovelChapter, b: NovelChapter): number => a.sort - b.sort);
    return list;
  }

  private nextChapter(): NovelChapter | null {
    let chapters: NovelChapter[] = this.sortedChapters();
    let idx: number = chapters.findIndex((c: NovelChapter) => c.ncid === this.ncid);
    return idx >= 0 && idx + 1 < chapters.length ? chapters[idx + 1] : null;
  }

  private relatedCover(item: NovelRelatedRef): string {
    let raw: string = item.image ?? '';
    if (raw.length === 0) {
      return '';
    }
    if (/^https?:\/\//i.test(raw)) {
      return raw;
    }
    let host: string = this.api.getImageHost();
    return host.length > 0 ? `${host}${raw.startsWith('/') ? '' : '/'}${raw}` : raw;
  }

  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    let params = ctx.pathInfo.param as NovelReaderParams | null;
    this.nid = params?.nid ?? '';
    this.ncid = params?.ncid ?? '';
    this.title = params?.title ?? '';
    this.filter = params?.filter ?? '';
    this.cache = await CacheManager.getInstance();
    this.likedIds = this.readIdsPref(NOVEL_LIKE_PREF);
    this.markedIds = this.readIdsPref(NOVEL_MARK_PREF);
    this.fontSizeValue = Number(this.cache.getStringPref(NOVEL_FONT_SIZE_PREF, '50')) || 50;
    this.lang = this.cache.getStringPref(NOVEL_LANG_PREF, 'cn');
    this.readNovelReadMap();
    this.saveReadingNcid(this.ncid);
    this.resetCaptcha();
    await this.loadDetail(false);
    await this.loadChapter(false);
    await this.loadComments();
    this.isLoading = false;
  }

  // ─── 章节与互动（官方 36193 / 59297） ───

  private readIdsPref(key: string): Set<string> {
    let raw: string = this.cache?.getStringPref(key, '[]') ?? '[]';
    try {
      let arr = JSON.parse(raw) as string[];
      return new Set<string>(Array.isArray(arr) ? arr : []);
    } catch (err) {
      return new Set<string>();
    }
  }

  private saveIdsPref(key: string, ids: Set<string>): void {
    this.cache?.putStringPref(key, JSON.stringify(Array.from(ids)));
  }

  private readNovelReadMap(): void {
    let raw: string = this.cache?.getStringPref(NOVEL_READ_PREF, '{}') ?? '{}';
    try {
      let parsed = JSON.parse(raw) as Record<string, string[]>;
      this.novelReadMap = parsed !== null && typeof parsed === 'object' ? parsed : {};
    } catch (err) {
      this.novelReadMap = {};
    }
    this.readNcids = new Set<string>(this.novelReadMap[this.nid] ?? []);
  }

  private saveReadingNcid(ncid: string): void {
    if (ncid.length === 0) {
      return;
    }
    let list: string[] = this.novelReadMap[this.nid] ?? [];
    if (list.length > 0 && list[list.length - 1] === ncid) {
      return;
    }
    // 末尾始终是最近阅读章节；重读旧章时移到末尾
    let next: string[] = [];
    for (let item of list) {
      if (item !== ncid) {
        next.push(item);
      }
    }
    next.push(ncid);
    this.novelReadMap[this.nid] = next;
    this.cache?.putStringPref(NOVEL_READ_PREF, JSON.stringify(this.novelReadMap));
    this.readNcids = new Set<string>(next);
  }

  private async loadDetail(refresh: boolean): Promise<void> {
    try {
      let snap = await this.repo.get<NovelDetailSnapshot>(
        DataResource.novelDetail(Number(this.nid) || 0),
        refresh ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
      this.novel = snap !== null ? snap.novel : null;
    } catch (err) {
      ErrorCenter.reportSilent(err, '小说详情加载失败');
    }
  }

  private async loadChapter(refresh: boolean): Promise<void> {
    if (this.ncid.length === 0) {
      return;
    }
    try {
      let snap = await this.repo.get<NovelChapterTextSnapshot>(
        DataResource.novelChapterText(Number(this.nid) || 0, this.ncid, this.lang),
        refresh ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
      this.chapter = snap !== null ? snap.chapter : null;
      this.prepareBody();
    } catch (err) {
      ErrorCenter.reportSilent(err, '小说章节加载失败');
    }
  }

  /** 官方 dangerouslySetInnerHTML 的鸿蒙等价：StyledString.fromHtml 渲染正文 */
  private async prepareBody(): Promise<void> {
    let seq: number = ++this.bodySeq;
    let html: string = this.chapter !== null ? this.chapter.content : '';
    if (html.trim().length === 0) {
      this.styledBody = null;
      if (this.bodyTextMounted) {
        this.bodyController.setStyledString(new StyledString(''));
      }
      return;
    }
    try {
      let styled: StyledString = await StyledString.fromHtml(html);
      if (seq !== this.bodySeq) {
        return;
      }
      this.styledBody = styled;
      if (this.bodyTextMounted) {
        this.bodyController.setStyledString(styled);
      }
    } catch (err) {
      if (seq !== this.bodySeq) {
        return;
      }
      this.styledBody = null;
      console.warn(`[NovelReaderPage] StyledString.fromHtml failed: ${JSON.stringify(err)}`);
    }
  }

  private async loadComments(): Promise<void> {
    if (this.nid.length === 0) {
      return;
    }
    try {
      let snap = await this.repo.get<CommentPageSnapshot>(
        DataResource.novelComments(this.nid, 1), DataPolicy.RefreshBlocking);
      if (snap !== null) {
        this.comments = snap.comments;
        this.commentTotal = snap.total;
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '小说评论加载失败');
    }
  }

  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      return;
    }
    this.isPulling = true;
    this.isRefreshing = true;
    await this.loadDetail(true);
    await this.loadChapter(true);
    await this.loadComments();
    this.isPulling = false;
    this.isRefreshing = false;
  }

  private openNextChapter(): void {
    let next: NovelChapter | null = this.nextChapter();
    if (next === null) {
      ErrorCenter.toast(this.resText('novel_is_last_chapter'));
      return;
    }
    if (next.needBuyNc && !next.isBuyOk) {
      this.buyChapterNcid = next.ncid;
      this.buyDialogController = new CustomDialogController({
        builder: NovelBuyDialog({
          onConfirm: (): void => {
            this.onBuyConfirm();
          }
        }),
        autoCancel: true,
        alignment: DialogAlignment.Center,
        customStyle: false
      });
      this.buyDialogController.open();
      return;
    }
    this.saveReadingNcid(next.ncid);
    this.ncid = next.ncid;
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.loadChapter(false);
  }

  private async onBuyConfirm(): Promise<void> {
    let ncid: string = this.buyChapterNcid;
    this.buyChapterNcid = '';
    if (ncid.length === 0 || !this.loggedIn) {
      if (!this.loggedIn) {
        navPush('LoginPage');
      }
      return;
    }
    try {
      let resp = await this.api.novelCoinBuy({ 'id': ncid });
      let data = resp.data as Object as NovelActionData;
      let status: string = data?.status ?? '';
      let msg: string = data?.msg ?? '';
      if (status.length > 0 && msg.length > 0) {
        ErrorCenter.toast(msg);
      }
      if (status === 'ok') {
        await this.loadDetail(true);
        this.openNextChapter();
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '购买章节失败');
    }
  }

  private async onLike(): Promise<void> {
    if (this.likedIds.has(this.nid)) {
      ErrorCenter.toast(this.resText('snack_already_rated'));
      return;
    }
    let next: Set<string> = new Set<string>(this.likedIds);
    next.add(this.nid);
    this.likedIds = next;
    this.saveIdsPref(NOVEL_LIKE_PREF, next);
    try {
      let resp = await this.api.novelAddLike({ 'id': this.nid });
      let data = resp.data as Object as NovelActionData;
      let msg: string = data?.msg ?? resp.message ?? '';
      if (msg.length > 0) {
        ErrorCenter.toast(msg);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '评价失败');
    }
  }

  private async onMark(): Promise<void> {
    if (!this.loggedIn) {
      ErrorCenter.toast(this.resText('login_please_login'));
      navPush('LoginPage');
      return;
    }
    let next: Set<string> = new Set<string>(this.markedIds);
    if (next.has(this.nid)) {
      next.delete(this.nid);
    } else {
      next.add(this.nid);
    }
    this.markedIds = next;
    this.saveIdsPref(NOVEL_MARK_PREF, next);
    let folderTask: Promise<void> = this.loadNovelFolders();
    try {
      let resp = await this.api.novelAddFavorites({ 'nid': this.nid });
      await folderTask;
      let data = resp.data as Object as NovelActionData;
      if (data?.status === 'ok') {
        let type: string = data.type ?? '';
        if (type === 'remove') {
          this.pendingMarkAid = '';
        } else {
          this.pendingMarkAid = this.nid;
          this.openFolderDialog();
        }
      }
      let msg: string = data?.msg ?? resp.message ?? '';
      if (msg.length > 0) {
        ErrorCenter.toast(msg);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '收藏失败');
    }
  }

  private async loadNovelFolders(): Promise<void> {
    try {
      let resp = await this.api.novelFavoritesList({ 'page': '1', 'folder_id': '', 'o': '' });
      if (resp.code === 200) {
        let data = resp.data as Object as NovelFavoritesData;
        this.folderList = data?.folder_list ?? [];
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '收藏夹加载失败');
    }
  }

  // ─── 构建 ───

  private openFolderDialog(): void {
    this.folderDialogController = new CustomDialogController({
      builder: FolderSelectDialog({
        folders: this.folderList,
        onConfirm: (folderId: string, folderName: string): void => {
          this.handleFolderConfirm(folderId, folderName);
        }
      }),
      autoCancel: false,
      alignment: DialogAlignment.Center,
      customStyle: false
    });
    this.folderDialogController.open();
  }

  private async handleFolderConfirm(folderId: string, folderName: string): Promise<void> {
    let aid: string = this.pendingMarkAid;
    this.pendingMarkAid = '';
    if (folderName.length === 0) {
      ErrorCenter.toast(this.resText('comic_added_to_favorites_success'));
      return;
    }
    try {
      let resp = await this.api.editNovelFavoritesList({
        'type': 'move',
        'folder_id': folderId,
        'folder_name': folderName,
        'nid': aid
      });
      let data = resp.data as Object as NovelActionData;
      let status: string = data?.status ?? '';
      let msg: string = data?.msg ?? '';
      if (status.length > 0 && msg.length > 0) {
        ErrorCenter.toast(msg);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '移动收藏夹失败');
    }
  }

  private openFontDialog(): void {
    this.fontDialogController = new CustomDialogController({
      builder: NovelFontDialog({
        wordValue: this.fontSizeValue,
        lang: this.lang,
        onConfirm: (value: number, lang: string): void => {
          this.onFontConfirm(value, lang);
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: false
    });
    this.fontDialogController.open();
  }

  private onFontConfirm(value: number, lang: string): void {
    let langChanged: boolean = lang !== this.lang;
    this.fontSizeValue = value;
    this.lang = lang;
    this.cache?.putStringPref(NOVEL_FONT_SIZE_PREF, `${value}`);
    this.cache?.putStringPref(NOVEL_LANG_PREF, lang);
    if (langChanged) {
      this.loadChapter(true);
    }
  }

  private jumpToComments(): void {
    // 对齐官方 commentRef.scrollIntoView({ behavior: 'smooth', block: 'start' }) + setTab(2)
    let targetY: number = this.tabRowGlobalY - this.scrollViewportY
      + this.scroller.currentOffset().yOffset;
    this.tab = 2;
    if (targetY > 0) {
      this.scroller.scrollTo({
        xOffset: 0,
        yOffset: targetY,
        animation: { duration: 300, curve: Curve.EaseInOut }
      });
    }
  }

  private resetCaptcha(): void {
    let a: number = Math.floor(100 * Math.random()) + 1;
    let b: number = Math.floor(10 * Math.random()) + 1;
    this.captchaProblem = `${a} + ${b}`;
    this.captchaAnswer = `${a + b}`;
    this.captchaInput = '';
    this.captchaError = false;
  }

  private async sendComment(): Promise<void> {
    let text: string = this.commentText.trim();
    if (text.length === 0) {
      return;
    }
    if (this.captchaInput.trim() !== this.captchaAnswer) {
      this.captchaError = true;
      this.resetCaptcha();
      return;
    }
    try {
      let resp = await this.api.novelAddComment({
        'nid': this.nid,
        'ncid': this.ncid,
        'comment_id': '',
        'comment': text,
      });
      let data = resp.data as Object as NovelActionData;
      let status: string = data?.status ?? '';
      let msg: string = data?.msg ?? '';
      if (msg.length > 0) {
        ErrorCenter.toast(msg);
      }
      if (status === 'ok' || resp.code === 200) {
        this.commentText = '';
        this.resetCaptcha();
        await this.loadComments();
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '评论发送失败');
    }
  }

  private async sendNovelReply(commentId: string, text: string): Promise<void> {
    try {
      let resp = await this.api.novelAddComment({
        'nid': this.nid,
        'ncid': this.ncid,
        'comment_id': commentId,
        'comment': text,
      });
      let data = resp.data as Object as NovelActionData;
      let msg: string = data?.msg ?? '';
      if (msg.length > 0) {
        ErrorCenter.toast(msg);
      }
      await this.loadComments();
    } catch (err) {
      ErrorCenter.reportSilent(err, '回复评论失败');
    }
  }
}

/** 官方 59297 字号语系弹窗：5 档字号 + 繁简单选 */
@CustomDialog
export struct NovelFontDialog {
  controller?: CustomDialogController;
  @State wordValue: number = 50;
  @State lang: string = 'cn';
  onConfirm: (value: number, lang: string) => void = () => {
  };

  build() {
    Column() {
      Text($r('app.string.setting_font_language'))
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.gy'))
        .width('100%')

      Column() {
        Text($r('app.string.setting_font_size'))
          .fontSize(20)
          .fontColor($r('app.color.fg'))

        Text(this.fontLabel())
          .fontSize(16)
          .fontColor($r('app.color.gy'))
          .margin({ top: 8 })

        Slider({
          value: this.wordValue,
          min: 0,
          max: 100,
          step: 25
        })
          .width('90%')
          .margin({ top: 8 })
          .onChange((value: number) => {
            this.wordValue = value;
          })
      }
      .width('100%')
      .margin({ top: 16 })

      Column({ space: 12 }) {
        Text($r('app.string.library_language'))
          .fontSize(20)
          .fontColor($r('app.color.fg'))

        Row({ space: 24 }) {
          Row({ space: 8 }) {
            Radio({ value: 'cn', group: 'novelLang' })
              .checked(this.lang === 'cn')
              .onChange((checked: boolean) => {
                if (checked) {
                  this.lang = 'cn';
                }
              })
            Text($r('app.string.setting_simplified_chinese'))
              .fontSize(16)
              .fontColor($r('app.color.fg'))
          }

          Row({ space: 8 }) {
            Radio({ value: 'tw', group: 'novelLang' })
              .checked(this.lang === 'tw')
              .onChange((checked: boolean) => {
                if (checked) {
                  this.lang = 'tw';
                }
              })
            Text($r('app.string.setting_traditional_chinese'))
              .fontSize(16)
              .fontColor($r('app.color.fg'))
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 16 })

      Row({ space: 12 }) {
        Button($r('app.string.member_cancel'))
          .layoutWeight(1)
          .height(40)
          .fontSize(16)
          .fontColor($r('app.color.fg'))
          .backgroundColor($r('app.color.page_alt'))
          .borderRadius(6)
          .onClick(() => this.controller?.close())

        Button($r('app.string.member_confirm'))
          .layoutWeight(1)
          .height(40)
          .fontSize(16)
          .fontColor($r('app.color.on_og'))
          .backgroundColor($r('app.color.og'))
          .borderRadius(6)
          .onClick(() => {
            let value: number = this.wordValue;
            let lang: string = this.lang;
            this.controller?.close();
            this.onConfirm(value, lang);
          })
      }
      .width('100%')
      .margin({ top: 20 })
    }
    .width('90%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .alignItems(HorizontalAlign.Center)
  }

  private fontLabel(): string {
    let idx: number = Math.round(this.wordValue / 25);
    if (idx < 0) {
      idx = 0;
    }
    if (idx > FONT_LABELS.length - 1) {
      idx = FONT_LABELS.length - 1;
    }
    return FONT_LABELS[idx];
  }
}

/** 官方 59297 moreElse 底部弹层：社群 / 喜欢 */
@CustomDialog
struct NovelMoreDialog {
  controller?: CustomDialogController;
  liked: boolean = false;
  onLike: () => void = () => {
  };
  onCommunity: () => void = () => {
  };

  build() {
    Row() {
      Column({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.ellipsis_message'))
          .fontSize(22)
          .fontColor([$r('app.color.gy')])
        Text($r('app.string.novel_community'))
          .fontSize(12)
          .fontColor($r('app.color.gy'))
      }
      .layoutWeight(1)
      .onClick(() => {
        this.controller?.close();
        this.onCommunity();
      })

      Column({ space: 4 }) {
        SymbolGlyph(this.liked ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'))
          .fontSize(22)
          .fontColor([this.liked ? $r('app.color.red_600') : $r('app.color.og')])
        Text($r('app.string.detail_like'))
          .fontSize(12)
          .fontColor($r('app.color.gy'))
      }
      .layoutWeight(1)
      .onClick(() => {
        this.controller?.close();
        this.onLike();
      })
    }
    // 背景与圆角由系统 CustomDialog 容器统一提供，内容层不再叠加底色
    .width('100%')
    .padding({ top: 16, bottom: 16 })
  }
}

@Builder
export function NovelReaderPageBuilder() {
  NovelReaderPage();
}
