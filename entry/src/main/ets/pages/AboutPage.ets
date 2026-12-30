import { pasteboard } from '@kit.BasicServicesKit';
import { common, Want } from '@kit.AbilityKit';
import { ApiService } from '../network/ApiService';
import { RELEASES_PAGE_URL, UpdateManager } from '../services/UpdateManager';
import { navPop } from '../common/NavHelper';
import { HAIRLINE_BORDER } from '../utils/UiEffects';
import { ErrorCenter } from '../common/ErrorCenter';

/**
 * 防失联页面 — 展示官方及开发者联系方式
 */
@Component
struct AboutPage {
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @State currentVersion: string = '';
  @State latestVersion: string = '';
  @State versionLoading: boolean = false;
  @State versionError: boolean = false;
  @State versionRateLimited: boolean = false;
  private apiService: ApiService = ApiService.getInstance();

  aboutToAppear(): void {
    AppStorage.setOrCreate('topBarDark', false);
    this.loadVersions();
  }

  aboutToDisappear(): void {
    AppStorage.setOrCreate('topBarDark', true);
  }

  build() {
    NavDestination() {
    Column() {
      // ── 顶部栏 ──
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(22)
            .fontColor([$r('app.color.fg')])
        }
        .backgroundColor($r('app.color.white_90'))
        .borderRadius(18)
        .border(HAIRLINE_BORDER)
        .width(36)
        .height(36)
        .onClick(() => navPop())

        Text('防失联')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.fg'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .margin({ right: 36 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topSafeHeight + 6, bottom: 6 })
      .backgroundColor($r('app.color.white_bbk'))

      // ── 内容区 ──
      Scroll() {
        Column() {

          // ── 官方 ──
          Column() {
            Text('官方')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.fg'))
              .margin({ bottom: 16 })

            Row() {
              Text('官网')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              Text('18comic.vip')
                .fontSize(14)
                .fontColor($r('app.color.og'))
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10 })
                .decoration({ type: TextDecorationType.Underline, color: $r('app.color.og') })
                .onClick(() => this.openUrl('https://18comic.vip'))

              Button('复制')
                .fontSize(12)
                .fontColor($r('app.color.og'))
                .backgroundColor($r('app.color.warm_100'))
                .borderRadius(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .onClick(() => this.copyText('18comic.vip'))
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })

            Row() {
              Text('备用')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              Text('18comic.org')
                .fontSize(14)
                .fontColor($r('app.color.og'))
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10 })
                .decoration({ type: TextDecorationType.Underline, color: $r('app.color.og') })
                .onClick(() => this.openUrl('https://18comic.org'))

              Button('复制')
                .fontSize(12)
                .fontColor($r('app.color.og'))
                .backgroundColor($r('app.color.warm_100'))
                .borderRadius(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .onClick(() => this.copyText('18comic.org'))
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })

            Row() {
              Text('纸飞机')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              Text('https://t.me/JM_comic')
                .fontSize(14)
                .fontColor($r('app.color.og'))
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10 })
                .decoration({ type: TextDecorationType.Underline, color: $r('app.color.og') })
                .onClick(() => this.openUrl('https://t.me/JM_comic'))

              Button('复制')
                .fontSize(12)
                .fontColor($r('app.color.og'))
                .backgroundColor($r('app.color.warm_100'))
                .borderRadius(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .onClick(() => this.copyText('https://t.me/JM_comic'))
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
          }
          .width('100%')
          .padding(20)
          .backgroundColor($r('app.color.white_bbk'))
          .borderRadius(12)
          .margin({ top: 20 })

          // ── 我的 ──
          Column() {
            Text('我的')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.fg'))
              .margin({ bottom: 16 })

            Row() {
              Text('GitHub')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              Text('https://github.com/YuanChu-Tec/JMComic-HarmonyOS')
                .fontSize(14)
                .fontColor($r('app.color.og'))
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10 })
                .decoration({ type: TextDecorationType.Underline, color: $r('app.color.og') })
                .onClick(() => this.openUrl('https://github.com/YuanChu-Tec/JMComic-HarmonyOS'))

