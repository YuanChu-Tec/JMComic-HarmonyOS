import { ApiService } from '../network/ApiService';
import { CommentInfo } from '../models/ComicAlbum';
import { CommentBadge } from '../models/dto/ApiDto';
import { ErrorCenter } from '../common/ErrorCenter';
import { navPush, setRelatedQuery } from '../common/NavHelper';
import { AlbumDetailParams } from '../common/RouteParams';

interface RecommendSegment {
  text: string;
  bookId: string;
}

/** 官方 Se()：把 "[ 我推荐这本书 <书号> ]" 拆成可点击链接，其余按原文显示 */
function parseRecommendSegments(content: string): RecommendSegment[] {
  let segments: RecommendSegment[] = [];
  let pattern = /\[ (?:我推薦這本書|我推荐这本书) (\S+) \]/g;
  let lastIndex = 0;
  let match = pattern.exec(content);
  while (match !== null) {
    if (match.index > lastIndex) {
      segments.push({ text: content.slice(lastIndex, match.index), bookId: '' });
    }
    segments.push({ text: match[0], bookId: match[1].replace(/^JM/i, '') });
    lastIndex = match.index + match[0].length;
    match = pattern.exec(content);
  }
  if (lastIndex < content.length) {
    segments.push({ text: content.slice(lastIndex), bookId: '' });
  }
  return segments;
}

/** 官方回复表单 onChange：保留合法 "[ 我推荐这本书 <书号> ]"，清掉残缺推荐标记 */
function sanitizeRecommendText(value: string, label: string): string {
  let pattern = new RegExp(`(\\[ ${label} \\S+ \\])|(?:\\[\\s*)?${label}[^\\n]*`, 'g');
  let result = '';
  let lastIndex = 0;
  let match = pattern.exec(value);
  while (match !== null) {
    result += value.slice(lastIndex, match.index);
    result += match[1] ?? '';
    lastIndex = match.index + match[0].length;
    match = pattern.exec(value);
  }
  return result + value.slice(lastIndex);
}

/** 从回复正文提取已插入的书号，用于最多 3 本校验 */
function extractRecommendBns(value: string, label: string): string[] {
  let pattern = new RegExp(`\\[ ${label} (\\S+) \\]`, 'g');
  let ids: string[] = [];
  let match = pattern.exec(value);
  while (match !== null) {
    ids.push(match[1]);
    match = pattern.exec(value);
  }
  return ids;
}

/** 仅按原文 \n 拆行（Span 内 \n 不换行），行内仍保持标记与普通文本的内联流式排版 */
function splitContentByLines(content: string): RecommendSegment[][] {
  if (content.length === 0) {
    return [];
  }
  let lines: RecommendSegment[][] = [[]];
  for (let seg of parseRecommendSegments(content)) {
    let parts = seg.text.split('\n');
    for (let i = 0; i < parts.length; i++) {
      if (i > 0) {
        lines.push([]);
      }
      let piece = parts[i];
      if (piece.length > 0) {
        lines[lines.length - 1].push({
          text: piece,
          bookId: i === parts.length - 1 ? seg.bookId : ''
        });
      }
    }
  }
  let result = lines.map((line: RecommendSegment[]): RecommendSegment[] =>
  line.length > 0 ? line : [{ text: '\u00a0', bookId: '' }]);
  console.info(`[CommentItem] len=${content.length} hasLF=${content.includes('\n')} hasLiteralLN=${content.includes(
    '\\n')} hasCR=${content.includes('\r')} lines=${result.length} preview=${JSON.stringify(content.slice(0, 80))}`);
  return result;
}

@Component
export struct CommentItemComponent {
  comment: CommentInfo = {
    id: '', uid: '', name: '', level: '', title: '', date: '', content: '',
    headUrl: '', like: 0, linkBookId: '', linkBookName: '', subComments: [],
  };
  index: number = 0;
  linkClickable: boolean = true; // 默认页脚关联漫画是否可点击
  @Prop currentAlbumId: number = 0;

