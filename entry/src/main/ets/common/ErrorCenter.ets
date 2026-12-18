import { UIContext } from '@kit.ArkUI';
import { AppError } from './AppError';
import { getNavPathStack, navPush } from './NavHelper';

/**
 * 报错总站：统一错误分类、用户文案、技术日志与 Toast 去重。
 *
 * 设计边界：
 * - 一次性动作失败 → report() 弹全局 Toast（相同错误文案短期去重）
 * - 内容加载失败 → 页面用 describe() 取文案，自行渲染内联错误与重试按钮
 * - 列表项失败（如下载任务）→ 保留任务自身 errorMsg，不弹全局 Toast
 * - 表单校验（请输入用户名等）→ 留在页面内联处理
 */
export class ErrorCenter {
  private static readonly DEDUPE_MS: number = 1500;
  private static readonly LOGIN_REDIRECT_MS: number = 3000;
  private static lastErrorMessage: string = '';
  private static lastErrorAt: number = 0;
  private static lastLoginRedirectAt: number = 0;
  private static loginDialogVisible: boolean = false;

  /**
   * 把任意错误归一成 AppError。
   * 文案分类参考 Qt 端 Status/Str 与 Java ResponseException 的判定维度。
   */
  static describe(error: Error | AppError | string, fallback: string = '操作失败，请重试'): AppError {
    if (error instanceof AppError) {
      return error;
    }
    let raw: string = typeof error === 'string' ? error : (error.message || '');
    let lower: string = raw.toLowerCase();

    // 会话失效与账号密码错误必须分开：前者要引导重新登录，后者只提示改密码
    if (lower.includes('auth_expired') || raw.includes('登录状态已失效') || raw.includes('请先登录')
      || raw.includes('請先登入') || lower.includes('unauthorized')) {
      return new AppError('AUTH_EXPIRED', '登录状态已失效，请重新登录', raw, false);
    }
    if (raw.includes('账号或密码错误') || raw.includes('用户名密码错误')
      || raw.includes('无效的用户名') || raw.includes('用户名和/或密码')) {
      return new AppError('AUTH_INVALID_CREDENTIALS', '账号或密码错误，请检查后重试', raw, false);
    }
    if (lower.includes('http 401')) {
      return new AppError('AUTH_EXPIRED', '登录状态已失效，请重新登录', raw, false);
    }
    if (lower.includes('http 403')) {
      return new AppError('FORBIDDEN', '访问被拒绝，请稍后重试', raw, false);
    }
    if (lower.includes('http 404') || lower.includes('not found')) {
      return new AppError('NOT_FOUND', '内容不存在或已下架', raw, false);
    }
    if (lower.includes('http 429') || raw.includes('请求过于频繁')) {
      return new AppError('TOO_MANY_REQUESTS', '请求过于频繁，请稍后再试', raw, true);
    }
    if (lower.includes('http 5') || raw.includes('服务器繁忙')) {
      return new AppError('SERVER_BUSY', '服务器繁忙，请稍后重试', raw, true);
    }
    if (lower.includes('timeout') || lower.includes('timed out') || raw.includes('超时')) {
      return new AppError('NETWORK_TIMEOUT', '网络连接超时，请检查网络后重试', raw, true);
    }
    if (lower.includes('dns') || lower.includes('enotfound') || lower.includes('no address associated')) {
      return new AppError('NETWORK_DNS', '域名解析失败，请检查网络后重试', raw, true);
    }
    if (lower.includes('ssl') || lower.includes('certificate')) {
      return new AppError('NETWORK_SSL', '安全连接失败，请检查系统时间或网络', raw, true);
    }
    if (lower.includes('failed to connect') || lower.includes('connection refused')
      || lower.includes('econnrefused') || lower.includes('network is unreachable')) {
      return new AppError('NETWORK_CONNECT', '网络连接失败，请检查网络后重试', raw, true);
    }
    if (raw.includes('网络') || lower.includes('network')) {
      return new AppError('NETWORK_ERROR', '网络异常，请检查网络后重试', raw, true);
    }
    if (lower.includes('syntaxerror') || lower.includes('unexpected token') || lower.includes('parse')) {
      return new AppError('PARSE_ERROR', '数据解析失败，请稍后重试', raw, false);
    }
    if (lower.includes('permission') || raw.includes('权限')) {
      return new AppError('PERMISSION_DENIED', '权限不足，请在系统设置中开启相关权限', raw, false);
    }
    if (raw.includes('14800032') || lower.includes('rdb')) {
      return new AppError('DB_CONSTRAINT', '本地数据操作失败，请稍后重试', raw, false);
    }
    // 只透传服务端的中文 msg；英文/JS 异常一律用兜底文案，避免技术细节外泄
    if (raw.length > 0 && raw.length <= 80 && ErrorCenter.containsChinese(raw)) {
      return new AppError('SERVER_MESSAGE', raw, raw, false);
    }
    return new AppError('UNKNOWN', fallback, raw, false);
  }

