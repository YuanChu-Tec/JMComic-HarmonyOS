import { display, uiMaterial, curves } from '@kit.ArkUI';
import { motion } from '@kit.MultimodalAwarenessKit';
import { HoldingHandleUtil } from '../utils/HoldingHandleUtil';
import { getLightMaterial, HAIRLINE_BORDER } from '../utils/UiEffects';
import { ErrorCenter } from '../common/ErrorCenter';
import {
  FavoriteFolderDialog,
  FavoriteFolderManageDialog,
  loadLatestFavoriteFolders,
  normalizeFavoriteFolders
} from '../components/FavoriteFolderDialog';
import { HttpClient } from '../network/HttpClient';
import { ApiService } from '../network/ApiService';
import {
  AlbumViewModel, JmAlbumInfo, albumToJmAlbumInfo, respToJmAlbumInfo
} from '../models/Album';
import { parseCommentRaw } from '../models/ComicAlbum';
import {
  CommentPageData, CommentInfoRaw, FavoriteFolderItem
} from '../models/dto/ApiDto';
import { CacheManager } from '../services/CacheManager';
import { DataRepository, DataPolicy } from '../repository/DataRepository';
import { HomeFeedSnapshot } from '../repository/HomeFeedProvider';
import { MoreFeedSnapshot } from '../repository/FeedUtil';
import {
  CommentPageProvider, CommentPageSnapshot, FORUM_OWNER_ID
} from '../repository/CommentPageProvider';
import {
  CATEGORY_ALL, CATEGORY_DOUJIN, CATEGORY_SINGLE, CATEGORY_SHORT,
  CATEGORY_ANOTHER, CATEGORY_HANMAN, CATEGORY_MEIMAN,
  CATEGORY_DOUJIN_COSPLAY, CATEGORY_3D, CATEGORY_ENGLISH_SITE,
  CATEGORY_NAME_MAP, ORDER_BY_LATEST, ORDER_MONTH_RANKING,
  ORDER_WEEK_RANKING, ORDER_DAY_RANKING, ORDER_BY_LIKE,
  ORDER_NAME_MAP, PAGE_SIZE_FAVORITE,
  MORE_FEED_PREFIX, SECTION_SOURCE_LATEST, SECTION_SOURCE_PROMOTE,
} from '../common/Constants';
import { HdsTabs, HdsTabsController, hdsMaterial } from '@kit.UIDesignKit';
import { CommentItemComponent } from '../components/CommentItem';
import { DeviceUtils } from 'common';
import { AccountManager, ActiveCredentials } from '../services/AccountManager';
import { ComicLibrary, CleanupRule } from '../services/ComicLibrary';
import { ComicAlbum, CommentInfo, COMMENT_MODE_ALL, COMMENT_MODE_MANHUA, COMMENT_MODE_CHAT,
  COMMENT_MODE_NAME_MAP } from '../models/ComicAlbum';
import { FEED_HOME_LATEST, FEED_HOME_PROMOTE } from '../models/AlbumFeed';
import { AlbumDao } from '../storage/AlbumDao';
import { JmAlbumCard } from '../components/JmAlbumCard';
import { navPush, setActiveNavPathStack } from '../common/NavHelper';
import { AlbumDetailParams, SectionMoreParams } from '../common/RouteParams';
import { ProfilePage } from './ProfilePage';
import { HomePage } from './HomePage';
import { CategoryPage } from './CategoryPage';
import { ForumPage } from './ForumPage';

interface OrderItem {
  key: string;
  label: string;
}

interface ForumModeItem {
  key: string;
  label: string;
}

/** 智感握姿防抖：只有连续保持 500ms 的握持状态才触发按钮换边（参考项目同值） */
const HOLDING_STABLE_MS = 500;

