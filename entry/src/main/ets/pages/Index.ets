import { curves, uiMaterial } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { motion } from '@kit.MultimodalAwarenessKit';
import { HoldingHandleUtil } from '../utils/HoldingHandleUtil';
import { getDialogMaterial } from '../utils/UiEffects';
import { StatusBar } from '../utils/StatusBar';
import { ErrorCenter } from '../common/ErrorCenter';
import { HttpClient } from '../network/HttpClient';
import { ApiService } from '../network/ApiService';
import { CacheManager } from '../services/CacheManager';
import { hdsMaterial, HdsTabs, HdsTabsController } from '@kit.UIDesignKit';
import { DeviceUtils } from 'common';
import { AccountManager, ActiveCredentials } from '../services/AccountManager';
import { CleanupRule, ComicLibrary } from '../services/ComicLibrary';
import { navPush, setActiveNavPathStack } from '../common/NavHelper';
import { ProfileView } from './ProfileView';
import { HomeView } from './HomeView';
import { CategoryView } from './CategoryView';
import { NovelsView } from './NovelsView';
import { ForumView } from './ForumView';
import { LoadingDialog } from '../components/LoadingDialog';

interface OrderItem {
  key: string;
  label: string;
}

interface ForumModeItem {
  key: string;
  label: string;
}

interface ImageSourceOption {
  key: string;
  title: string;
}

/** 智感握姿防抖：只有连续保持 500ms 的握持状态才触发按钮换边（参考项目同值） */
const HOLDING_STABLE_MS = 500;

// 主入口 — HdsTabs 悬浮页签
// ═══════════════════════════════════════════
@Entry
@Component
struct Index {
  @State currentIndex: number = 0;
  @State capsuleAngle: number = 0;
  @State showAboutHint: boolean = false;
  private cacheManager: CacheManager | null = null;
  @StorageProp('home_latest_page_loading') homeLatestPageLoading: boolean = false;
  /** 首页查看更多跳分类页时写入目标 Tab（-1 表示无请求） */
  @StorageProp('tabJumpTo') @Watch('onTabJumpRequest') tabJumpTo: number = -1;
  /** 当前页面顶栏是否深色（true → 状态栏白色图标）；由各页 aboutToAppear 写入 */
  @StorageProp('topBarDark') @Watch('onTopBarDarkChanged') topBarDark: boolean = true;
  private routeDialog: CustomDialogController | null = null;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  // Navigation 根容器导航栈：唯一实例，经 AppStorage 供全部页面/组件使用（NavHelper）
  private pathStack: NavPathStack = new NavPathStack();
  private controller: HdsTabsController = new HdsTabsController();
  private apiService: ApiService = ApiService.getInstance();
  // 沉浸光感材质（API 26，三重门控）：官方约束其仅在标题栏/底部 TabBar 生效，内容区不生效
  // （UiEffects 内有说明）。此处保留挂载是「支持即启用」的口径；顶栏图标钮的可视化边缘
  // 由玻璃底 + 发丝描边承担，材质不生效时不会退化为裸图标
  private dialogMaterial: uiMaterial.ImmersiveMaterial | undefined = getDialogMaterial();
  private capsuleTimer: number = -1;
  private capsuleStep: number = 0;
  private readonly capsuleAngles: number[] = [-18, 15, -10, 6, 0];
  // 待生效的握姿换边定时器（-1 表示无）
  private holdDebounceTimer: number = -1;

  /** 顶栏深浅变化时同步状态栏图标颜色（系统不提供按背景自动反色，只能显式设置） */
  onTopBarDarkChanged(): void {
    if (this.topBarDark) {
      StatusBar.light();
    } else {
      StatusBar.dark();
    }
  }

  /** 其他页请求切 Tab（首页查看更多跳分类页）；消费后复位为 -1 */
  onTabJumpRequest(): void {
    let target: number = AppStorage.get<number>('tabJumpTo') ?? -1;
    if (target < 0) {
      return;
    }
    AppStorage.setOrCreate('tabJumpTo', -1);
    // 必须走 changeIndex 才有切换动画；直接改 this.currentIndex 会跳过动画
    // （currentIndex 由 HdsTabs.onChange 回填）
    this.controller.changeIndex(target);
  }