  /**
   * 展示一次性动作错误：记技术日志 + 弹 Toast（相同错误文案会在去重窗口内合并）。
   */
  static report(error: Error | AppError | string, fallback: string = '操作失败，请重试',
    duration: number = 2000): AppError {
    let appError = ErrorCenter.describe(error, fallback);
    console.error(`[ErrorCenter] ${appError.code}: ${appError.technicalMessage}`);
    if (appError.code === 'AUTH_EXPIRED') {
      // 不直接跳转：先让用户选择“重新登录”或“知道了”
      ErrorCenter.showLoginDialog('登录状态已失效', appError.userMessage);
    } else {
      ErrorCenter.toast(appError.userMessage, duration, true);
    }
    return appError;
  }

  /**
   * 未登录动作的统一入口：弹“请先登录”确认框，用户点“重新登录”才跳转。
   */
  static promptLogin(message: string = '请先登录'): void {
    ErrorCenter.showLoginDialog('请先登录', message);
  }

  /** 登录确认弹窗；同一时间只保留一个，已在登录页时不再弹出 */
  private static async showLoginDialog(title: string, message: string): Promise<void> {
    if (ErrorCenter.loginDialogVisible) return;
    let stack = getNavPathStack();
    if (stack !== null) {
      let names = stack.getAllPathName();
      if (names.length > 0 && names[names.length - 1] === 'LoginPage') {
        return;
      }
    }
    let uiContext = AppStorage.get<UIContext>('globalUIContext') ?? null;
    if (uiContext === null) {
      ErrorCenter.toast(message);
      return;
    }
    ErrorCenter.loginDialogVisible = true;
    try {
      let result = await uiContext.getPromptAction().showDialog({
        title: title,
        message: message,
        buttons: [
          { text: '知道了', color: '#999999' },
          { text: '重新登录', color: '#FF5A5F' }
        ]
      });
      if (result.index === 1) {
        ErrorCenter.goLogin();
      }
    } catch (err) {
      // 返回键/遮罩关闭弹窗时不再打扰，只保留日志
      console.warn('[ErrorCenter] 登录提示弹窗取消或失败:', JSON.stringify(err));
    } finally {
      ErrorCenter.loginDialogVisible = false;
    }
  }

  static goLogin(): void {
    let stack = getNavPathStack();
    if (stack === null) return;
    let names = stack.getAllPathName();
    if (names.length > 0 && names[names.length - 1] === 'LoginPage') {
      return;
    }
    let now = Date.now();
    if (now - ErrorCenter.lastLoginRedirectAt < ErrorCenter.LOGIN_REDIRECT_MS) {
      return;
    }
    ErrorCenter.lastLoginRedirectAt = now;
    navPush('LoginPage');
  }

  /** 只记日志、不打扰用户（内容加载失败等由页面内联展示的场景） */
  static reportSilent(error: Error | AppError | string, fallback: string = '操作失败，请重试'): AppError {
    let appError = ErrorCenter.describe(error, fallback);
    console.error(`[ErrorCenter] ${appError.code}: ${appError.technicalMessage}`);
    return appError;
  }

  /**
   * 直接弹统一 Toast。
   * @param dedupe 仅错误提示传 true；成功提示保持原样，避免连续操作被合并
   */
  static toast(message: string, duration: number = 2000, dedupe: boolean = false): void {
    if (!message) return;
    if (dedupe) {
      let now = Date.now();
      if (message === ErrorCenter.lastErrorMessage && now - ErrorCenter.lastErrorAt < ErrorCenter.DEDUPE_MS) {
        return;
      }
      ErrorCenter.lastErrorMessage = message;
      ErrorCenter.lastErrorAt = now;
    }

    let uiContext = AppStorage.get<UIContext>('globalUIContext') ?? null;
    if (uiContext === null) {
      console.warn(`[ErrorCenter] UIContext 未就绪，Toast 丢弃: ${message}`);
      return;
    }
    try {
      uiContext.getPromptAction().showToast({ message: message, duration: duration });
    } catch (err) {
      console.warn(`[ErrorCenter] Toast 失败: ${JSON.stringify(err)}`);
    }
  }

  /** 判断文案是否包含中文，避免把英文技术异常直接展示给用户 */
  private static containsChinese(text: string): boolean {
    for (let i = 0; i < text.length; i++) {
      let code = text.charCodeAt(i);
      if (code >= 0x4E00 && code <= 0x9FFF) {
        return true;
      }
    }
    return false;
  }
}
