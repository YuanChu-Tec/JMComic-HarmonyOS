import { ApiService } from '../network/ApiService';
import { CacheManager } from '../services/CacheManager';
import { ErrorCenter } from '../common/ErrorCenter';
import { navPop, navPush } from '../common/NavHelper';
import { NovelDetailParams, NovelReaderParams } from '../common/RouteParams';
import {
  FavoriteFolderItem, NovelActionData, NovelFavoritesData,
} from '../models/dto/ApiDto';
import { CommentInfo } from '../models/ComicAlbum';
import { CommentItemComponent } from '../components/CommentItem';
import { Novel, NovelChapter, NovelRelatedRef } from '../models/Novel';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { DataResource } from '../repository/Resource';
import { CommentPageSnapshot, NovelDetailSnapshot } from '../repository/ResourceProvider';
import { CoverImageView } from '../components/CoverImageView';
import { FolderSelectDialog } from '../components/FolderSelectDialog';
import { LoadingDialog } from '../components/LoadingDialog';
import { BackTopButton } from '../components/BackTopButton';

const NOVEL_LIKE_PREF: string = 'pref_novel_like_items';
const NOVEL_MARK_PREF: string = 'pref_novel_mark_items';
const NOVEL_READ_PREF: string = 'pref_novel_read';

/** 官方 /novels/detail（模块 85988）：小说详情页 */
@Component
struct NovelDetailPage {
  @State novel: Novel | null = null;
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State descExpanded: boolean = false;
  @State sortAsc: boolean = true;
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
  private cache: CacheManager | null = null;
  private nid: string = '';
  private filter: string = '';
  @State novelReadMap: Record<string, string[]> = {};
  private pendingMarkAid: string = '';
  private buyChapterNcid: string = '';
  private folderDialogController: CustomDialogController | null = null;
  private buyDialogController: CustomDialogController | null = null;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 官方评论按钮 scrollIntoView 锚点：排序切换行 */
  private scroller: Scroller = new Scroller();
  private scrollViewportY: number = 0;
  private sortRowGlobalY: number = 0;

  // ─── 纯展示辅助 ───

  @Builder
  InfoRow(label: string, value: string, orange: boolean) {
    Text(`${label}：${value}`)
      .fontSize(13)
      .fontColor(orange ? $r('app.color.og') : $r('app.color.gy'))
      .width('100%')
      .margin({ top: 2 })
  }

