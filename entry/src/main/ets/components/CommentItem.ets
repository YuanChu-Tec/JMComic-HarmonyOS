import { ApiService } from '../network/ApiService';
import { CommentInfo } from '../models/ComicAlbum';
import { navPush } from '../common/NavHelper';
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
  onSendReply: (commentId: string, albumId: string, text: string) => void = () => {};
  @Prop currentAlbumId: number = 0;

  onDeleteComment: (commentId: string, aid: string) => void = () => {
  };
  @State replyText: string = '';
  linkClickable: boolean = true;  // 关联漫画是否可点击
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
    this.onSendReply(this.comment.id, this.comment.linkBookId, this.replyText.trim());
    this.replyText = '';
  }

  /** 官方 Se()：推荐书号标记橙色可点跳转详情，其余正文全文显示 */
  @Builder
  CommentContent(content: string, fontSize: number, fontColor: Resource, lineHeight: number, marginTop: number) {
    Column() {
      ForEach(splitContentByLines(content), (line: RecommendSegment[], lineIdx: number) => {
        Text() {
          ForEach(line, (seg: RecommendSegment, idx: number) => {
            if (seg.bookId.length > 0) {
              Span(seg.text)
                .fontSize(fontSize)
                .fontColor($r('app.color.og'))
                .onClick(() => {
                  let id = parseInt(seg.bookId) || 0;
                  if (id > 0) {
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
              .backgroundColor($r('app.color.page_alt'))
          } else {
            Image($r('app.media.ic_head'))
              .width(48)
              .height(48)
              .borderRadius(24)
              .objectFit(ImageFit.Cover)
              .backgroundColor($r('app.color.page_alt'))
          }

          // 等级
          Text(this.comment.level ? `Lv${this.comment.level}` : '')
            .fontSize(11)
            .fontColor($r('app.color.og'))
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
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.fg'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .onClick(() => this.jumpByJMName(this.comment.name))

            if (this.comment.title) {
              Text(`·${this.comment.title}`)
                .fontSize(14)
                .fontColor($r('app.color.og'))
            }

            Blank()

            // 官方 CardHeader.action：RemoveCircle 图标 + 删除（仅自己的评论）
            if (this.isOwn(this.comment.uid)) {
              Row({ space: 2 }) {
                SymbolGlyph($r('sys.symbol.minus_circle'))
                  .fontSize(16)
                  .fontColor([$r('app.color.og')])
                Text($r('app.string.member_delete'))
                  .fontSize(12)
                  .fontColor($r('app.color.og'))
              }
              .onClick(() => this.confirmDelete(this.comment.id, this.comment.linkBookId))
            }
          }
          .width('100%')

          // 官方 CardHeader.subheader：日期在用户名下方
          Text(this.comment.date ? this.comment.date.substring(0, 10) : '')
            .fontSize(10)
            .fontColor($r('app.color.lgy'))
            .margin({ top: 2 })

          // 评论内容
          this.CommentContent(this.comment.content, 14, $r('app.color.fg'), 22, 6)

          // 关联漫画显示在右下角（官方评论项不显示点赞数）
          Row() {
            Blank()

            if (this.comment.linkBookId && this.comment.linkBookName) {
              Text(this.comment.linkBookName)
                .fontSize(10)
                .fontColor($r('app.color.og'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .onClick(this.linkClickable ? () => this.onLinkClick() : undefined)
            }
          }
          .width('100%')
          .margin({ top: 6 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      // ── 子评论区域（常驻） ──
      if (this.comment.subComments && this.comment.subComments.length > 0) {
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
                    .backgroundColor($r('app.color.page_alt'))
                } else {
                  Image($r('app.media.ic_head'))
                    .width(32)
                    .height(32)
                    .borderRadius(16)
                    .objectFit(ImageFit.Cover)
                    .backgroundColor($r('app.color.page_alt'))
                }

                // 等级
                if (sub.level) {
                  Text(`Lv${sub.level}`)
                    .fontSize(10)
                    .fontColor($r('app.color.og'))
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
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.gy'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })

                  if (sub.title) {
                    Text(`·${sub.title}`)
                      .fontSize(13)
                      .fontColor($r('app.color.og'))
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

                // 官方 CardHeader.subheader：日期在用户名下方
                Text(sub.date ? sub.date.substring(0, 10) : '')
                  .fontSize(10)
                  .fontColor($r('app.color.lgy'))
                  .margin({ top: 2 })

                // 评论内容
                this.CommentContent(sub.content, 13, $r('app.color.gy'), 20, 4)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .margin({ left: 6 })
            }
            .width('100%')
            .padding(10)
            .backgroundColor($r('app.color.page_alt'))
            .borderRadius(6)
            .margin({ top: 6 })
            .alignItems(VerticalAlign.Top)
          }, (sub: CommentInfo) => sub.id)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .margin({ top: 6 })
        //.padding({ left: 20 })  // 左侧增加空位，形成层级
      }

      // ── 回复输入框（常驻） ──
      Row() {
        TextArea({ placeholder: $r('app.string.forum_give_response'), text: this.replyText })
          .layoutWeight(1)
          .height(36)
          .maxLength(200)
          .enterKeyType(EnterKeyType.NEW_LINE)
          .fontSize(13)
          .backgroundColor($r('app.color.default_bg'))
          .borderRadius(18)
          .padding({ left: 14, right: 14 })
          .onChange((value: string) => { this.replyText = value; })

        Stack() {
          Text('发送')
            .fontSize(13)
            .fontColor($r('app.color.og'))
        }
        .width(40)
        .height(40)
        .onClick(() => this.doSendReply())
      }
      .width('100%')
      .padding({ top: 8 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.white_nbk'))
    .borderRadius(8)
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
