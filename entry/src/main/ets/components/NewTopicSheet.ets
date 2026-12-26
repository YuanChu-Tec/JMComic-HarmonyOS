/**
 * 官方「开启新话题」弹窗（对应 9630.4fc6c33b.chunk.js 的 M 组件）：bindSheet 对等实现。
 * 多行输入（EnterKeyType.NEW_LINE，回车换行）+ 推荐书号校验插入 + 发表按钮。
 */
import { ApiService } from '../network/ApiService';
import { ErrorCenter } from '../common/ErrorCenter';
import { getDialogMaterial } from '../utils/UiEffects';

@Component
export struct NewTopicSheet {
  @Link @Watch('onShowChange') isShow: boolean;
  @Prop queryId: number = 0;
  @State text: string = '';
  @State bookInput: string = '';
  @State recommendBns: string[] = [];
  @State bookError: string = '';
  @State isSpoiler: boolean = false;
  private apiService: ApiService = ApiService.getInstance();
  private sheetMaterial = getDialogMaterial();

  onPublish: (text: string) => void = () => {
  };

  @Builder
  NewTopicSheetBuilder() {
    Column() {
      Row() {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.arrow_left'))
            .fontSize(24)
            .fontColor([$r('app.color.on_og')])
          Text($r('app.string.forum_start_new_topic'))
            .fontSize(18)
            .fontColor($r('app.color.fg'))
        }
        .onClick(() => this.close())

        Blank()

        Row({ space: 12 }) {
          Row({ space: 4 }) {
            Checkbox({ name: 'spoilers' })
              .shape(CheckBoxShape.ROUNDED_SQUARE)
              .select(this.isSpoiler)
              .selectedColor($r('app.color.og'))
              .width(22)
              .height(22)
              .onChange((value: boolean) => {
                this.isSpoiler = value;
              })
            Text($r('app.string.forum_spoiler_alert'))
              .fontSize(14)
              .fontColor($r('app.color.fg'))
          }

          Text($r('app.string.forum_publish'))
            .fontSize(18)
            .fontColor(this.text.trim().length > 0 ? $r('app.color.og') : $r('app.color.fg'))
            .onClick(() => this.publish())
        }
      }
      .width('100%')
      .height(64)
      .padding({ left: 12, right: 12 })

      Column() {
        Row({ space: 8 }) {
          TextInput({ placeholder: $r('app.string.detail_enter_BN'), text: this.bookInput })
            .maxLength(10)
            .width('66%')
            .height(44)
            .fontSize(16)
            .fontColor($r('app.color.lgy'))
            .backgroundColor($r('app.color.default_bg'))
            .border({ width: 2, color: $r('app.color.tgy') })
            .borderRadius(6)
            .padding({ left: 8, right: 8 })
            .onChange((value: string) => {
              this.bookInput = value;
            })

          Button($r('app.string.detail_add_BN'))
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.on_og'))
            .backgroundColor($r('app.color.og'))
            .borderRadius(6)
            .padding({ left: 16, right: 16 })
            .onClick(() => this.addRecommendBook())
        }
        .width('100%')

        if (this.bookError.length > 0) {
          Text(this.bookError)
            .fontSize(13)
            .fontColor($r('app.color.red_500'))
            .margin({ top: 4 })
        }

        TextArea({ placeholder: $r('app.string.forum_saySomething'), text: this.text })
          .width('100%')
          .layoutWeight(1)
          .maxLength(200)
          .enterKeyType(EnterKeyType.NEW_LINE)
          .fontSize(16)
          .margin({ top: 12 })
          .padding({
            left: 8,
            right: 8,
            top: 12,
            bottom: 12
          })
          .onChange((value: string) => {
            this.text = value;
          })
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 12, right: 12, top: 12 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Column()
      .width('100%')
      .height(0)
      .bindSheet($$this.isShow, this.NewTopicSheetBuilder(), {
        height: '100%',
        dragBar: false,
        showClose: false,
        preferType: SheetType.BOTTOM,
        backgroundColor: Color.Transparent,
        systemMaterial: this.sheetMaterial
      })
  }

  /** 官方 useEffect：弹窗打开时把 queryId 预填到书号输入框 */
  private onShowChange(): void {
    if (this.isShow) {
      this.bookInput = String(this.queryId);
    }
  }

  private resourceText(resource: Resource): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  private close(): void {
    this.text = '';
    this.bookInput = '';
    this.recommendBns = [];
    this.bookError = '';
    this.isSpoiler = false;
    this.isShow = false;
  }

  /** 官方 check_recommend_book：校验通过后插入 "[ 我推荐这本书 <书号> ]"，最多 3 个 */
  private async addRecommendBook(): Promise<void> {
    let bn = this.bookInput.trim();
    if (bn.length === 0) {
      this.bookError = this.resourceText($r('app.string.detail_add_BN'));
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
        this.recommendBns = [...this.recommendBns, bn];
        this.bookInput = '';
        this.bookError = '';
        let tag = `[ ${this.resourceText($r('app.string.detail_recommend_book'))} ${bn} ]`;
        this.text = this.text.length > 0 ? `${this.text}${tag}` : tag;
        ErrorCenter.toast(String(data?.msg ?? ''), 5000);
      } else {
        ErrorCenter.toast(
          String(data?.msg ?? this.resourceText($r('app.string.detail_book_not_found'))), 5000);
      }
    } catch (err) {
      ErrorCenter.toast(this.resourceText($r('app.string.detail_book_not_found')), 5000);
    }
  }

  private publish(): void {
    let content = this.text.trim();
    if (content.length === 0) {
      return;
    }
    this.onPublish(content);
    this.close();
  }
}