  async aboutToAppear(): Promise<void> {
    // 首帧状态栏：按当前顶栏声明（默认深色顶栏 → 白色图标）
    this.onTopBarDarkChanged();
    // 注册全局导航栈（须早于任何子组件的跳转调用）
    AppStorage.setOrCreate('navPathStack', this.pathStack);
    setActiveNavPathStack(this.pathStack);
    // 每次启动显示一次，点「不再显示」后持久化关闭
    this.cacheManager = await CacheManager.getInstance();
    if (!this.cacheManager.hasSeenAboutHint()) {
      setTimeout(() => {
        this.showAboutHint = true;
      }, 500);
    }
    this.startCapsuleAnimation();
    // 智感握姿：订阅系统左右手握持事件（不支持的设备内部静默降级，按钮恒停默认右下）
    HoldingHandleUtil.start((status: motion.HoldingHandStatus) => {
      this.handleHoldingStatusChange(status);
    });
    // 冷启动恢复登录态，分两步：
    // 1) 用本地会话快照先点亮界面——首页/个人中心一进来就是已登录，不等网络
    // 2) 后台静默登录复验；失败则退回未登录态（快照与内存会话一起清）
    let accountManager = AccountManager.getInstance();
    try {
      await accountManager.init();
    } catch (err) {
      console.warn('[Index] account init failed:', JSON.stringify(err));
    }
    // 注册会话过期时的静默重登回调（供 ApiService 在长时使用 401/会话失效时自动续期）
    this.apiService.setReloginHandler(async (): Promise<boolean> => {
      let creds = accountManager.getActiveCredentials();
      if (creds === null) {
        accountManager.clearSessionSnapshot();
        this.apiService.logout();
        return false;
      }
      try {
        HttpClient.deleteCookie('AVS');
        let session = await this.apiService.login(creds.username, creds.password);
        await accountManager.recordLogin(creds.username, creds.password, session, true);
        return true;
      } catch (err) {
        let msg = (err as Error).message || '';
        let networkIssue = msg.includes('网络') || msg.includes('超时');
        if (!networkIssue) {
          accountManager.clearSessionSnapshot();
          this.apiService.logout();
        }
        return false;
      }
    });
    // 用户关掉「自动登录」时，快照与凭据都不参与启动，直接停在未登录
    let autoLogin = accountManager.isAutoLoginEnabled();
    let snapshot = autoLogin ? accountManager.loadSessionSnapshot() : null;
    let creds = autoLogin ? accountManager.getActiveCredentials() : null;
    // 必须先置 pending 再点亮登录态：isLoggedIn 的 @Watch 是同步触发的，
    // 晚一步个人中心就会拿着未复验的会话去拉收藏
    if (creds !== null) {
      AppStorage.setOrCreate('sessionPending', true);
    }
    if (snapshot !== null) {
      this.apiService.adoptSession(snapshot);
    }
    if (creds !== null) {
      // 不 await：复验走后台，慢网络也不拖住首屏
      this.silentLogin(accountManager, creds);
    } else if (snapshot !== null) {
      // 有快照却没留密码（未勾选「记住密码」），无法复验，直接回到未登录
      accountManager.clearSessionSnapshot();
      this.apiService.logout();
    }
    // 后台按用户设置清理图片仓库中的过期章节（不阻塞首屏）
    this.autoCleanupLibrary();
  }

