import { ApiService } from '../network/ApiService';
import { UserSession } from '../models/Album';
import { AccountManager } from '../common/AccountManager';
import { navPop } from '../common/NavHelper';

/**
 * 登录页面
 * 支持用户名+密码登录，自动保存凭据
 */
@Component
struct LoginPage {
  @State username: string = '';
  @State password: string = '';
  @State isLoading: boolean = false;
  @State errorMsg: string = '';
  @State savePassword: boolean = true;
  @State autoLogin: boolean = true;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  private apiService: ApiService = ApiService.getInstance();

  async aboutToAppear(): Promise<void> {
    // 加载已保存的登录凭据
    await this.loadSavedCredentials();
  }

  aboutToDisappear(): void {
    // 不要销毁单例，让其他组件继续使用
    // ApiService.destroyInstance();
  }

  async loadSavedCredentials(): Promise<void> {
    try {
      // 预填活跃账号的凭据（多账号管理器持久化数据）
      let accountManager = AccountManager.getInstance();
      await accountManager.init();
      this.autoLogin = accountManager.isAutoLoginEnabled();
      let active = accountManager.getActiveAccount();
      if (active) {
        this.username = active.username;
        this.password = active.password;
        this.savePassword = !!active.password;
        // 没存密码就没有可供自动登录的凭据，开关跟着关
        if (!this.savePassword) {
          this.autoLogin = false;
        }
      }
    } catch (err) {
      // preferences not available, use defaults
    }
  }

  async saveCredentials(session: UserSession): Promise<void> {
    try {
      // 登记到多账号列表并置为活跃账号（凭据明文存储，与既有行为一致）
      await AccountManager.getInstance()
        .recordLogin(this.username.trim(), this.password, session, this.savePassword);
    } catch (err) {
      console.error('saveCredentials error:', JSON.stringify(err));
    }
  }

  async onLogin(): Promise<void> {
    if (!this.username.trim()) {
      this.errorMsg = '请输入用户名';
      return;
    }
    if (!this.password.trim()) {
      this.errorMsg = '请输入密码';
      return;
    }

    this.isLoading = true;
    this.errorMsg = '';

    try {
      let session = await this.apiService.login(this.username.trim(), this.password);

      // 保存凭据（登记进多账号列表）
      await this.saveCredentials(session);

      // 登录成功，立即返回上一页（Index页面的个人中心会显示用户信息）
      console.info('[LoginPage] 登录成功');
      console.info('[LoginPage] session.uid=' + session.uid + ', username=' + session.username);
      console.info('[LoginPage] session.isLoggedIn=' + session.isLoggedIn);
      console.info('[LoginPage] apiService.isLoggedIn()=' + this.apiService.isLoggedIn());
      navPop();
    } catch (err) {
      // err 可能是 Error、字符串或 undefined（依赖抛出方），统一取消息避免二次抛错
      let msg = err instanceof Error && err.message ? err.message : `${err ?? ''}`;
      if (msg.includes('账号或密码错误')) {
        this.errorMsg = '账号或密码错误，请检查后重试';
      } else if (msg.includes('网络连接超时')) {
        this.errorMsg = '网络连接超时，请检查网络后重试';
      } else {
        this.errorMsg = msg || '登录失败，请稍后重试';
      }
    } finally {
      this.isLoading = false;
    }
  }

  /**
   * 两个开关是联动的：自动登录要靠保存的密码，所以
   * 开自动登录 → 连带打开记住密码；关记住密码 → 连带关掉自动登录。
   */
  private toggleSavePassword(): void {
    this.savePassword = !this.savePassword;
    if (!this.savePassword) {
      this.applyAutoLogin(false);
    }
  }

  private toggleAutoLogin(): void {
    this.applyAutoLogin(!this.autoLogin);
  }

  /** 立即落库：用户可能只切换开关、不点登录就返回 */
  private applyAutoLogin(enabled: boolean): void {
    this.autoLogin = enabled;
    if (enabled) {
      this.savePassword = true;
    }
    AccountManager.getInstance().setAutoLoginEnabled(enabled);
  }