  @Builder
  ChapterItem(chapter: NovelChapter, index: number, total: number) {
    Column() {
      Row() {
        Text(`${this.sortAsc ? index + 1 : total - index}. ${chapter.title}`)
          .fontSize(14)
          .fontColor(this.currentChapterNcid() === chapter.ncid
            ? $r('app.color.on_og')
            : (this.readNcids.has(chapter.ncid)
              ? $r('app.color.og') : $r('app.color.fg')))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (chapter.isNew) {
          Text($r('app.string.cat_sort_latest'))
            .fontSize(12)
            .fontColor(this.currentChapterNcid() === chapter.ncid
              ? $r('app.color.on_og') : $r('app.color.orange_500'))
            .margin({ left: 8 })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding({
      left: 10,
      right: 10,
      top: 8,
      bottom: 8
    })
    .border({ width: 1, color: $r('app.color.gray_400') })
    .borderRadius(6)
    .margin({ top: 6 })
    .backgroundColor(this.currentChapterNcid() === chapter.ncid
      ? $r('app.color.og')
      : (this.readNcids.has(chapter.ncid)
        ? $r('app.color.white_bbk') : Color.Transparent))
    .onClick(() => this.openChapter(chapter.ncid))
  }

  @Builder
  RelatedCard(item: NovelRelatedRef) {
    Column() {
      CoverImageView({
        src: this.relatedCover(item),
        imageAlt: `${item.id}`,
        viewWidth: 130,
        viewHeight: 180,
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
        .width(130)
        .margin({ top: 4 })
        .onClick(() => navPush('NovelDetailPage',
          { nid: `${item.id}`, filter: this.filter } as NovelDetailParams))

      Text(item.author)
        .fontSize(12)
        .fontColor($r('app.color.og'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(130)
        .onClick(() => this.jumpToNovelsFilter(item.author))
    }
    .width(130)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  NovelHeaderAction(_comment: CommentInfo) {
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
  NovelFooter(_comment: CommentInfo) {
    Row() {
      Blank()
      Text(`NVL${this.nid}`)
        .fontSize(12)
        .fontColor($r('app.color.gy'))
    }
    .width('100%')
    .margin({ top: 6 })
  }

  @Builder
  NovelContent(comment: CommentInfo, fontSize: number, fontColor: Resource,
    lineHeight: number, marginTop: number) {
    Text(comment.content)
      .fontSize(fontSize)
      .fontColor(fontColor)
      .lineHeight(lineHeight)
      .width('100%')
      .margin({ top: marginTop })
  }

  // ─── 加载 ───

  @Builder
  EmptyReplyExtra() {
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          // 顶栏（官方 h-14 bg-bbk text-white）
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

            Text(this.novel?.name ?? '')
              .fontSize(18)
              .fontColor($r('app.color.og'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .margin({ left: 8 })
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
                if (this.novel !== null) {
                  // ── 详情主卡 ──
                  Column() {
                    Text(this.novel.name)
                      .fontSize(20)
                      .fontColor($r('app.color.fg'))
                      .width('100%')
                      .margin({ bottom: 12 })

                    Flex({ wrap: FlexWrap.Wrap }) {
                      ForEach(this.novel.tags, (tag: string) => {
                        Text(tag)
                          .fontSize(12)
                          .fontColor($r('app.color.gy'))
                          .border({ width: 1, color: $r('app.color.gy') })
                          .borderRadius(6)
                          .padding({
                            left: 6,
                            right: 6,
                            top: 2,
                            bottom: 2
                          })
                          .margin({ right: 6, bottom: 6 })
                          .onClick(() => this.jumpToNovelsFilter(tag))
                      }, (tag: string) => `novel_tag_${tag}`)
                    }
                    .width('100%')

                    Row({ space: 12 }) {
                      Column() {
                        CoverImageView({
                          src: this.coverUrl(),
                          imageAlt: `${this.novel.id}`,
                          viewWidth: '100%',
                          viewHeight: 230
                        })
                          .borderRadius(6)
                          .clip(true)
                      }
                      .layoutWeight(1)

                      Column() {
                        this.InfoRow(this.resText('detail_forbidden_comics'), `NVL${this.novel.id}`, false)
                        this.InfoRow(this.resText('detail_author'), this.novel.author, true)
                        this.InfoRow(this.resText('novel_serialization_status'),
                          this.novel.serialStatus === 'Ongoing'
                            ? this.resText('novel_ongoing') : '完结', false)
                        this.InfoRow(this.resText('novel_chapter_count'),
                          `${this.novel.chapters.length}`, false)
                        this.InfoRow('上架日期', this.formatDate(this.novel.addTime), false)
                        this.InfoRow('更新日期',
                          this.formatDate(this.novel.updateTime || this.novel.addTime), false)
                        Row({ space: 12 }) {
                          Text(`浏览 ${this.novel.totalViews}`)
                            .fontSize(12)
                            .fontColor($r('app.color.gy'))
                          Text(`喜欢 ${this.novel.likes}`)
                            .fontSize(12)
                            .fontColor($r('app.color.gy'))
                        }
                        .margin({ top: 6 })
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)
                    }
                    .width('100%')
                    .margin({ top: 14 })

                    Button(this.readNcids.size > 0
                      ? $r('app.string.detail_continue_reading')
                      : $r('app.string.detail_start_reading'))
                      .width('100%')
                      .height(40)
                      .fontSize(15)
                      .fontColor($r('app.color.on_og'))
                      .backgroundColor($r('app.color.og'))
                      .borderRadius(4)
                      .margin({ top: 14 })
                      .onClick(() => this.openChapter(this.currentChapterNcid()))

                    Row() {
                      Column() {
                        SymbolGlyph(this.markedIds.has(this.nid)
                          ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'))
                          .fontSize(20)
                          .fontColor([$r('app.color.og')])
                        Text('收藏').fontSize(12).fontColor($r('app.color.og'))
                      }
                      .layoutWeight(1)
                      .onClick(() => {
                        this.onMark();
                      })

                      Column() {
                        SymbolGlyph(this.likedIds.has(this.nid)
                          ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'))
                          .fontSize(20)
                          .fontColor([this.likedIds.has(this.nid)
                            ? $r('app.color.red_600') : $r('app.color.og')])
                        Text($r('app.string.detail_like')).fontSize(12).fontColor($r('app.color.og'))
                      }
                      .layoutWeight(1)
                      .onClick(() => {
                        this.onLike();
                      })

                      Column() {
                        SymbolGlyph($r('sys.symbol.ellipsis_message'))
                          .fontSize(20)
                          .fontColor([$r('app.color.og')])
                        Text($r('app.string.detail_comments'))
                          .fontSize(12)
                          .fontColor($r('app.color.og'))
                      }
                      .layoutWeight(1)
                      .onClick(() => {
                        this.jumpToComments();
                      })
                    }
                    .width('100%')
                    .margin({ top: 12 })

                    // 简介（官方可展开/收起）
                    Text(this.novel.description)
                      .fontSize(14)
                      .fontColor($r('app.color.fg'))
                      .width('100%')
                      .maxLines(this.descExpanded ? 1000 : 4)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 12 })
                    // 官方 flex justify-end：显示全部/显示较少按钮右对齐
                    Row() {
                      Blank()
                      Button(this.descExpanded
                        ? $r('app.string.detail_show_less') : $r('app.string.detail_show_all'))
                        .fontSize(12)
                        .fontColor($r('app.color.on_og'))
                        .backgroundColor($r('app.color.gy'))
                        .borderRadius(4)
                        .height(28)
                        .padding({ left: 8, right: 8 })
                        .onClick(() => {
                          this.descExpanded = !this.descExpanded;
                        })
                    }
                    .width('100%')
                    .margin({ top: 4 })

                    // 章节排序切换 + 目录
                    Row() {
                      Text($r('app.string.novel_sort_switch'))
                        .fontSize(14)
                        .fontColor($r('app.color.og'))
                      SymbolGlyph(this.sortAsc
                        ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                        .fontSize(16)
                        .fontColor([$r('app.color.og')])
                    }
                    .margin({ top: 12 })
                    .onClick(() => {
                      this.sortAsc = !this.sortAsc;
                    })
                    .onAreaChange((_oldArea: Area, newArea: Area) => {
                      this.sortRowGlobalY = Number(newArea.globalPosition.y);
                    })

                    Scroll() {
                      Column() {
                        ForEach(this.sortedChapters(), (chapter: NovelChapter, index: number) => {
                          this.ChapterItem(chapter, index, this.sortedChapters().length)
                        }, (chapter: NovelChapter) => `novel_chapter_${chapter.ncid}`)
                      }
                      .width('100%')
                    }
                    .height(190)
                    .width('100%')
                    .scrollBar(BarState.Off)
                  }
                  .width('100%')
                  .padding(16)
                  .backgroundColor($r('app.color.white_bbk'))
                  .borderRadius(6)
                  .margin({ left: 12, right: 12, top: 12 })

                  // ── 相关小说 / 评论 Tab ──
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
                          .fontColor(this.tab === 2 ? $r('app.color.og') : $r('app.color.on_og'))
                          .backgroundColor(this.tab === 2 ? $r('app.color.on_og') : $r('app.color.og'))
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

                  if (this.tab === 1) {
                    Column() {
                      Scroll() {
                        Row({ space: 10 }) {
                          ForEach(this.novel.related, (item: NovelRelatedRef) => {
                            this.RelatedCard(item)
                          }, (item: NovelRelatedRef) => `novel_related_${item.id}`)
                        }
                      }
                      .scrollable(ScrollDirection.Horizontal)
                      .scrollBar(BarState.Off)
                      .width('100%')

                      Row({ space: 12 }) {
                        Button($r('app.string.novel_random_browse'))
                          .layoutWeight(1)
                          .height(36)
                          .fontSize(13)
                          .fontColor($r('app.color.og'))
                          .backgroundColor(Color.Transparent)
                          .border({ width: 1, color: $r('app.color.og') })
                          .borderRadius(6)
                          .onClick(() => {
                            if (this.novel !== null && this.novel.related.length > 0) {
                              let idx: number = Math.floor(Math.random() * this.novel.related.length);
                              let item: NovelRelatedRef = this.novel.related[idx];
                              navPush('NovelDetailPage',
                                { nid: `${item.id}`, filter: this.filter } as NovelDetailParams);
                            }
                          })

                        Button($r('app.string.novel_view_more'))
                          .layoutWeight(1)
                          .height(36)
                          .fontSize(13)
                          .fontColor($r('app.color.on_og'))
                          .backgroundColor($r('app.color.og'))
                          .borderRadius(6)
                          .onClick(() => {
                            AppStorage.setOrCreate('tabJumpTo', 2);
                            navPop();
                          })
                      }
                      .width('100%')
                      .margin({ top: 12 })
                    }
                    .width('100%')
                    .padding({ left: 12, right: 12 })
                  } else {
                    Column() {
                      ForEach(this.comments, (item: CommentInfo) => {
                        CommentItemComponent({
                          comment: item,
                          headerActionBuilder: (c: CommentInfo): void => {
                            this.NovelHeaderAction(c);
                          },
                          footerBuilder: (c: CommentInfo): void => {
                            this.NovelFooter(c);
                          },
                          contentBuilder: (c: CommentInfo, fontSize: number, fontColor: Resource,
                            lineHeight: number, marginTop: number): void => {
                            this.NovelContent(c, fontSize, fontColor, lineHeight, marginTop);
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
                      }, (item: CommentInfo) => `novel_comment_${item.id}`)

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
              }
              .width('100%')
              .padding({ bottom: this.bottomSafeHeight + 40 })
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
    .onShown(() => {
      // 从阅读页返回时重读阅读记录，高亮与「继续阅读」跟随上次阅读章节
      this.readNovelReadMap();
    })
  }

  private coverUrl(): string {
    if (this.novel === null) {
      return '';
    }
    let raw: string = this.novel.image ?? '';
    if (raw.length === 0) {
      return '';
    }
    if (/^https?:\/\//i.test(raw)) {
      return raw;
    }
    let host: string = this.api.getImageHost();
    return host.length > 0 ? `${host}${raw.startsWith('/') ? '' : '/'}${raw}` : raw;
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

  private formatDate(raw: string): string {
    let ts: number = Number(raw) || 0;
    if (ts <= 0) {
      return '';
    }
    try {
      return new Date(ts * 1000).toISOString().slice(0, 10);
    } catch (err) {
      return '';
    }
  }

  private sortedChapters(): NovelChapter[] {
    if (this.novel === null) {
      return [];
    }
    let list: NovelChapter[] = this.novel.chapters.slice();
    list.sort((a: NovelChapter, b: NovelChapter): number =>
    this.sortAsc ? a.sort - b.sort : b.sort - a.sort);
    return list;
  }

  /** 官方初始章节：最近读过的 NCID，否则第一章 */
  private currentChapterNcid(): string {
    let chapters: NovelChapter[] = this.sortedChapters();
    if (chapters.length === 0) {
      return '';
    }
    let readList: string[] = this.novelReadMap[this.nid] ?? [];
    if (readList.length > 0) {
      let last: string = readList[readList.length - 1];
      if (chapters.some((c: NovelChapter) => c.ncid === last)) {
        return last;
      }
    }
    return this.sortAsc ? chapters[0].ncid : chapters[chapters.length - 1].ncid;
  }

  private resText(name: string): string {
    try {
      return getContext(this).resourceManager.getStringByNameSync(name);
    } catch (err) {
      return '';
    }
  }

  // ─── 交互 ───

  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    let params = ctx.pathInfo.param as NovelDetailParams | null;
    this.nid = params?.nid ?? '';
    this.filter = params?.filter ?? '';
    this.cache = await CacheManager.getInstance();
    this.likedIds = this.readIdsPref(NOVEL_LIKE_PREF);
    this.markedIds = this.readIdsPref(NOVEL_MARK_PREF);
    this.readNovelReadMap();
    this.resetCaptcha();
    await this.loadDetail();
    await this.loadComments();
  }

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
    let updated: Record<string, string[]> = {};
    for (let key of Object.keys(this.novelReadMap)) {
      updated[key] = this.novelReadMap[key];
    }
    updated[this.nid] = next;
    this.novelReadMap = updated;
    this.cache?.putStringPref(NOVEL_READ_PREF, JSON.stringify(updated));
    this.readNcids = new Set<string>(next);
  }

  private async loadDetail(showLoading: boolean = true): Promise<void> {
    if (showLoading) {
      this.isLoading = true;
    }
    try {
      let snap = await DataRepository.getInstance().get<NovelDetailSnapshot>(
        DataResource.novelDetail(Number(this.nid) || 0), DataPolicy.RefreshBlocking);
      this.novel = snap !== null ? snap.novel : null;
    } catch (err) {
      ErrorCenter.reportSilent(err, '小说详情加载失败');
    } finally {
      this.isLoading = false;
      this.isRefreshing = false;
    }
  }

  /** 下拉刷新：保留当前内容重拉详情与评论，不叠全屏加载层 */
  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      return;
    }
    this.isPulling = true;
    this.isRefreshing = true;
    await this.loadDetail(false);
    await this.loadComments();
    this.isPulling = false;
  }

  private async loadComments(): Promise<void> {
    if (this.nid.length === 0) {
      return;
    }
    try {
      let snap = await DataRepository.getInstance().get<CommentPageSnapshot>(
        DataResource.novelComments(this.nid, 1), DataPolicy.RefreshBlocking);
      if (snap !== null) {
        this.comments = snap.comments;
        this.commentTotal = snap.total;
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '小说评论加载失败');
    }
  }

  /** 官方 Ae()：付费校验 → 记已读 → 跳 /novels/detail/read */
  private openChapter(ncid: string): void {
    if (this.novel === null || ncid.length === 0) {
      return;
    }
    let chapter: NovelChapter | undefined = this.novel.chapters.find(
      (c: NovelChapter) => c.ncid === ncid);
    if (chapter !== undefined && chapter.needBuyNc && !chapter.isBuyOk) {
      this.buyChapterNcid = ncid;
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
    this.saveReadingNcid(ncid);
    navPush('NovelReaderPage', {
      nid: this.nid,
      ncid: ncid,
      title: this.novel.name,
      filter: this.filter
    } as NovelReaderParams);
  }

  /** 官方购买弹窗确认：POST /coin_buy_nc，成功后重新拉详情 */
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
        await this.loadDetail();
        this.openChapter(ncid);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '购买章节失败');
    }
  }

  // ─── 构建 ───

  /** 官方 we('like', nid) */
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

  /** 官方 we('mark', nid) */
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

  /** 官方 5988 评论按钮：scrollIntoView(排序切换行) + setTab(2) */
  private jumpToComments(): void {
    let targetY: number = this.sortRowGlobalY - this.scrollViewportY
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

  /** 标签 / 作者点击：回到小说 Tab 并搜索该关键字 */
  private jumpToNovelsFilter(keyword: string): void {
    AppStorage.setOrCreate('novelsTabFilter', keyword);
    AppStorage.setOrCreate('novelsTabFilterTick',
      (AppStorage.get<number>('novelsTabFilterTick') ?? 0) + 1);
    AppStorage.setOrCreate('tabJumpTo', 2);
    navPop();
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
        'ncid': this.currentChapterNcid(),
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

  /** 官方 20720 的回复：POST /comment，带 nid/ncid/comment_id */
  private async sendNovelReply(commentId: string, text: string): Promise<void> {
    try {
      let resp = await this.api.novelAddComment({
        'nid': this.nid,
        'ncid': this.currentChapterNcid(),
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

/** 官方购买确认弹窗（59297 的 buyNovel 分支） */
@CustomDialog
export struct NovelBuyDialog {
  controller?: CustomDialogController;
  onConfirm: () => void = () => {
  };

  build() {
    Column({ space: 10 }) {
      Row({ space: 2 }) {
        Text('JCoin')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.og'))
        Text($r('app.string.detail_exchange'))
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.og'))
      }
      .justifyContent(FlexAlign.Center)
      .width('100%')

      Text('100 JCoin')
        .fontSize(15)
        .fontColor($r('app.color.fg'))
        .width('100%')
        .textAlign(TextAlign.Center)
      Text($r('app.string.novel_preview_latest_chapter'))
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.fg'))
        .width('100%')
        .textAlign(TextAlign.Center)
      Text($r('app.string.novel_auto_unlock_info'))
        .fontSize(12)
        .fontColor($r('app.color.gy'))
        .width('100%')
        .textAlign(TextAlign.Center)

      Row({ space: 10 }) {
        Button($r('app.string.member_cancel'))
          .layoutWeight(1)
          .height(38)
          .fontSize(14)
          .fontColor($r('app.color.gy'))
          .backgroundColor($r('app.color.page_alt'))
          .borderRadius(6)
          .onClick(() => this.controller?.close())

        Button($r('app.string.member_confirm'))
          .layoutWeight(1)
          .height(38)
          .fontSize(14)
          .fontColor($r('app.color.on_og'))
          .backgroundColor($r('app.color.og'))
          .borderRadius(6)
          .onClick(() => {
            this.controller?.close();
            this.onConfirm();
          })
      }
      .width('100%')
      .margin({ top: 8 })
    }
    .width('90%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .alignItems(HorizontalAlign.Center)
  }
}

@Builder
export function NovelDetailPageBuilder() {
  NovelDetailPage();
}