  /**
   * 后台静默登录：用保存的凭据重新登录，成功刷新会话与快照，失败退回未登录。
   *
   * 复验期间置 sessionPending，个人中心等页面据此暂缓发起需要登录的请求，
   * 避免拿尚未验证的会话打空枪。
   */
  private async silentLogin(accountManager: AccountManager, creds: ActiveCredentials): Promise<void> {
    AppStorage.setOrCreate('sessionPending', true);
    try {
      console.info('[Index] 静默登录开始, username=' + creds.username);
      let session = await this.apiService.login(creds.username, creds.password);
      // 回填头像/等级等信息到账号条目，同时刷新会话快照
      await accountManager.recordLogin(creds.username, creds.password, session, true);
      console.info('[Index] 静默登录成功');
    } catch (err) {
      console.warn('[Index] 静默登录失败，回到未登录态:', JSON.stringify(err));
      let msg = (err as Error).message || '';
      let networkIssue = msg.includes('网络') || msg.includes('超时');
      // 网络问题不代表凭据失效：快照留着，联网恢复后下次启动仍能直接亮起
      if (!networkIssue) {
        accountManager.clearSessionSnapshot();
      }
      this.apiService.logout();
      let hint = networkIssue ? '网络异常，已切换为未登录' : '登录已失效，请重新登录';
      try {
        this.getUIContext().getPromptAction().showToast({ message: hint, duration: 2000 });
      } catch (e) {
        console.error('[Index] showToast error:', JSON.stringify(e));
      }
    } finally {
      AppStorage.setOrCreate('sessionPending', false);
    }
  }

  /**
   * 冷启动后台清理：粒度是整部漫画——阅读缓存超期就整本删图，
   * 阅读记录（已读标记、页码、最后阅读章节）保留；手动下载未导出的内容不动。
   */
  private async autoCleanupLibrary(): Promise<void> {
    try {
      let cache = await CacheManager.getInstance();
      let readDays = cache.getReadCacheDays();
      let exportedDays = cache.getExportedDays();
      if (readDays === 0 && exportedDays === 0) {
        return;
      }
      let lib = await ComicLibrary.getInstance();
      let rule: CleanupRule = {
        readCacheDays: readDays,
        exportedDays: exportedDays,
      } as CleanupRule;
      let result = await lib.cleanup(rule);
      if (result.removedChapters > 0) {
        console.info(`[Index] auto cleanup removed ${result.removedChapters} chapters`);
      }
    } catch (err) {
      console.warn('[Index] auto cleanup error:', JSON.stringify(err));
    }
  }

  aboutToDisappear(): void {
    // 丢弃尚未生效的换边 + 停止握持订阅，防泄漏与销毁后误落位
    this.stopCapsuleAnimation();
    if (this.holdDebounceTimer !== -1) {
      clearTimeout(this.holdDebounceTimer);
      this.holdDebounceTimer = -1;
    }
    HoldingHandleUtil.stop();
  }

  /**
   * 智感握姿策略层（全局唯一写入点）：握持状态 → 按钮落位。
   * 左手 → 2（左下），右手/未握持 → 0（右下默认位）；双手捧机最易误触发，保持原位不换边。
   * 写 AppStorage 'gripBtnPos'，消费页面（详情页/阅读页握姿胶囊）经 @StorageLink/@StorageProp
   * 自动响应刷新，换边弹簧动画包在状态赋值外层统一驱动，页面侧零动画代码。
   */
  private handleHoldingStatusChange(status: motion.HoldingHandStatus): void {
    // 每个事件先取消未生效的换边：只有连续 HOLDING_STABLE_MS 保持不变的状态才落位
    if (this.holdDebounceTimer !== -1) {
      clearTimeout(this.holdDebounceTimer);
      this.holdDebounceTimer = -1;
    }
    let target = 0;
    switch (status) {
      case motion.HoldingHandStatus.LEFT_HAND_HELD:
        target = 2;
        break;
      case motion.HoldingHandStatus.BOTH_HANDS_HELD:
        return;
      case motion.HoldingHandStatus.RIGHT_HAND_HELD:
      case motion.HoldingHandStatus.NOT_HELD:
      default:
        target = 0;
        break;
    }
    if (target === (AppStorage.get<number>('gripBtnPos') ?? 0)) {
      return;
    }
    this.holdDebounceTimer = setTimeout(() => {
      this.holdDebounceTimer = -1;
      if (target === (AppStorage.get<number>('gripBtnPos') ?? 0)) {
        return;
      }
      // 握姿换边：短响应 + 低阻尼弹簧，按钮落位带 Q 弹回弹
      this.getUIContext().animateTo({ curve: curves.springMotion(0.4, 0.6) }, () => {
        AppStorage.setOrCreate('gripBtnPos', target);
      });
    }, HOLDING_STABLE_MS);
  }

