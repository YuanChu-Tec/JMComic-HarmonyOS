/**
 * 官方作品分享弹窗（对应官方 66511 模块）：bindSheet 对等实现。
 * 展示 ${main_web_host}/album/{id}、Copy 按钮与 Messenger/Email/Facebook/Telegram/Whatsapp 五渠道。
 * 五渠道按官方 react-share 的网页/深链跳转，不区分本地是否安装应用。
 */
import { common, Want } from '@kit.AbilityKit';
import { uiMaterial } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { ErrorCenter } from '../common/ErrorCenter';
import { getDialogMaterial } from '../utils/UiEffects';

@Component
export struct ShareSheet {
  @Link isShow: boolean;
  @Link shareUrl: string;
  /** 半模态沉浸光感材质（ULTRA_THICK，API 26+，与 CategoryView 弹窗同款） */
  private sheetMaterial: uiMaterial.ImmersiveMaterial | undefined = getDialogMaterial();

  @Builder
  ShareChannelItem(icon: Resource, label: string, channel: string) {
    Column({ space: 6 }) {
      Image(icon)
        .width(42)
        .height(42)
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.gy'))
    }
    .layoutWeight(1)
    .onClick(() => this.openShareChannel(channel))
  }

  /** 华为分享：官方系统 Symbol + 红色圆底 */
  @Builder
  HuaweiShareItem() {
    Column({ space: 6 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.share'))
          .fontSize(24)
          .fontColor([Color.White])
      }
      .width(42)
      .height(42)
      .borderRadius(21)
      .backgroundColor('#CF0A2C')

      Text('华为分享')
        .fontSize(11)
        .fontColor($r('app.color.gy'))
    }
    .layoutWeight(1)
    .onClick(() => this.openHuaweiShare())
  }

  /** 官方分享弹窗内容：py-4 拖条 + URL(h-20) + Copy + 提示(撑满剩余空间贴底) + 底部 bottom-10 五渠道 */
  @Builder
  ShareSheetBuilder() {
    Column() {
      Row()
        .width(32)
        .height(1)
        .backgroundColor('#bbbbbb')
        .margin({ top: 16 })

      Column() {
        Text(this.shareUrl)
          .fontSize(12.8)
          .fontColor($r('app.color.gy'))
          .textAlign(TextAlign.Center)
          .width('100%')
      }
      .width('100%')
      .height(80)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)

      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
          .fontSize(16)
          .fontColor([$r('app.color.gy')])
        Text($r('app.string.ichiban_copy'))
          .fontSize(13)
          .fontColor($r('app.color.gy'))
      }
      .justifyContent(FlexAlign.Center)
      .width('66%')
      .height(32)
      .border({ width: 1, color: $r('app.color.blue_800') })
      .borderRadius(6)
      .onClick(() => this.copyShareUrl())

      Column() {
        Text('No recommended people to share with')
          .fontSize(12)
          .fontColor($r('app.color.gy'))
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.End)
      .padding({ bottom: 36 })

      Row() {
        this.HuaweiShareItem()
        this.ShareChannelItem($r('app.media.share_messenger'), 'Messenger', 'messenger')
        this.ShareChannelItem($r('app.media.share_email'), 'Email', 'email')
        this.ShareChannelItem($r('app.media.share_facebook'), 'Facebook', 'facebook')
        this.ShareChannelItem($r('app.media.share_telegram'), 'Telegram', 'telegram')
        this.ShareChannelItem($r('app.media.share_whatsapp'), 'Whatsapp', 'whatsapp')
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceAround)
      .margin({ bottom: 40 })
    }
    .width('100%')
    .height('100%')
    .borderRadius({ topLeft: 24, topRight: 24 })
  }

  build() {
    Column()
      .width('100%')
      .height(0)
      .bindSheet($$this.isShow, this.ShareSheetBuilder(), {
        height: '50%',
        dragBar: false,
        showClose: false,
        preferType: SheetType.BOTTOM,
        backgroundColor: Color.Transparent,
        systemMaterial: this.sheetMaterial
      })
  }

  private resourceText(resource: Resource): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  /** 官方 Copy 按钮：复制分享 URL、toast copied、1 秒后关闭弹窗 */
  private copyShareUrl(): void {
    try {
      let data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.shareUrl);
      pasteboard.getSystemPasteboard().setData(data);
      ErrorCenter.toast(this.resourceText($r('app.string.snack_copy_success')));
      setTimeout(() => {
        this.isShow = false;
      }, 1000);
    } catch (e) {
      console.error('[ShareSheet] copyShareUrl error:', JSON.stringify(e));
      ErrorCenter.toast('复制失败');
    }
  }

  /** 华为分享：ShareKit 系统分享面板，分享当前漫画链接 */
  private openHuaweiShare(): void {
    try {
      let sharedData = new systemShare.SharedData({
        utd: 'general.text',
        content: this.shareUrl,
        title: '分享这篇漫画！'
      });
      let controller = new systemShare.ShareController(sharedData);
      controller.show(getContext(this) as common.UIAbilityContext, {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      }).catch((err: Error) => {
        ErrorCenter.report(err, '打开华为分享失败');
      });
    } catch (err) {
      ErrorCenter.report(err as Error, '打开华为分享失败');
    }
  }

  /** 官方五渠道：react-share 的网页/深链跳转，按官方参数拼装 */
  private openShareChannel(channel: string): void {
    let url = encodeURIComponent(this.shareUrl);
    let title = encodeURIComponent('分享这篇漫画！');
    let target = '';
    if (channel === 'messenger') {
      target = `https://www.facebook.com/dialog/send?link=${url}&redirect_uri=${url}`;
    } else if (channel === 'email') {
      target = `mailto:?subject=${title}&body=${url}`;
    } else if (channel === 'facebook') {
      target = `https://www.facebook.com/sharer/sharer.php?u=${url}`;
    } else if (channel === 'telegram') {
      target = `https://telegram.me/share/url?url=${url}&text=${title}`;
    } else if (channel === 'whatsapp') {
      target = `https://api.whatsapp.com/send?text=${title}%20${url}`;
    }
    if (target.length === 0) {
      return;
    }
    // mailto: 由系统邮件应用处理，不能限定 entity.system.browser
    let want: Want = channel === 'email'
      ? { action: 'ohos.want.action.viewData', uri: target }
      : {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browser'],
        uri: target
      };
    (getContext(this) as common.UIAbilityContext).startAbility(want).catch((err: Error) => {
      ErrorCenter.report(err, '打开分享渠道失败');
    });
  }
}