// 主入口 — HdsTabs 悬浮页签
// ═══════════════════════════════════════════
@Entry
@Component
struct Index {
  @State currentIndex: number = 0;
  @State showRouteSheet: boolean = false;
  @State apiDomains: string[] = [];
  @State imageDomains: string[] = [];
  @State selectedApiIndex: number = -1;
  @State selectedImageIndex: number = -1;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  // Navigation 根容器导航栈：唯一实例，经 AppStorage 供全部页面/组件使用（NavHelper）
  private pathStack: NavPathStack = new NavPathStack();
  private homeStack: NavPathStack = new NavPathStack();
  private categoryStack: NavPathStack = new NavPathStack();
  private forumStack: NavPathStack = new NavPathStack();
  private profileStack: NavPathStack = new NavPathStack();
  private controller: HdsTabsController = new HdsTabsController();
  private apiService: ApiService = ApiService.getInstance();
  // 沉浸光感材质（API 26，三重门控）：官方约束其仅在标题栏/底部 TabBar 生效，内容区不生效
  // （UiEffects 内有说明）。此处保留挂载是「支持即启用」的口径；顶栏图标钮的可视化边缘
  // 由玻璃底 + 发丝描边承担，材质不生效时不会退化为裸图标
  private lightMaterial: uiMaterial.ImmersiveMaterial | undefined = getLightMaterial();
  // 待生效的握姿换边定时器（-1 表示无）
  private holdDebounceTimer: number = -1;