              Button('复制')
                .fontSize(12)
                .fontColor($r('app.color.og'))
                .backgroundColor($r('app.color.warm_100'))
                .borderRadius(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .onClick(() => this.copyText('https://github.com/YuanChu-Tec/JMComic-HarmonyOS'))
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })

            Row() {
              Text('企鹅')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              Text('1075753335')
                .fontSize(14)
                .fontColor($r('app.color.fg'))
                .layoutWeight(1)

              Button('复制')
                .fontSize(12)
                .fontColor($r('app.color.og'))
                .backgroundColor($r('app.color.warm_100'))
                .borderRadius(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .onClick(() => this.copyText('1075753335'))
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })

            Row() {
              Text('纸飞机')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              Text('https://t.me/HMTGchat')
                .fontSize(14)
                .fontColor($r('app.color.og'))
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10 })
                .decoration({ type: TextDecorationType.Underline, color: $r('app.color.og') })
                .onClick(() => this.openUrl('https://t.me/HMTGchat'))

              Button('复制')
                .fontSize(12)
                .fontColor($r('app.color.og'))
                .backgroundColor($r('app.color.warm_100'))
                .borderRadius(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .onClick(() => this.copyText('https://t.me/HMTGchat'))
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
          }
          .width('100%')
          .padding(20)
          .backgroundColor($r('app.color.white_bbk'))
          .borderRadius(12)
          .margin({ top: 16 })

          // ── 版本 ──
          Column() {
            Text('版本')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.fg'))
              .margin({ bottom: 16 })

            Row() {
              Text('当前版本')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              Text(this.currentVersion ? 'JMComic' + this.currentVersion : '未知')
                .fontSize(14)
                .fontColor($r('app.color.fg'))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })

            Row() {
              Text('最新版本')
                .fontSize(14)
                .fontColor($r('app.color.gy'))
                .width(80)

              if (this.versionLoading) {
                LoadingProgress()
                  .width(16)
                  .height(16)
                  .color($r('app.color.og'))
              } else if (this.versionRateLimited) {
                Text('GitHub 接口限流，请稍后再试')
                  .fontSize(14)
                  .fontColor($r('app.color.gy'))
                  .layoutWeight(1)
                  .padding({ top: 10, bottom: 10 })
              } else if (this.versionError) {
                Text('获取失败，点击重试')
                  .fontSize(14)
                  .fontColor($r('app.color.og'))
                  .layoutWeight(1)
                  .padding({ top: 10, bottom: 10 })
                  .onClick(() => this.loadVersions())
              } else {
                Text(this.latestVersion ? 'JMComic' + this.latestVersion : '未知')
                  .fontSize(14)
                  .fontColor($r('app.color.fg'))
                  .layoutWeight(1)
              }
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })

            if (this.hasNewVersion()) {
              Row() {
                Text('发现新版本，点击前往下载')
                  .fontSize(14)
                  .fontColor($r('app.color.og'))
                  .padding({ top: 10, bottom: 10 })
                  .decoration({ type: TextDecorationType.Underline, color: $r('app.color.og') })
                  .onClick(() => this.openUrl(RELEASES_PAGE_URL))
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
            }
          }
          .width('100%')
          .padding(20)
          .backgroundColor($r('app.color.white_bbk'))
          .borderRadius(12)
          .margin({ top: 16 })

          Blank().height(32)
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .layoutWeight(1)
      // 内容固定就几块，一屏放得下时 Scroll 会垂直居中，这里显式顶部对齐
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.default_bg'))
    }
    .hideTitleBar(true)
    .onShown(() => this.loadVersions())
  }

  /** 读取当前版本 + 拉取最新版本 */
  private async loadVersions(): Promise<void> {
    let mgr = UpdateManager.getInstance();
    this.currentVersion = mgr.getCurrentVersion();
    this.versionLoading = true;
    this.versionError = false;
    this.versionRateLimited = false;
    let latest = await mgr.fetchLatestVersion();
    this.versionLoading = false;
    this.versionRateLimited = mgr.wasRateLimited();
    if (!latest && !this.versionRateLimited) {
      this.versionError = true;
    } else if (latest) {
      this.latestVersion = latest;
    }
  }

  /** 是否存在新版本 */
  private hasNewVersion(): boolean {
    return UpdateManager.getInstance().isNewer(this.latestVersion, this.currentVersion);
  }

  openUrl(url: string): void {
    let context = getContext(this) as common.UIAbilityContext;
    let want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browser'],
      uri: url
    };
    context.startAbility(want).catch((err: Error) => {
      ErrorCenter.report(err, '打开链接失败，请稍后重试');
    });
  }

  copyText(text: string): void {
    let pasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    let systemPasteboard = pasteboard.getSystemPasteboard();
    systemPasteboard.setData(pasteData).then(() => {
      console.info('[AboutPage] 复制成功');
    }).catch((err: Error) => {
      ErrorCenter.report(err, '复制失败，请稍后重试');
    });
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function AboutPageBuilder() {
  AboutPage();
}
