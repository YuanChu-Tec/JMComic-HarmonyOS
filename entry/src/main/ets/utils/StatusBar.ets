/**
 * 状态栏内容色（时间/信号/电量图标）切换。
 *
 * 自绘顶栏有两种底色：
 * - 深色（bbk #232323，首页/分类/详情/评论/更多）→ 图标白色
 * - 浅色（设置/下载/关于/账号/登录等白底顶栏）→ 图标黑色
 *
 * 窗口实例由 EntryAbility 启动时写入 AppStorage('mainWindow')。
 */

import { window } from '@kit.ArkUI';

export class StatusBar {
  /** 深色背景：白色图标 */
  static light(): void {
    StatusBar.apply('#FFFFFF');
  }

  /** 浅色背景：黑色图标 */
  static dark(): void {
    StatusBar.apply('#000000');
  }

  private static apply(color: string): void {
    let win = AppStorage.get<window.Window>('mainWindow');
    if (win === undefined) {
      return;
    }
    win.setWindowSystemBarProperties({ statusBarContentColor: color })
      .catch((err: Error) => {
        console.warn(`[StatusBar] set content color failed: ${JSON.stringify(err)}`);
      });
  }
}