  onDeleteComment: (commentId: string, aid: string) => void = () => {
  };
  @State replyText: string = '';
  @State isExpanded: boolean = false;
  @State replyArea: boolean = false;
  @State bookInput: string = '';
  @State recommendBns: string[] = [];
  @State bookError: string = '';
  @State pressedControl: string = '';
  /** 回复表单展开时是否用 currentAlbumId 预填荐书号（漫画形态默认开启） */
  prefillBookId: boolean = true;
  /** 差异插槽：右上角动作 / 右下角信息 / 正文渲染 / 回复表单附加区 */
  @BuilderParam headerActionBuilder: (comment: CommentInfo) => void = this.ComicHeaderAction;
  @BuilderParam footerBuilder: (comment: CommentInfo) => void = this.DefaultFooter;
  @BuilderParam contentBuilder: (comment: CommentInfo, fontSize: number, fontColor: Resource,
    lineHeight: number, marginTop: number) => void = this.ComicContent;
  @BuilderParam replyExtraBuilder: () => void = this.ComicReplyExtra;

  /** 统一回复回调：关联作品 id 由调用方在闭包里捕获 */
  onSendReply: (commentId: string, text: string) => void = () => {
  };

  /** 漫画默认右上角动作：删除自己的评论 */
  @Builder
  ComicHeaderAction(comment: CommentInfo) {
    if (this.isOwn(comment.uid)) {
      Row({ space: 2 }) {
        SymbolGlyph($r('sys.symbol.minus_circle'))
          .fontSize(16)
          .fontColor([$r('app.color.og')])
        Text($r('app.string.member_delete'))
          .fontSize(12)
          .fontColor($r('app.color.og'))
      }
      .onClick(() => this.confirmDelete(comment.id, comment.linkBookId))
    }
  }