  async aboutToAppear(): Promise<void> {
    // 注册全局导航栈（须早于任何子组件的跳转调用）
    AppStorage.setOrCreate('navPathStack', this.pathStack);
    setActiveNavPathStack(this.homeStack);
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
      this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
        AppStorage.setOrCreate('gripBtnPos', target);
      });
    }, HOLDING_STABLE_MS);
  }

  onSearch(): void {
    navPush('SearchPage');
  }

  onToggleRoute(): void {
    let dm = this.apiService.getDomainManager();
    this.apiDomains = dm.getApiDomains();
    this.imageDomains = dm.getImageDomains();
    this.selectedApiIndex = dm.getSelectedApiIndex();
    this.selectedImageIndex = dm.getSelectedImageIndex();
    this.showRouteSheet = true;
  }

  onApiRouteSelect(index: number): void {
    this.apiService.getDomainManager().setApiIndex(index);
    this.selectedApiIndex = index;
  }

  onImageRouteSelect(index: number): void {
    this.apiService.getDomainManager().setImageIndex(index);
    this.selectedImageIndex = index;
  }

  /** 线路选择半模态（bindSheet 标准件）：双组(API/图片)×(自动+N线路)+URL 副文本 */
  @Builder
  RouteSheetBuilder() {
    Column() {
      Text('选择 API / 图片线路')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
        .margin({ bottom: 4 })

      Row({ space: 16 }) {
        Column() {
          Text('API')
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .margin({ bottom: 4 })
          // 自动线路：index 约定 -1
          this.RouteOption(0, -1, '自动', '', (): void => {
            this.onApiRouteSelect(-1);
            this.showRouteSheet = false;
          })
          ForEach(this.apiDomains, (route: string, index: number) => {
            this.RouteOption(0, index, '线路' + (index + 1).toString(), route, (): void => {
              this.onApiRouteSelect(index);
              this.showRouteSheet = false;
            })
          }, (route: string) => route)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Column() {
          Text('图片')
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .margin({ bottom: 4 })
          this.RouteOption(1, -1, '自动', '', (): void => {
            this.onImageRouteSelect(-1);
            this.showRouteSheet = false;
          })
          ForEach(this.imageDomains, (route: string, index: number) => {
            this.RouteOption(1, index, '线路' + (index + 1).toString(), route, (): void => {
              this.onImageRouteSelect(index);
              this.showRouteSheet = false;
            })
          }, (route: string) => route)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: this.bottomSafeHeight + 16 })
  }

  /**
   * 单条线路选项行：整行 40vp 点击带 + 选中态 + URL 副文本。
   * 选中态在 builder 体内直读状态（踩坑记录 §95：参数求值阶段读状态＝零刷新依赖）；
   * 自动线路 index 约定 -1。
   */
  @Builder
  RouteOption(group: number, index: number, label: string, url: string, onSelect: () => void) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontWeight((group === 0 ? this.selectedApiIndex : this.selectedImageIndex) === index
          ? FontWeight.Bold : FontWeight.Normal)
        .fontColor((group === 0 ? this.selectedApiIndex : this.selectedImageIndex) === index
          ? $r('app.color.brand') : $r('app.color.text_primary'))
      if ((group === 0 ? this.selectedApiIndex : this.selectedImageIndex) === index) {
        Text(' ✓')
          .fontSize(14)
          .fontColor($r('app.color.brand'))
      }
      Blank()
      if (url !== '') {
        Text(url)
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
          .constraintSize({ maxWidth: 140 })
      }
    }
    .width('100%')
    .height(40)
    .onClick(onSelect)
  }

  @Builder TabBarBuilder(icon: Resource, label: string, index: number) {
    Column() {
      SymbolGlyph(icon)
        .fontSize(24)
        .fontColor([this.currentIndex === index ? $r('app.color.tab_active') : $r('app.color.tab_inactive')])
      Text(label)
        .fontSize(10)
        .fontColor(this.currentIndex === index ? $r('app.color.tab_active') : $r('app.color.tab_inactive'))
    }
    .padding({ top: 8, bottom: 4 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Navigation(this.pathStack) {
      Stack() {
      // ── 全屏 HdsTabs（内容可延伸到顶部栏背后）──
      if (canIUse("SystemCapability.UIDesign.HDSComponent.Core")) {
        HdsTabs({ controller: this.controller, index: this.currentIndex }) {
          // ── 首页 ──
          TabContent() {
            HomePage({ pathStack: this.homeStack })
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.house'), '首页', 0))

          // ── 分类 ──
          TabContent() {
            CategoryPage({ pathStack: this.categoryStack })
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.square_grid_2x2'), '分类', 1))

          // ── 讨论区 ──
          TabContent() {
            ForumPage({ pathStack: this.forumStack })
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.message'), '讨论区', 2))

          // ── 个人中心 ──
          TabContent() {
            ProfilePage({ pathStack: this.profileStack })
          }
          .tabBar(this.TabBarBuilder($r('sys.symbol.person'), '个人中心', 3))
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
            maskColor: $r('app.color.overlay_bg'),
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
          if (index === 0) {
            setActiveNavPathStack(this.homeStack);
          } else if (index === 1) {
            setActiveNavPathStack(this.categoryStack);
          } else if (index === 2) {
            setActiveNavPathStack(this.forumStack);
          } else {
            setActiveNavPathStack(this.profileStack);
          }
          // 切页时让常驻列表页按 TTL 重判一次；未过期列表内部会直接返回，不发请求
          let tick: number = AppStorage.get<number>('feedRefreshTick') ?? 0;
          AppStorage.setOrCreate('feedRefreshTick', tick + 1);
        })
      } else {
        // Fallback for unsupported SystemCapability
      }

      // ── 沉浸式顶部栏（浮层 + 毛玻璃） ──
      Row() {
        Text('JMComic')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))

        Button({ type: ButtonType.Normal }) {
          Text('防失联')
            .fontSize(13)
            .fontColor($r('app.color.brand'))
        }
        .backgroundColor($r('app.color.brand_bg'))
        .borderRadius(14)
        .height(32)
        .padding({ left: 10, right: 10 })
        .margin({ left: 8 })
        .onClick(() => navPush('AboutPage'))

        Blank()

        // 线路：40vp 圆形图标钮（纯 symbol，无文字）。玻璃底 + 发丝描边保证可视化边缘：
        // 官方约束沉浸光感材质仅在标题栏/TabBar 生效，内容区曾因材质不生效+透明底退化为裸图标
        Stack() {
          SymbolGlyph($r('sys.symbol.link'))
            .fontSize(22)
            .fontColor([$r('app.color.text_primary')])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor($r('app.color.overlay_bg'))
        .border(HAIRLINE_BORDER)
        .systemMaterial(this.lightMaterial)
        .margin({ right: 8 })
        .onClick(() => this.onToggleRoute())
        .bindSheet(this.showRouteSheet!!, this.RouteSheetBuilder(), {
          height: SheetSize.FIT_CONTENT,
          dragBar: false,
          showClose: true,
          preferType: SheetType.BOTTOM
        })

        // 搜索：40vp 圆形图标钮（同上，玻璃边缘 + 光感材质挂载）
        Stack() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(22)
            .fontColor([$r('app.color.text_primary')])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor($r('app.color.overlay_bg'))
        .border(HAIRLINE_BORDER)
        .systemMaterial(this.lightMaterial)
        .onClick(() => this.onSearch())
      }
      .position({ x: 0, y: 0 })
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topSafeHeight + 16, bottom: 4 })
      .backgroundColor($r('app.color.header_bg'))
      .backdropBlur(20)
      .zIndex(10)

    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_page'))
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
  }
}