  onBack(): void {
    navPop();
  }

  build() {
    NavDestination() {
    Column() {
      // ── 顶部标题栏 ──
      Row() {
        Button({ type: ButtonType.Normal }) {
          Text('←')
            .fontSize(20)
            .fontColor($r('app.color.text_primary'))
        }
        .backgroundColor(Color.Transparent)
        .width(40)
        .height(40)
        .onClick(() => this.onBack())

        Text('账号')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)

        // 占位保持平衡
        Row().width(40).height(40)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topSafeHeight + 4, bottom: 4 })
      .backgroundColor($r('app.color.bg_card'))

      Divider().height(1).color($r('app.color.divider'))

      // ── 登录表单 ──
      Column() {
        // Logo / 标题
        Text('JMComic')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.brand'))
          .margin({ top: 40, bottom: 8 })

        Text('登录以使用完整功能')
          .fontSize(14)
          .fontColor($r('app.color.text_tertiary'))
          .margin({ bottom: 32 })

        // 用户名输入
        TextInput({ placeholder: '用户名/邮箱', text: this.username })
          .width('85%')
          .height(48)
          .fontSize(15)
          .backgroundColor($r('app.color.bg_page'))
          .borderRadius(10)
          .padding({ left: 16, right: 16 })
          .onChange((value: string) => this.username = value)

        // 密码输入
        TextInput({ placeholder: '密码', text: this.password })
          .width('85%')
          .height(48)
          .fontSize(15)
          .backgroundColor($r('app.color.bg_page'))
          .borderRadius(10)
          .padding({ left: 16, right: 16 })
          .type(InputType.Password)
          .onChange((value: string) => this.password = value)
          .margin({ top: 12 })

        // 记住密码（整行可点：点击行内任意处切换开关；Toggle 纯状态展示并禁其自身命中
        // ——实测 Toggle 会吞掉点击不冒泡到行 onClick，直接点开关只翻视觉不写状态）
        Row() {
          Toggle({ type: ToggleType.Switch, isOn: this.savePassword })
            .selectedColor($r('app.color.brand'))
            .hitTestBehavior(HitTestMode.None)

          Text('记住密码')
            .fontSize(13)
            .fontColor($r('app.color.text_tertiary'))
            .margin({ left: 8 })
        }
        .width('85%')
        .margin({ top: 12 })
        .justifyContent(FlexAlign.Start)
        .padding({ top: 8, bottom: 8 })
        .onClick(() => this.toggleSavePassword())

        // 自动登录：下次冷启动直接用保存的凭据登录（关闭记住密码会连带关掉）
        Row() {
          Toggle({ type: ToggleType.Switch, isOn: this.autoLogin })
            .selectedColor($r('app.color.brand'))
            .hitTestBehavior(HitTestMode.None)

          Text('自动登录')
            .fontSize(13)
            .fontColor($r('app.color.text_tertiary'))
            .margin({ left: 8 })
        }
        .width('85%')
        .justifyContent(FlexAlign.Start)
        .padding({ top: 8, bottom: 8 })
        .onClick(() => this.toggleAutoLogin())

        // 错误消息
        if (this.errorMsg) {
          Text(this.errorMsg)
            .fontSize(13)
            .fontColor($r('app.color.brand'))
            .margin({ top: 12 })
        }

        // 登录按钮
        Button({ type: ButtonType.Normal }) {
          if (this.isLoading) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color($r('app.color.text_on_accent'))
          } else {
            Text('登  录')
              .fontSize(16)
              .fontColor($r('app.color.text_on_accent'))
          }
        }
        .width('85%')
        .height(48)
        .backgroundColor(this.isLoading ? $r('app.color.brand_disabled') : $r('app.color.brand'))
        .borderRadius(24)
        .margin({ top: 24 })
        .onClick(() => this.onLogin())
        .enabled(!this.isLoading)
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_card'))
    }
    .hideTitleBar(true)
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function LoginPageBuilder() {
  LoginPage();
}