  @Builder
  DefaultFooter(comment: CommentInfo) {
    // 评论右下角关联漫画 JM 号：右边界与评论正文对齐（同一内容列宽度）
    Row() {
      if (comment.linkBookName) {
        Text(comment.linkBookName)
          .fontSize(14)
          .fontColor($r('app.color.gy'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .onClick(() => {
            if (this.linkClickable) {
              this.onLinkClick();
            }
          })
      }
    }
    .width('100%')
    .justifyContent(FlexAlign.End)
    .margin({ top: 6 })
  }

  private apiService: ApiService = ApiService.getInstance();

  buildHeadUrl(): string {
    if (!this.comment.headUrl) {
      return '';
    }
    let domain = this.apiService.getImageDomain();
    return `https://${domain}${this.comment.headUrl}`;
  }

  // 点击关联漫画跳转
  onLinkClick(): void {
    if (this.comment.linkBookId) {
      navPush('AlbumDetailPage',
        { albumId: parseInt(this.comment.linkBookId) || 0, albumName: this.comment.linkBookName } as AlbumDetailParams);
    }
  }

  doSendReply(): void {
    console.info(
      `[CommentItem] doSendReply cid=${this.comment.id} aid=${this.comment.linkBookId} textLen=${this.replyText.length}`);
    if (!this.replyText.trim()) return;
    this.onSendReply(this.comment.id, this.replyText.trim());
    this.replyText = '';
  }

  /** 官方 CardHeader.subheader：日期下方 expinfo.badges 圆形徽章行（w-8 h-8 rounded-full mr-1） */
  @Builder
  CommentBadges(badges?: CommentBadge[]) {
    // 官方徽章行有无徽章高度一致：恒定 32vp（徽章 w-8 h-8）+ 8vp 上间距
    Row({ space: 4 }) {
      if (badges && badges.length > 0) {
        ForEach(badges, (badge: CommentBadge) => {
          Image(`https://${this.apiService.getImageDomain()}${badge.content}`)
            .width(32)
            .height(32)
            .borderRadius(16)
            .objectFit(ImageFit.Cover)
            .alt(badge.name)
        }, (badge: CommentBadge) => badge.content)
      }
    }
    .width('100%')
    .height(32)
    .margin({ top: 8 })
  }

  /** 官方 Se()：推荐书号标记橙色可点跳转详情，其余正文全文显示（漫画默认正文） */
  @Builder
  ComicContent(comment: CommentInfo, fontSize: number, fontColor: Resource,
    lineHeight: number, marginTop: number) {
    Column() {
      ForEach(splitContentByLines(comment.content), (line: RecommendSegment[], lineIdx: number) => {
        Text() {
          ForEach(line, (seg: RecommendSegment, idx: number) => {
            if (seg.bookId.length > 0) {
              Span(seg.text)
                .fontSize(fontSize)
                .fontColor($r('app.color.og'))
                .onClick(() => {
                  let id = parseInt(seg.bookId) || 0;
                  if (id > 0) {
                    // 官方 Se()：跳转前 sessionStorage.setItem("relatedQuery", re)
                    setRelatedQuery(String(this.currentAlbumId));
                    navPush('AlbumDetailPage', { albumId: id, albumName: '' } as AlbumDetailParams);
                  }
                })
            } else {
              Span(seg.text)
                .fontSize(fontSize)
                .fontColor(fontColor)
            }
          }, (seg: RecommendSegment, idx: number) => `${idx}_${seg.text.length}`)
        }
        .lineHeight(lineHeight)
        .width('100%')
      }, (line: RecommendSegment[], lineIdx: number) => `${lineIdx}`)
    }
    .width('100%')
    .margin({ top: marginTop })
  }

  /** 漫画回复表单附加区：荐书号输入与校验 */
  @Builder
  ComicReplyExtra() {
    Row({ space: 8 }) {
      TextInput({ placeholder: $r('app.string.detail_enter_BN'), text: this.bookInput })
        .width('66%')
        .height(44)
        .maxLength(10)
        .fontSize(14)
        .fontColor($r('app.color.lgy'))
        .backgroundColor($r('app.color.white_bbk'))
        .border({ width: 2, color: $r('app.color.tgy') })
        .borderRadius(4)
        .padding({ left: 8, right: 8 })
        .onChange((value: string) => this.onBookInputChange(value))

      Button($r('app.string.detail_add_BN'))
        .height(44)
        .fontSize(14)
        .fontColor($r('app.color.on_og'))
        .backgroundColor(this.pressedControl === 'addBN' ? '#CC6200' : $r('app.color.og'))
        .borderRadius(4)
        .padding({ left: 16, right: 16 })
        .stateEffect(false)
        .animation({ duration: 200, curve: Curve.EaseInOut })
        .onTouch((event: TouchEvent) => {
          if (event.type === TouchType.Down) {
            this.setPressed('addBN', true);
          } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
            this.setPressed('addBN', false);
          }
        })
        .onClick(() => this.addRecommendBook())
    }
    .width('100%')
    .margin({ top: 8 })

    if (this.bookError.length > 0) {
      Text(this.bookError)
        .fontSize(12)
        .fontColor($r('app.color.red_500'))
        .margin({ top: 4, left: 4 })
    }
  }

  build() {
    Column() {
      // ── 主评论行 ──
      Row() {
        // ── 左侧：头像 + 等级 ──
        Column() {
          // 头像
          if (this.buildHeadUrl()) {
            Image(this.buildHeadUrl())
              .width(48)
              .height(48)
              .borderRadius(24)
              .objectFit(ImageFit.Cover)
              .backgroundColor($r('app.color.gy'))
          } else {
            Image($r('app.media.ic_head'))
              .width(48)
              .height(48)
              .borderRadius(24)
              .objectFit(ImageFit.Cover)
              .backgroundColor($r('app.color.gy'))
          }

          // 等级：官方 text-lgy dark:text-tgy
          Text(this.comment.level ? `Lv${this.comment.level}` : '')
            .fontSize(11)
            .fontColor($r('app.color.lgy_tgy'))
            .width(56)
            .textAlign(TextAlign.Center)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Center)
        .width(60)

        // ── 右侧：用户名 + 称号 + 内容 + 操作 + 关联漫画 ──
        Column() {
          // 用户名 + 称号 + 日期（右上角）
          Row() {
            Text(this.comment.name)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.og'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .onClick(() => this.jumpByJMName(this.comment.name))

            if (this.comment.title) {
              Text(`·${this.comment.title}`)
                .fontSize(14)
                .fontColor($r('app.color.lgy_tgy'))
            }

            Blank()

            this.headerActionBuilder(this.comment)
          }
          .width('100%')

          // 官方 CardHeader.subheader：日期在用户名下方，dark:text-tgy
          Text(this.comment.date ? this.comment.date.substring(0, 10) : '')
            .fontSize(10)
            // 官方 html line-height 1.5：日期行按 14px×1.5=21vp 恒定占位
            .lineHeight(21)
            .fontColor($r('app.color.fg_tgy'))
            .margin({ top: 2 })

          this.CommentBadges(this.comment.badges)

          // 评论内容：官方 text-gy dark:text-tgy
          // 官方 CardHeader pb-0 + 正文 py-0：徽章行与正文之间不额外加间距
          this.contentBuilder(this.comment, 14, $r('app.color.gy'), 22, 0)

          this.footerBuilder(this.comment)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      // ── 官方评论区操作行：IconButton 回复 / 更多回复 + 展开箭头（padding 8 + 圆形圆角 + 渐入渐出遮罩） ──
      Row({ space: 4 }) {
        Button($r('app.string.novel_reply'))
          .fontSize(14)
          .fontColor($r('app.color.gy_og'))
          .backgroundColor(this.pressedControl === 'reply' ? $r('app.color.gy_og_30') : Color.Transparent)
          .padding(8)
          .borderRadius(18)
          .stateEffect(false)
          .animation({ duration: 200, curve: Curve.EaseInOut })
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Down) {
              this.setPressed('reply', true);
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.setPressed('reply', false);
            }
          })
          .onClick(() => this.toggleReplyForm())

        if (this.comment.subComments && this.comment.subComments.length > 0) {
          Button($r('app.string.novel_more_replies'))
            .fontSize(14)
            .fontColor($r('app.color.gy_og'))
            .backgroundColor(this.pressedControl === 'more' ? $r('app.color.gy_og_30') : Color.Transparent)
            .padding(8)
            .borderRadius(18)
            .stateEffect(false)
            .animation({ duration: 200, curve: Curve.EaseInOut })
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.setPressed('more', true);
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.setPressed('more', false);
              }
            })
            .onClick(() => this.toggleSubComments())

          Button() {
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(14)
              .fontColor([$r('app.color.gy_og')])
              .rotate({ angle: this.isExpanded && !this.replyArea ? 180 : 0 })
          }
          .backgroundColor(this.pressedControl === 'arrow' ? $r('app.color.gy_og_30') : Color.Transparent)
          .padding(8)
          .borderRadius(18)
          .stateEffect(false)
          .animation({ duration: 200, curve: Curve.EaseInOut })
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Down) {
              this.setPressed('arrow', true);
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.setPressed('arrow', false);
            }
          })
          .onClick(() => this.toggleSubComments())
        }
      }
      .width('100%')
      .padding({ left: 68 })
      .margin({ top: 6 })

      // ── 子评论区域（仅点「更多回复」展开） ──
      if (this.isExpanded && !this.replyArea
        && this.comment.subComments && this.comment.subComments.length > 0) {
        Column() {
          ForEach(this.comment.subComments, (sub: CommentInfo, subIdx: number) => {
            // 子评论：与主评论布局一致，左侧增加空位
            Row() {
              // ── 左侧：头像 + 等级 ──
              Column() {
                if (sub.headUrl) {
                  Image(`https://${this.apiService.getImageDomain()}${sub.headUrl}`)
                    .width(32)
                    .height(32)
                    .borderRadius(16)
                    .objectFit(ImageFit.Cover)
                    .backgroundColor($r('app.color.gy'))
                } else {
                  Image($r('app.media.ic_head'))
                    .width(32)
                    .height(32)
                    .borderRadius(16)
                    .objectFit(ImageFit.Cover)
                    .backgroundColor($r('app.color.gy'))
                }

                // 等级：官方 text-lgy dark:text-tgy
                if (sub.level) {
                  Text(`Lv${sub.level}`)
                    .fontSize(10)
                    .fontColor($r('app.color.lgy_tgy'))
                    .margin({ top: 2 })
                }
              }
              .alignItems(HorizontalAlign.Center)
              .width(40)

              // ── 右侧：用户名 + 称号 + 内容 ──
              Column() {
                // 用户名 + 称号 + 日期（右上角）
                Row() {
                  Text(sub.name)
                    .fontSize(13)
                    .fontColor($r('app.color.og'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })

                  if (sub.title) {
                    Text(`·${sub.title}`)
                      .fontSize(13)
                      .fontColor($r('app.color.lgy_tgy'))
                  }

                  Blank()

                  // 官方 CardHeader.action：RemoveCircle 图标 + 删除（自己的子评论）
                  if (this.isOwn(sub.uid)) {
                    Row({ space: 2 }) {
                      SymbolGlyph($r('sys.symbol.minus_circle'))
                        .fontSize(16)
                        .fontColor([$r('app.color.og')])
                      Text($r('app.string.member_delete'))
                        .fontSize(11)
                        .fontColor($r('app.color.og'))
                    }
                    .onClick(() => this.confirmDelete(sub.id, this.comment.linkBookId))
                  }
                }
                .width('100%')

                // 官方 CardHeader.subheader：日期在用户名下方，dark:text-tgy
                Text(sub.date ? sub.date.substring(0, 10) : '')
                  .fontSize(10)
                  .fontColor($r('app.color.fg_tgy'))
                  .margin({ top: 2 })

                this.CommentBadges(sub.badges)

                // 评论内容：官方 text-gy dark:text-tgy
                this.contentBuilder(sub, 13, $r('app.color.gy'), 20, 0)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .margin({ left: 6 })
            }
            .width('100%')
            .padding(10)
            .backgroundColor($r('app.color.white_nbk'))
            .borderRadius(6)
            .margin({ top: 6 })
            .alignItems(VerticalAlign.Top)
          }, (sub: CommentInfo) => sub.id)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .margin({ top: 6 })
        .transition(TransitionEffect.OPACITY.animation({ duration: 300, curve: Curve.EaseInOut })
          .combine(TransitionEffect.translate({ y: -8 })
            .animation({ duration: 300, curve: Curve.EaseInOut })))
        //.padding({ left: 20 })  // 左侧增加空位，形成层级
      }

      // ── 官方 M.A 回复表单（仅点「回复」展开） ──
      if (this.isExpanded && this.replyArea) {
        Column() {
          // 官方 85770：placeholder 为硬编码「分享你的想法吧」，dark:bg-bbk
          // 官方 minRows:3 且无 maxRows：minHeight 给起始高度，内容增高不设上限
          TextArea({ placeholder: '分享你的想法吧', text: this.replyText })
            .width('100%')
            .constraintSize({ minHeight: 86 })
            .maxLength(200)
            .enterKeyType(EnterKeyType.NEW_LINE)
            .fontSize(14)
            .fontColor($r('app.color.lgy'))
            .backgroundColor($r('app.color.white_bbk'))
            .border({ width: 2, color: $r('app.color.tgy') })
            .borderRadius(4)
            .padding(8)
            .onChange((value: string) => this.onReplyTextChange(value))

          this.replyExtraBuilder()

          Row() {
            Blank()
            Button($r('app.string.detail_responds'))
              .height(44)
              .fontSize(14)
              .fontColor($r('app.color.on_og'))
              .backgroundColor(this.pressedControl === 'responds' ? '#CC6200' : $r('app.color.og'))
              .borderRadius(4)
              .padding({ left: 16, right: 16 })
              .stateEffect(false)
              .animation({ duration: 200, curve: Curve.EaseInOut })
              .onTouch((event: TouchEvent) => {
                if (event.type === TouchType.Down) {
                  this.setPressed('responds', true);
                } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                  this.setPressed('responds', false);
                }
              })
              .onClick(() => this.doSendReply())
          }
          .width('100%')
          .margin({ top: 8 })
        }
        .width('100%')
        .padding({
          left: 12,
          right: 12,
          top: 8,
          bottom: 8
        })
        .margin({ top: 6 })
        .backgroundColor($r('app.color.white_nbk'))
        .borderRadius(6)
        .alignItems(HorizontalAlign.Start)
        .transition(TransitionEffect.OPACITY.animation({ duration: 300, curve: Curve.EaseInOut })
          .combine(TransitionEffect.translate({ y: -8 })
            .animation({ duration: 300, curve: Curve.EaseInOut })))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.white_nbk'))
    .borderRadius(8)
  }

  /** 按压态渐入渐出：用显式状态 + .animation 驱动遮罩透明度过渡 */
  private setPressed(id: string, pressed: boolean): void {
    if (pressed) {
      this.pressedControl = id;
    } else if (this.pressedControl === id) {
      this.pressedControl = '';
    }
  }

  /** 官方 Ie(t, true)：回复按钮切换展开/收起回复表单（对齐 Collapse timeout="auto"） */
  private toggleReplyForm(): void {
    this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
      let willExpand = !this.isExpanded;
      this.isExpanded = willExpand;
      this.replyArea = true;
      if (willExpand) {
        this.bookError = '';
        // 官方 M.A useEffect：queryId 预填推荐书号输入框
        if (this.prefillBookId && this.currentAlbumId > 0) {
          this.bookInput = String(this.currentAlbumId);
        }
      }
    });
  }

  /** 官方 Ie(t, false)：更多回复按钮切换展开/收起子评论 */
  private toggleSubComments(): void {
    this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
      this.isExpanded = !this.isExpanded;
      this.replyArea = false;
    });
  }

  /** 官方 M.A textarea onChange：过滤非法推荐标记并同步 recommendBN */
  private onReplyTextChange(value: string): void {
    let label = this.resourceText($r('app.string.detail_recommend_book'));
    let cleaned = sanitizeRecommendText(value, label);
    this.replyText = cleaned;
    this.recommendBns = extractRecommendBns(cleaned, label);
    this.bookError = this.recommendBns.length >= 3
      ? this.resourceText($r('app.string.detail_max_recommend_three_books')) : '';
  }

  /** 官方 M.A add_BN 输入框：仅保留字母和数字 */
  private onBookInputChange(value: string): void {
    this.bookInput = value.replace(/[^a-zA-Z0-9]/g, '');
  }

  /** 官方 M.A check_recommend_book：校验通过后追加 "[ 我推荐这本书 <书号> ]" */
  private async addRecommendBook(): Promise<void> {
    let bn = this.bookInput.trim();
    if (bn.length === 0) {
      this.bookError = this.resourceText($r('app.string.detail_enter_BN'));
      return;
    }
    if (this.recommendBns.length >= 3) {
      this.bookError = this.resourceText($r('app.string.detail_max_recommend_three_books'));
      return;
    }
    try {
      let resp = await this.apiService.checkRecommendBN(bn);
      let data = resp?.data as Record<string, Object> | undefined;
      if (String(data?.status ?? '') === 'ok') {
        let tag = `[ ${this.resourceText($r('app.string.detail_recommend_book'))} ${bn} ]`;
        this.replyText = `${this.replyText}${tag}`;
        this.recommendBns = [...this.recommendBns, bn];
        this.bookInput = '';
        this.bookError = '';
        ErrorCenter.toast(String(data?.msg ?? ''), 5000);
      } else {
        ErrorCenter.toast(
          String(data?.msg ?? this.resourceText($r('app.string.detail_book_not_found'))), 5000);
      }
    } catch (err) {
      ErrorCenter.toast(this.resourceText($r('app.string.detail_book_not_found')), 5000);
    }
  }

  private resourceText(resource: Resource): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  /** 仅自己的评论显示删除（官方 UID === memberInfo.uid） */
  private isOwn(uid: string): boolean {
    return uid.length > 0 && uid === this.apiService.getUserSession().uid;
  }

  /** 官方删除确认弹窗：member.delete + snack.confirm_delete */
  private confirmDelete(commentId: string, aid: string): void {
    AlertDialog.show({
      title: this.resourceText($r('app.string.member_delete')),
      message: this.resourceText($r('app.string.snack_confirm_delete')),
      confirm: {
        value: this.resourceText($r('app.string.member_delete')),
        action: () => this.onDeleteComment(commentId, aid)
      },
      cancel: () => {
      }
    });
  }

  /** 官方用户名含 JM{id} 时点击跳该漫画详情（当前详情不跳） */
  private jumpByJMName(name: string): void {
    let id = name.split('JM')[1];
    if (id && id !== String(this.currentAlbumId)) {
      let albumId = parseInt(id) || 0;
      if (albumId > 0) {
        navPush('AlbumDetailPage', { albumId: albumId, albumName: '' } as AlbumDetailParams);
      }
    }
  }
}