  /** 官方扭蛋图标旋转动画：500ms 序列 + 1500ms 停顿后重复 */
  private startCapsuleAnimation(): void {
    this.stopCapsuleAnimation();
    this.capsuleStep = 0;
    this.capsuleTimer = setTimeout(() => this.stepCapsuleAnimation(), 1500);
  }

  private stepCapsuleAnimation(): void {
    let angle = this.capsuleAngles[this.capsuleStep];
    this.getUIContext().animateTo({ duration: 100, curve: Curve.EaseInOut }, () => {
      this.capsuleAngle = angle;
    });
    this.capsuleStep++;
    let delay: number = this.capsuleStep >= this.capsuleAngles.length ? 1500 : 100;
    if (this.capsuleStep >= this.capsuleAngles.length) {
      this.capsuleStep = 0;
    }
    this.capsuleTimer = setTimeout(() => this.stepCapsuleAnimation(), delay);
  }

  private stopCapsuleAnimation(): void {
    if (this.capsuleTimer !== -1) {
      clearTimeout(this.capsuleTimer);
      this.capsuleTimer = -1;
    }
  }

  onSearch(): void {
    navPush('SearchPage');
  }

  onToggleRoute(): void {
    let options: ImageSourceOption[] = [];
    for (let source of this.apiService.getImageSources()) {
      options.push({ key: String(source.key), title: source.title } as ImageSourceOption);
    }
    this.routeDialog = new CustomDialogController({
      builder: RouteCenterDialog({
        sources: options,
        selectedSource: this.apiService.getCurrentImageSource(),
        onSelect: (key: string): void => {
          this.apiService.setImageSource(key);
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: false,
      systemMaterial: this.dialogMaterial
    });
    this.routeDialog.open();
  }

  /** 首次启动引导：高亮左上角 logo 并用气泡指向，说明点击进入「防失联」 */
  @Builder
  AboutHintOverlay() {
    Stack() {
      Column()
        .width(108)
        .height(36)
        .border({ width: 2, color: $r('app.color.og') })
        .borderRadius(6)
        .position({ x: 8, y: this.topSafeHeight + 2 })

      Column() {
        Column()
          .width(10)
          .height(10)
          .backgroundColor($r('app.color.og'))
          .rotate({ angle: 45 })
          .margin({ left: 48, bottom: -5 })

        Column({ space: 8 }) {
          Text('点击左上角图标，进入「防失联」页面')
            .fontSize(13)
            .fontColor($r('app.color.on_og'))

          Row({ space: 8 }) {
            Button('我知道了')
              .fontSize(12)
              .fontColor($r('app.color.og'))
              .backgroundColor($r('app.color.on_og'))
              .borderRadius(4)
              .height(28)
              .padding({ left: 12, right: 12 })
              .onClick(() => this.dismissAboutHint())

            Button('不再显示')
              .fontSize(12)
              .fontColor($r('app.color.on_og'))
              .backgroundColor(Color.Transparent)
              .border({ width: 1, color: $r('app.color.on_og') })
              .borderRadius(4)
              .height(28)
              .padding({ left: 12, right: 12 })
              .onClick(() => this.disableAboutHint())
          }
        }
        .padding({
          left: 12,
          right: 12,
          top: 8,
          bottom: 8
        })
        .backgroundColor($r('app.color.og'))
        .borderRadius(8)
      }
      .alignItems(HorizontalAlign.Start)
      .position({ x: 12, y: this.topSafeHeight + 44 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#99000000')
    .zIndex(50)
  }

  @Builder SharedTopBar() {
    Row() {
      Image($r('app.media.new_logo'))
        .width(100)
        .aspectRatio(837 / 263)
        .objectFit(ImageFit.Contain)
        .onClick(() => navPush('AboutPage'))

      Blank()

      Row({ space: 20 }) {
        Image($r('app.media.top_icon_capsule'))
          .width(24)
          .height(24)
          .fillColor($r('app.color.on_og'))
          .rotate({ angle: this.capsuleAngle })
          .onClick(() => ErrorCenter.toast('扭蛋功能未接入'))

        Image($r('app.media.top_icon_flash'))
          .width(24)
          .height(24)
          .fillColor($r('app.color.on_og'))
          .onClick(() => this.onToggleRoute())

        Image($r('app.media.top_icon_calendar'))
          .width(24)
          .height(24)
          .fillColor($r('app.color.on_og'))
          .onClick(() => ErrorCenter.toast('周榜功能未接入'))

        Image($r('app.media.top_icon_search'))
          .width(24)
          .height(24)
          .fillColor($r('app.color.on_og'))
          .onClick(() => this.onSearch())
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 12, right: 12, top: this.topSafeHeight, bottom: 0 })
    .backgroundColor($r('app.color.bbk'))
    .backdropBlur(20)
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Stack() {
      Navigation(this.pathStack) {
      Stack() {
      // ── 全屏 HdsTabs（内容可延伸到顶部栏背后）──
      if (canIUse("SystemCapability.UIDesign.HDSComponent.Core")) {
        HdsTabs({ controller: this.controller, index: this.currentIndex }) {
          // ── 首页 ──
          TabContent() {
            HomeView()
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.house'), $r('app.string.nav_home'), 0))

          // ── 分类 ──
          TabContent() {
            CategoryView()
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.square_grid_2x2'), $r('app.string.nav_categories'), 1))

          // ── 小说 ──
          TabContent() {
            NovelsView()
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.book'), $r('app.string.novel_novel'), 2))

          // ── 讨论区 ──
          TabContent() {
            ForumView()
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.message'), $r('app.string.nav_forum'), 3))

          // ── 个人中心 ──
          TabContent() {
            ProfileView()
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.person'), $r('app.string.nav_member'), 4))
        }
        .id('HdsTabsBottom')
        .barPosition(BarPosition.End)
        .barOverlap(true)
        .barFloatingStyle({
          // 固定 28vp：HdsTabs 悬浮栏自身已含导航条避让，barBottomMargin 不叠加 bottomSafeHeight
          //（叠加会双重抬高，真机实测约定 2026-11-19）
          barBottomMargin: 28,
          // 底部渐变半透明遮罩（HdsTabs 自带 gradientMask）：不配置时默认高度仅 TabBar 高+32vp 偏矮，
          // 显式加高到 140；maskColor 复用主题雾色 overlay_bg（浅色白雾/深色深灰），自动跟随深浅色
          gradientMask: {
            maskColor: $r('app.color.white_90'),
            maskHeight: 140
          },
          systemMaterialEffect: DeviceUtils.isEmulator() ? undefined : {
            materialType: hdsMaterial.MaterialType.IMMERSIVE,
            materialLevel: hdsMaterial.MaterialLevel.EXQUISITE
          }
        })
        .animationDuration(300)
        .scrollable(true)
        .width('100%')
        .height('100%')
        .onChange((index: number) => {
          this.currentIndex = index;
          // 所有二级页统一压入根 Navigation，才能覆盖共享顶栏/底栏
          setActiveNavPathStack(this.pathStack);
          // 列表数据已改为「进程内缓存 + 用户下拉刷新」，切 Tab 不再触发任何刷新
        })
      } else {
        // Fallback for unsupported SystemCapability
      }

    }
    .width('100%')
    .height('100%')
      .backgroundColor($r('app.color.default_bg'))
    }
    .title({
      builder: this.SharedTopBar.bind(this),
      height: 40 + this.topSafeHeight
    } as NavigationCustomTitle)
      .titleMode(NavigationTitleMode.Mini)
      .hideBackButton(true)
      .mode(NavigationMode.Stack)

      if (this.homeLatestPageLoading) {
        Column() {
          LoadingDialog()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
        .zIndex(40)
      }

      if (this.showAboutHint) {
        this.AboutHintOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }

  private dismissAboutHint(): void {
    this.showAboutHint = false;
  }

  @Builder
  TabBarBuilder(icon: Resource, label: ResourceStr, index: number) {
    Column() {
      SymbolGlyph(icon)
        .fontSize(24)
        .fontColor([this.currentIndex === index ? $r('app.color.og') : $r('app.color.gy')])
      Text(label)
        .fontSize(13)
        .fontColor(this.currentIndex === index ? $r('app.color.og') : $r('app.color.gy'))
    }
    .padding({ top: 6, bottom: 8 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  private disableAboutHint(): void {
    this.showAboutHint = false;
    this.cacheManager?.markAboutHintSeen();
  }

  /** 系统返回：二级页交给 Navigation；根页非首页先切回首页，首页再按弹出退出确认 */
  onBackPress(): boolean {
    if (this.pathStack.size() > 0) {
      return false;
    }
    if (this.currentIndex !== 0) {
      // 必须走 changeIndex 才有切换动画；currentIndex 由 HdsTabs.onChange 回填
      this.controller.changeIndex(0);
      return true;
    }
    this.getUIContext()
      .getPromptAction()
      .showDialog({
        title: '退出应用',
        message: '确定要退出 JMComic 吗？',
        buttons: [
          { text: '取消', color: '#999999' },
          { text: '退出', color: $r('app.color.og') }
        ]
      })
      .then((result) => {
        if (result.index === 1) {
          (getContext() as common.UIAbilityContext).terminateSelf();
        }
      })
      .catch((err: Error) => {
        console.error('[Index] show exit dialog error: ' + JSON.stringify(err));
      });
    return true;
  }
}

/** 屏幕居中的线路选择弹窗：线路1–4，对齐官方弹窗形态 */
@CustomDialog
struct RouteCenterDialog {
  controller?: CustomDialogController;
  sources: ImageSourceOption[] = [];
  selectedSource: string = '';
  onSelect: (key: string) => void = () => {
  };

  build() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Text('切换图源，加速你的体验')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.fg'))
          .width('100%')
          .textAlign(TextAlign.Center)

        Row() {
          Blank()
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(18)
            .fontColor([$r('app.color.lgy')])
            .onClick(() => this.controller?.close())
        }
        .width('100%')
      }
      .width('100%')
      .height(44)

      Grid() {
        ForEach(this.sources, (item: ImageSourceOption) => {
          GridItem() {
            Column() {
              Text(item.title)
                .fontSize(13)
                .fontWeight(item.key === this.selectedSource ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(item.key === this.selectedSource
                  ? $r('app.color.on_og') : $r('app.color.fg'))
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          }
          .height(44)
          .backgroundColor(item.key === this.selectedSource
            ? $r('app.color.og') : '#33FFFFFF')
          .border({ width: 1, color: $r('app.color.og') })
          .borderRadius(8)
          .onClick(() => {
            this.onSelect(item.key);
            this.controller?.close();
          })
        }, (item: ImageSourceOption) => item.key)
      }
      .columnsTemplate('1fr 1fr 1fr 1fr')
      .columnsGap(6)
      .rowsGap(8)
      .height(44)
      .width('100%')
      .margin({ top: 14 })

        Button('我现在觉得我很快了', { type: ButtonType.Normal })
          .fontSize(14)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.og'))
          .border({ width: 2, color: $r('app.color.og') })
          .borderRadius(18)
          .padding({ left: 24, right: 24 })
          .height(40)
          .margin({ top: 16 })
          .onClick(() => this.controller?.close())
    }
    .width('90%')
    .height('auto')
    .padding(20)
    .backgroundColor(Color.Transparent)
  }
}
