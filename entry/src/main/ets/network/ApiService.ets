import { HttpClient } from './HttpClient';
import { DomainManager } from './DomainManager';
import { CryptoUtils } from '../common/CryptoUtils';
import { ComicLibrary } from '../services/ComicLibrary';
import { CacheManager } from '../services/CacheManager';
import { AppError } from '../common/AppError';
import { APP_TOKEN_SECRET, DOMAIN_API_LIST, DOMAIN_IMAGE_LIST, PROT, } from '../common/Constants';
import {
  AppSettingData,
  CommentPageData,
  FavoriteActionResult,
  FavoritePageData,
  JmAlbumDetail,
  JmApiResponse,
  JmImageInfo,
  JmImageSource,
  JmPromoteSection,
  JmUserData,
  PictureData,
  PromoteListData,
  RespJmAlbumInfo,
  SearchResultData,
  SendCommentData,
  WatchListData,
} from '../models/dto/ApiDto';
import { FavoriteFolderType, UserSession } from '../models/Album';

/**
 * 官方 App 2.1.15 API 路径表。
 *
 * 来源：JMComic3v2.1.15 APK 的 assets/public/static/js/main.e24b45fb.js
 * 官方模块 91142（API 配置对象）；路径均为相对 API 域名的路径。
 * 本文件集中保存，避免业务层各自硬编码。
 */
export type OfficialApiResponse = JmApiResponse<Record<string, Object>>;

export const API_APP_SETTING: string = '/setting';
export const API_ADVERTISE_ALL: string = '/ad_content_all';
export const API_ADVERTISE_CONTENT_COVER: string = '/advertise_all';
export const API_NOVEL_LIST: string = '/novels';
export const API_NOVEL_DETAIL: string = '/novel';
export const API_NOVEL_CHAPTERS: string = '/novelchapters';
export const API_NOVEL_SEARCH: string = '/search_novels';
export const API_NOVEL_LIKE: string = '/like';
export const API_NOVEL_COMMENT: string = '/comment';
export const API_NOVEL_FAVORITES: string = '/novel_favorites';
export const API_EDIT_NOVEL_FAVORITES: string = '/novel_favorites_folder';
export const API_NOVEL_COIN_BUY: string = '/coin_buy_nc';
export const API_COMIC_SEARCH: string = '/search';
export const API_COMIC_HOT_TAGS: string = '/hot_tags';
export const API_COMIC_RANDOM_RECOMMEND: string = '/random_recommend';
export const API_COMIC_PROMOTE: string = '/promote';
export const API_COMIC_LATEST: string = '/latest';
export const API_COMIC_PROMOTE_LIST: string = '/promote_list';
export const API_COMIC_SER_MORE_LIST: string = '/serialization';
export const API_COMIC_CHAPTER: string = '/chapter';
export const API_COMIC_DETAIL: string = '/album';
export const API_COMIC_READ: string = '/comic_read';
export const API_MEMBER_LOGIN: string = '/login';
export const API_MEMBER_LOOUT: string = '/logout';
export const API_MEMBER_REGISTER: string = '/register';
export const API_MEMBER_REGISTER_CONFIRM: string = '/confirm';
export const API_MEMBER_FORGOT: string = '/forgot';
export const API_CATEGORIES_LIST: string = '/categories';
export const API_CATEGORIES_FILTER_LIST: string = '/categories/filter';
export const API_FORUM_LIST: string = '/forum';
export const API_COMMENT_SEND: string = '/comment';
export const API_COMMENT_VOTE: string = '/comment_vote';
export const API_COMMENT_DETELE: string = '/comment_delete';
export const API_CHECK_RECOMMEND_BN: string = '/check_recommend_book';
export const API_FAVORITE_LIST: string = '/favorite';
export const API_LIKE_DATA: string = '/like';
export const API_HISTORY_LIST: string = '/watch_list';
export const API_GAMES_LIST: string = '/allgames';
export const API_VIDEOS_LIST: string = '/videos';
export const API_VIDEOS_FILTER: string = '/videos/filter';
export const API_LATEST_HANIME: string = '/latest_hanime';
export const API_VIDEO_INFO: string = '/video';
export const API_BAITU_CREATE_TOKEN: string = '/baitu-create-token';
export const API_BLOGS_LIST: string = '/blogs';
export const API_BLOG_INFO: string = '/blog';
export const API_GAME_INFO: string = '/game';
export const API_FAVORITE_FOLDER: string = '/favorite_folder';
export const API_TASKS_LIST: string = '/tasks';
export const API_TASKS_BUY_LIST: string = '/coin';
export const API_ERROR_LOG: string = '/error_log';
export const API_WEEK: string = '/week';
export const API_WEEK__FILTER_LIST: string = '/week/filter';
export const API_ALBUM_DOWNLOAD: string = '/album_download_2';
export const API_USEREDIT: string = '/useredit';
export const API_ADVERTISE: string = '/advertise';
export const API_ADVERTISE_CONTENT: string = '/ad_content';
export const API_DAILY: string = '/daily';
export const API_DAILY_CHECK: string = '/daily_chk';
export const API_DAILY_LIST: string = '/daily_list';
export const API_DAILY_LIST_FILTER: string = '/daily_list/filter';
export const API_TAGS_FAVORITE: string = '/tags_favorite';
export const API_TAGS_FAVORITE_UPDATE: string = '/tags_favorite_update';
export const API_COIN_BUY_COMICS: string = '/coin_buy_comics';
export const API_COIN_BUY_CHARGE: string = '/coin_buy_charge';
export const API_AD_FREE: string = '/ad_free';
export const API_AD_FREE_PAY: string = '/payment';
export const API_NOTIFICATIONS: string = '/notifications';
export const API_NOTIFICATIONS_UNREAD: string = '/notifications/unreadCount';
export const API_NOTIFICATIONS_SERTRACK: string = '/album_sertracking';
export const API_NOTIFICATIONS_TRACK_LIST: string = '/album_tracking';
export const API_CREATOR_AUTHOR: string = '/creator_author';
export const API_CREATOR_WORK: string = '/creator_work';
export const API_CREATOR_WORK_DETAIL: string = '/creator_author_work';
export const API_CREATOR_WORK_INFO: string = '/creator_work_info';
export const API_CREATOR_WORK_INFO_DETAIL: string = '/creator_work_info_detail';
export const API_SUPPORT_REPORT: string = '/support_report';
export const API_ICHIBAN_LIST: string = '/bonus';
export const API_ICHIBAN_DETAIL: string = '/bonus_detail';
export const API_ICHIBAN_DRAW: string = '/bonus_draw';
export const API_ICHIBAN_RECORD: string = '/bonus_record';
export const API_TAG_BLOCK_SETTING: string = '/tag_block';

/**
 * API 服务层
 * 封装所有 JMComic API 调用
 *
 * API 路径与参数契约对齐官方 App 2.1.15（APK 内置 Web 业务的 API 配置模块）；
 * 官方未使用的旧接口保留在文件顶部并单独标注。
 *
 * 域名管理增强：
 * - 集成 DomainManager 实现域名故障转移
 * - 请求失败时自动切换域名重试
 * - 后台定期探活恢复不可达域名
 */
export class ApiService {
  private static instance: ApiService | null = null;
  private domainManager: DomainManager;
  private userSession: UserSession = new UserSession();
  private isInitialized: boolean = false;
  private initialCookies: string = '';
  /** 官方 /setting.app_shunts：服务端下发的 4 个逻辑图源 */
  private imageSources: JmImageSource[] = [];
  /** 本次会话选中的图源 key，对齐官方 sessionStorage.imageSource */
  private appImgShunt: string = '';
  /** 官方 /setting.img_host：服务端下发的图片域名 */
  private imgHost: string = '';
  /** 官方 /setting.main_web_host：服务端下发的主站域名（分享链接用） */
  private mainWebHost: string = '';
  private reloginHandler: (() => Promise<boolean>) | null = null;
  private reloginPromise: Promise<boolean> | null = null;

  /** 注册会话过期时的静默重登回调（由上层注入，避免循环依赖） */
  setReloginHandler(handler: () => Promise<boolean>): void {
    this.reloginHandler = handler;
  }

  /**
   * 获取 ApiService 单例实例
   */
  static getInstance(): ApiService {
    if (!ApiService.instance) {
      ApiService.instance = new ApiService();
    }
    return ApiService.instance;
  }

  /**
   * 销毁单例实例（用于退出登录等场景）
   */
  static destroyInstance(): void {
    if (ApiService.instance) {
      ApiService.instance.destroy();
      ApiService.instance = null;
    }
  }

  private constructor() {
    this.domainManager = new DomainManager(DOMAIN_API_LIST, DOMAIN_IMAGE_LIST);
    // 启动后台定期复探
    this.domainManager.startPeriodicProbe();
    // 自动初始化（获取初始 Cookies）
    this.initialize().catch((err: Error) => {
      console.error(`[ApiService] 构造函数中初始化失败: ${err.message}`);
    });
  }

  /**
   * 初始化 API 服务（获取初始 Cookies）
   * 对应官方 App 2.1.15。
   * 
   * 移动端 API 要求必须携带 cookies，否则会返回 401 Unauthorized
   * 必须在登录或其他 API 调用前执行此方法
   */
  async initialize(): Promise<void> {
    console.info(`[ApiService] initialize() called, isInitialized=${this.isInitialized}`);
    
    // 如果已经成功初始化过，直接返回
    if (this.isInitialized && this.initialCookies.length > 0) {
      console.info('[ApiService] 已成功初始化，跳过');
      return;
    }

    try {
      console.info('[ApiService] 开始初始化，获取初始 Cookies...');
      let resp = await this.sendAndDecrypt<AppSettingData>(API_APP_SETTING, 'GET', {
        'app_img_shunt': '',
        'lang': CacheManager.currentLang(),
        't': Math.floor(Date.now() / 1000).toString(),
      });
      console.info(`[ApiService] /setting 解密后 code=${resp.code}, message=${resp.message}`);

      if (resp.code === 200) {
        console.info('[ApiService] ✓ 初始化成功，已获取服务器配置');
        let setting = resp.data;
        this.imgHost = setting && setting.img_host ? setting.img_host : '';
        // 对齐官方 i2()：trim + 去尾斜杠，并补齐 http(s):// 协议
        let host = setting && setting.main_web_host
          ? setting.main_web_host.trim().replace(/\/+$/, '') : '';
        this.mainWebHost = host.length === 0 ? ''
          : /^https?:\/\//i.test(host) ? host
            : host.startsWith('//') ? `https:${host}` : `https://${host}`;
        this.imageSources = setting && setting.app_shunts ? setting.app_shunts : [];
        this.pickImageSource();
        // 保存初始 cookies（从 HttpClient 的全局存储中获取）
        this.initialCookies = HttpClient.getCookiesString();
        console.info(`[ApiService] 初始 cookies 长度: ${this.initialCookies.length}`);
        this.isInitialized = true;
      } else {
        console.warn(`[ApiService] ⚠ setting 接口返回非 200: ${resp.code}, message: ${resp.message}`);
        // 即使 setting 失败，也标记为已初始化，允许继续尝试登录
        this.isInitialized = true;
      }
    } catch (err) {
      console.error(`[ApiService] ✗ 初始化失败: ${(err as Error).message}`);
      console.error(`[ApiService] 错误堆栈: ${(err as Error).stack}`);
      // 初始化失败时不设置 isInitialized，允许下次重试
      // this.isInitialized = true;  // ← 注释掉这行
    }
  }

  // ─── 域名管理 ───

  /** 获取域名管理器（供外部调试） */
  getDomainManager(): DomainManager {
    return this.domainManager;
  }

  /** 执行域名探活，通常在应用启动时调用 */
  async probeDomains(): Promise<void> {
    await this.domainManager.probeAllDomains();
  }

  /** 手动切换域名（获取下一个最佳域名） */
  refreshDomains(): void {
    // DomainManager 内部已自动管理最佳域名选择
    // 此方法保留供外部手动触发探活
    console.info('[ApiService] refreshDomains: 当前最佳 API=' +
      this.domainManager.getBestApiDomain() +
      ' 图片=' + this.domainManager.getBestImageDomain());
  }

  getImageDomain(): string {
    return this.domainManager.getBestImageDomain();
  }

  /** 按官方规则随机选一个 app_shunts.key，作为本次会话图源 */
  private pickImageSource(): void {
    if (this.imageSources.length === 0) {
      this.appImgShunt = '';
      return;
    }
    let idx: number = Math.floor(Math.random() * this.imageSources.length);
    this.appImgShunt = String(this.imageSources[idx].key);
    AppStorage.setOrCreate('imageSource', this.appImgShunt);
  }

  /** 手动切换图源；key 来自 /setting.app_shunts */
  setImageSource(key: string): void {
    this.appImgShunt = key;
    AppStorage.setOrCreate('imageSource', key);
  }

  /** 当前图源 key */
  getCurrentImageSource(): string {
    return this.appImgShunt;
  }

  /** 服务端下发的图源列表 */
  getImageSources(): JmImageSource[] {
    return this.imageSources;
  }

  /** 服务端下发的图片域名（可能为空，空时回退本端 DomainManager） */
  getImageHost(): string {
    return this.imgHost;
  }

  /** 服务端下发的主站域名（官方 /setting.main_web_host，作品分享链接用） */
  getMainWebHost(): string {
    return this.mainWebHost;
  }

  /** 获取当前最佳图片 CDN 基础 URL (域名已含 cdn-msp. 前缀) */
  private getImageBaseUrl(): string {
    return PROT + this.domainManager.getBestImageDomain();
  }

  /**
   * 构建封面图 URL
   * @param albumId  album id
   * @param size     尺寸后缀: 列表页 "_3x4", 详情页 ""
   */
  buildCoverUrl(albumId: string | number, size: string = '_3x4'): string {
    return `${this.getImageBaseUrl()}/media/albums/${albumId}${size}.jpg`;
  }

  /**
   * 封面来源：本地有当前版本的图就用 file://，没有才回退网络并后台落盘。
   * 列表、详情、下载管理页统一走这里，离线时仍有封面。
   * image_name 是封面版本标识：设置页「刷新内容·封面」开启时，服务器换名即换文件；
   * 关闭时忽略它，永久沿用本地旧图。拿不到封面名的调用方传空串即可。
   */
  coverSource(albumId: string | number, size: string = '_3x4', imageName: string = ''): string {
    let local = ComicLibrary.coverLocalUri(albumId, size, imageName);
    if (local !== '') return local;
    let url = this.buildCoverUrl(albumId, size);
    ComicLibrary.ensureCover(albumId, size, url, imageName);
    return url;
  }

  // ─── 核心请求方法（带域名故障转移） ───

  /**
   * 带域名故障转移的 API 请求
   *
   * 核心逻辑：
   * 1. 从 DomainManager 获取最佳域名
   * 2. 构建完整 URL 并发起请求
   * 3. 成功 → 报告成功、返回结果
   * 4. 失败 → 报告失败、获取下一个最佳域名、重试
   *
   * 这个方法是所有 API 调用的统一入口，负责官方 App 同款的域名故障转移。
   *
   * @param path      API 路径 (如 '/search')
   * @param method    GET 或 POST
   * @param body      请求体 (POST 时使用，form-urlencoded 字符串)
   * @param headers   请求头
   * @param maxDomainSwitches 最大域名切换次数（默认尝试所有域名）
   * @returns 响应 body 字符串
   */
  private async requestApi(
    path: string,
    method: 'GET' | 'POST',
    body: string | null,
    headers: Record<string, string>,
    maxDomainSwitches: number = DOMAIN_API_LIST.length
  ): Promise<string> {
    let lastErr: Error | null = null;
    let triedDomains: Set<string> = new Set();

    for (let attempt = 0; attempt < maxDomainSwitches; attempt++) {
      let domain = this.domainManager.getBestApiDomain();

      // 跳过已尝试过的域名（避免循环使用同一域名）
      if (triedDomains.has(domain)) {
        continue;
      }
      triedDomains.add(domain);

      let url = `${PROT}${domain}${path}`;

      try {
        let result: string;
        if (method === 'GET') {
          // GET 请求使用单次尝试（域名切换在外层处理）
          result = await HttpClient.get(url, headers, 1);
        } else {
          // POST 请求使用单次尝试
          result = await HttpClient.post(url, body || '', headers, 1);
        }
        // 请求成功，报告域名成功
        this.domainManager.reportApiSuccess(domain);
        console.info(`[ApiService] ✓ ${domain}${path}`);
        return result;
      } catch (err) {
        lastErr = err as Error;
        // 请求失败，报告域名失败
        this.domainManager.reportApiFailure(domain);
        
        // 检查是否是 HTTP 401 错误（认证失败）
        if (lastErr.message.includes('HTTP 401')) {
          console.error(`[ApiService] ✗ ${domain}${path}: 认证失败 (HTTP 401)`);
          if (path === API_MEMBER_LOGIN) {
            throw new AppError('AUTH_INVALID_CREDENTIALS', '账号或密码错误，请检查后重试',
              lastErr.message, false);
          }
          // 非登录接口遇到 HTTP 401 属于会话过期，不标记域名故障，直接抛出触发静默重登
          throw new AppError('AUTH_EXPIRED', '登录状态已失效，请重新登录',
            `AUTH_EXPIRED: HTTP 401 (${domain}${path})`, false);
        } else {
          console.warn(`[ApiService] ✗ ${domain}${path} (attempt ${attempt + 1}/${maxDomainSwitches}): ${lastErr.message}`);
        }

        if (attempt < maxDomainSwitches - 1) {
          await HttpClient.sleep(500);
        }
      }
    }

    // 所有域名都失败了
    if (lastErr) {
      // 如果是登录请求，提供友好提示
      if (path === API_MEMBER_LOGIN) {
        if (lastErr.message.includes('HTTP 401')) {
          throw new AppError('AUTH_INVALID_CREDENTIALS', '账号或密码错误，请检查后重试',
            lastErr.message, false);
        } else if (lastErr.message.includes('timeout') || lastErr.message.includes('Timeout')) {
          throw new AppError('NETWORK_TIMEOUT', '网络连接超时，请检查网络后重试',
            lastErr.message, true);
        }
      }
      // ArkTS 受限 throw：只能抛 Error 实例
      throw lastErr instanceof Error ? lastErr : new Error(String(lastErr));
    }
    throw new Error(`所有 API 域名请求均失败: ${path}`);
  }

  /**
   * 非幂等写请求：只请求当前域名一次，超时/网络中断不再自动换域重发。
   * 401 交由 callWithRelogin 重登（401 请求未被处理，重发安全）；
   * 其它情况可能“已执行但响应丢失”，用 outcomeMessage 让用户先刷新确认。
   */
  private async postWriteOnce(path: string, body: string, headers: Record<string, string>,
    outcomeMessage: string): Promise<string> {
    try {
      return await this.requestApi(path, 'POST', body, headers, 1);
    } catch (err) {
      let msg = (err as Error).message || '';
      if (ApiService.isAuthExpiredMessage(msg) || msg.includes('HTTP 4')) {
        throw (err instanceof Error ? err : new Error(String(err)));
      }
      throw new AppError('WRITE_OUTCOME_UNKNOWN', outcomeMessage, msg, true);
    }
  }

  // ─── 搜索 ───

  /**
   * 搜索漫画
   * 对应官方 App 2.1.15。
   *
   * @param keyword 搜索关键词
   * @param page 页码 (从 1 开始)
   * @param order 排序方式：mr(最新)/mv(最多观看)/tf(最多喜欢)/mp(最多图片)/mv_t/mv_w/mv_m
   * @param time 时间范围：a(全部)/t(今天)/w(本周)/m(本月)
   * @returns 搜索结果
   */
  async search(
    keyword: string,
    page: number = 1,
    order: string = 'mr',
    searchType: string = 'site',
    year: string = '',
    month: string = ''
  ): Promise<JmApiResponse<SearchResultData>> {
    return await this.executeGet<SearchResultData>(API_COMIC_SEARCH, {
      'search_query': keyword,
      'o': order || 'mr',
      'page': page.toString(),
      'search_type': searchType || 'site',
      'y': year,
      'm': month,
    });
  }

  /**
   * 获取首页推荐分类列表
   * 对应官方 App 2.1.15。
   *
   * 返回数据结构: [{title: "最新上传", content: [JmAlbumInfo, ...]}, ...]
   */
  async main(): Promise<JmApiResponse<JmPromoteSection[]>> {
    return await this.executeGet<JmPromoteSection[]>(API_COMIC_PROMOTE);
  }

  /**
   * 获取最新上传列表
   * 对应官方 App 2.1.15。
   */
  async latest(page: number = 0): Promise<JmApiResponse<RespJmAlbumInfo[]>> {
    return await this.executeGet<RespJmAlbumInfo[]>(API_COMIC_LATEST, {
      'page': page.toString(),
    });
  }

  /**
   * 获取分类列表 (首页推荐)
   * 对应官方 App 2.1.15。
   *
   * @param category 分类标识
   * @param order 排序方式
   * @param page 页码
   */
  async categoriesFilterList(
    category: string = '',
    order: string = 'mr',
    page: number = 1
  ): Promise<JmApiResponse<SearchResultData>> {
    let params: Record<string, string> = {
      'page': page.toString(),
      'o': order,
      'c': category,
    };
    return await this.executeGet<SearchResultData>(API_CATEGORIES_FILTER_LIST, params);
  }

  // ─── Album 详情 ───

  /**
   * 获取 Album 详情
   * 对应官方 App 2.1.15。
   *
   * @param albumId Album ID
   */
  async detail(albumId: number): Promise<JmApiResponse<JmAlbumDetail>> {
    return await this.executeGet<JmAlbumDetail>(API_COMIC_DETAIL, {
      'id': albumId.toString(),
    });
  }

  // ─── 图片/章节 ───

  /**
   * 获取章节的图片列表
   * 对应官方 App 2.1.15 的 comic_read action。
   *
   * @param photoId photo_id
   * @param scrambleId scramble_id（服务端未返回时作为 fallback）
   */
  async comicRead(photoId: string, scrambleId: number): Promise<PictureData> {
    // 官方阅读 action：GET /comic_read?id=...&express=
    // 返回 { id, scramble_id, images: [{ page, image }] }
    let params: Record<string, string> = {
      'id': photoId,
      'express': '',
    };
    if (this.appImgShunt.length > 0) {
      params['app_img_shunt'] = this.appImgShunt;
    }
    let apiResp = await this.executeGet<Record<string, Object>>(API_COMIC_READ, params);

    if (apiResp.code !== 200) {
      throw new Error(`获取章节失败: code=${apiResp.code}, msg=${apiResp.message}`);
    }
    let raw = apiResp.data;
    if (!raw) {
      throw new Error('章节数据为空，photoId=' + photoId);
    }

    let fetchedScrambleId: number = Number(raw['scramble_id'] as Object) || scrambleId;
    let imageBaseUrl = this.imgHost.length > 0 ? this.imgHost : this.getImageBaseUrl();
    let rawImages: Array<Record<string, Object>> = raw['images'] as Array<Record<string, Object>> || [];
    let jmImages: JmImageInfo[] = [];
    for (let item of rawImages) {
      let value: string = (item['image'] as string) || '';
      if (value.length === 0) {
        continue;
      }
      // 官方 comic_read 直接把 image 交给阅读器，可能是完整 URL；
      // 本端旧路径是自己拼 CDN，这里优先使用服务端地址，没有才回退拼接。
      let imgUrl: string;
      let filename: string;
      if (value.indexOf('https://') === 0 || value.indexOf('http://') === 0) {
        imgUrl = value;
        filename = value.substring(value.lastIndexOf('/') + 1);
      } else if (value.indexOf('/') === 0) {
        imgUrl = `${imageBaseUrl}${value}`;
        filename = value.substring(value.lastIndexOf('/') + 1);
      } else {
        imgUrl = `${imageBaseUrl}/media/photos/${photoId}/${value}`;
        filename = value;
      }
      jmImages.push({
        img_name: filename,
        img_url: imgUrl,
        download_url: imgUrl,
      });
    }

    return {
      pictures: {
        id: Number(raw['id'] as Object) || 0,
        photo_id: photoId,
        name: '',
        images: jmImages,
        scramble_id: fetchedScrambleId,
      }
    };
  }

  // ─── 会话保活与静默重登 ───

  private async tryRelogin(): Promise<boolean> {
    if (!this.reloginHandler) return false;
    if (this.reloginPromise !== null) {
      return await this.reloginPromise;
    }
    this.reloginPromise = (async (): Promise<boolean> => {
      try {
        return await this.reloginHandler!();
      } catch {
        return false;
      } finally {
        this.reloginPromise = null;
      }
    })();
    return await this.reloginPromise;
  }

  private static isAuthExpiredMessage(msg: string): boolean {
    let lower = msg.toLowerCase();
    return msg.includes('AUTH_EXPIRED')
      || msg.includes('HTTP 401')
      || msg.includes('請先登入')
      || msg.includes('请先登录')
      || (msg.includes('登入') && (msg.includes('失效') || msg.includes('過期')))
      || (msg.includes('登录') && (msg.includes('失效') || msg.includes('过期')))
      || lower.includes('unauthorized');
  }

  private static isAuthExpiredResp<T>(resp: JmApiResponse<T>): boolean {
    return resp.code === 401 || (resp.code !== 200 && ApiService.isAuthExpiredMessage(resp.message || ''));
  }

  /**
   * 收藏类接口的结果判定，对齐参考 JmFavoriteFolderResult.isOk()：
   * 只有 status（忽略大小写）为 'ok' 才算成功，缺失字段按失败处理。
   */
  static isFavoriteActionOk(result: FavoriteActionResult | null | undefined): boolean {
    return result !== null && result !== undefined && result.status?.toLowerCase() === 'ok';
  }

  private async callWithRelogin<T>(fn: () => Promise<T>, isAuthResp?: (res: T) => boolean): Promise<T> {
    try {
      let res = await fn();
      if (isAuthResp && isAuthResp(res) && this.isLoggedIn() && await this.tryRelogin()) {
        return await fn();
      }
      return res;
    } catch (err) {
      let msg = (err as Error).message || '';
      if (ApiService.isAuthExpiredMessage(msg) && this.isLoggedIn() && await this.tryRelogin()) {
        return await fn();
      }
      throw (err instanceof Error ? err : new Error(String(err)));
    }
  }

  /**
   * 所有官方 API 的统一发送/解密管线。
   * 业务方法只声明 path、method 和字段，不再各自拼 token/header/解密。
   */
  private async sendAndDecrypt<T>(
    path: string,
    method: 'GET' | 'POST',
    params: Record<string, string> = {},
    secret: string = APP_TOKEN_SECRET,
    nonIdempotent: boolean = false,
    outcomeMessage: string = '网络异常，操作可能已生效，请刷新确认后再重试'
  ): Promise<JmApiResponse<T>> {
    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts, secret);
    let form = ApiService.buildFormBody(params);
    let postBody = form;

    if (method === 'POST') {
      // 官方 fetchPost 使用 FormData(multipart/form-data)，这里按同一编码发送
      let boundary = `----JMComicBoundary${Date.now()}${Math.floor(Math.random() * 1000000)}`;
      postBody = ApiService.buildMultipartBody(params, boundary);
      headers['Content-Type'] = `multipart/form-data; boundary=${boundary}`;
    }

    let respStr: string;
    if (method === 'GET') {
      let fullPath = form.length > 0 ? `${path}?${form}` : path;
      respStr = await this.requestApi(fullPath, 'GET', null, headers);
    } else if (nonIdempotent) {
      respStr = await this.postWriteOnce(path, postBody, headers, outcomeMessage);
    } else {
      respStr = await this.requestApi(path, 'POST', postBody, headers);
    }
    return await this.decryptResponse<T>(respStr, ts);
  }

  /** GET 业务接口：统一登录失效重登 */
  private async executeGet<T>(
    path: string,
    params: Record<string, string> = {},
    secret: string = APP_TOKEN_SECRET
  ): Promise<JmApiResponse<T>> {
    return await this.callWithRelogin<JmApiResponse<T>>(
      async (): Promise<JmApiResponse<T>> => {
        return await this.sendAndDecrypt<T>(path, 'GET', params, secret);
      },
      (r: JmApiResponse<T>): boolean => ApiService.isAuthExpiredResp(r)
    );
  }

  /** POST 业务接口：统一 token/JWT、写请求策略与登录失效重登 */
  private async executePost<T>(
    path: string,
    params: Record<string, string> = {},
    nonIdempotent: boolean = true,
    outcomeMessage: string = '网络异常，操作可能已生效，请刷新确认后再重试'
  ): Promise<JmApiResponse<T>> {
    return await this.callWithRelogin<JmApiResponse<T>>(
      async (): Promise<JmApiResponse<T>> => {
        return await this.sendAndDecrypt<T>(path, 'POST', params, APP_TOKEN_SECRET,
          nonIdempotent, outcomeMessage);
      },
      (r: JmApiResponse<T>): boolean => ApiService.isAuthExpiredResp(r)
    );
  }

  // ─── 收藏系统 ───

  /**
   * 获取收藏夹分页数据
   * 对应官方 App 2.1.15。
   *
   * API: GET /favorite?page=N&folder_id=N&o=mr|mp (需要登录 cookies)
   *
   * @param page 页码（从1开始）
   * @param folderId 收藏夹ID，'0'表示全部
   * @param order 排序方式：'mr' 按收藏时间，'mp' 按更新时间
   * @returns 收藏夹一页数据
   */
  async getFavoriteList(page: number = 1, folderId: string = '0', order: string = 'mr'): Promise<JmApiResponse<FavoritePageData>> {
    return await this.executeGet<FavoritePageData>(API_FAVORITE_LIST, {
      'page': page.toString(),
      'folder_id': folderId,
      'o': order,
    });
  }

  /**
   * 切换收藏状态（收藏/取消收藏）
   * 服务端自动判断：已收藏则取消，未收藏则添加
   *
   * API: POST /favorite  body: aid=albumId
   * 对应官方 App 2.1.15。
   *
   * @param albumId 本子ID
   * @returns 操作结果 {status: "ok", msg: "..."}
   */
  async addFavorite(albumId: string): Promise<FavoriteActionResult> {
    let resp = await this.executePost<FavoriteActionResult>(API_FAVORITE_LIST, {
      'aid': albumId,
    }, true, '网络异常，收藏状态可能已变化，请刷新确认后再重试');
    if (resp.code !== 200) {
      throw new Error(resp.message || '收藏操作失败');
    }
    return resp.data;
  }

  /**
   * 获取观看记录列表
   *
   * API: GET /watch_list?page=N (需要登录 cookies)
   * 注意：服务器返回 {list: [...]} 无 total 字段
   *
   * @param page 页码（从1开始）
   * @returns 观看记录分页数据 {list: JmAlbumInfo[]}
   */
  async getWatchList(page: number = 1): Promise<JmApiResponse<WatchListData>> {
    return await this.executeGet<WatchListData>(API_HISTORY_LIST, {
      'page': page.toString(),
    });
  }

  /**
   * 删除单条观看记录
   *
   * API: POST /watch_list，表单参数 id（官方 App watchListUpdate thunk 同款契约）
   * 接口来源：官方 App 2.1.15 的 JS bundle
   * 注意：接口一次只删一条，批量删除由调用方循环本方法
   *
   * @param albumId 作品ID（字符串形式，与列表项 id 对应）
   */
  async watchListUpdate(albumId: string): Promise<void> {
    let resp = await this.executePost<WatchListData>(API_HISTORY_LIST, {
      'id': albumId,
    }, true, '网络异常，观看记录可能已删除，请刷新确认后再重试');
    if (resp.code !== 200) {
      throw new Error(resp.message || '删除观看记录失败');
    }
  }

  /**
   * 管理收藏夹（新建/重命名/移动/删除文件夹）
   *
   * API: POST /favorite_folder
   * 对应官方 App 2.1.15。
   *
   * @param type       操作类型：add/edit/move/del
   * @param folderId   文件夹ID
   * @param folderName 文件夹名称（add/edit时需要）
   * @param albumId    本子ID（move时需要）
   * @returns 操作结果
   */
  async editFavoriteFolder(
    type: FavoriteFolderType,
    folderId: string = '',
    folderName: string = '',
    albumId: string = '',
    order: string = 'mr'
  ): Promise<FavoriteActionResult> {
    let actionText: string = '收藏夹操作';
    if (type === FavoriteFolderType.ADD) {
      actionText = '创建收藏夹';
    } else if (type === FavoriteFolderType.EDIT) {
      actionText = '重命名收藏夹';
    } else if (type === FavoriteFolderType.MOVE) {
      actionText = '移动收藏夹';
    } else if (type === FavoriteFolderType.DELETE) {
      actionText = '删除收藏夹';
    }

    let params: Record<string, string> = {
      'type': type,
      'o': order,
    };
    if (folderId) {
      params['folder_id'] = folderId;
    }
    if (folderName) {
      params['folder_name'] = folderName;
    }
    if (albumId) {
      params['aid'] = albumId;
    }

    let resp = await this.executePost<FavoriteActionResult>(API_FAVORITE_FOLDER, params,
      true, `网络异常，${actionText}可能已生效，请刷新确认后再重试`);
    if (resp.code !== 200) {
      throw new Error(resp.message || '收藏夹操作失败');
    }
    return resp.data;
  }

  /**
   * 将已收藏的漫画移动到指定收藏夹
   * API: POST /favorite_folder  body: type=move&folder_id=FID&aid=albumId
   */
  async moveFavoriteToFolder(albumId: string, folderId: string): Promise<FavoriteActionResult> {
    return await this.editFavoriteFolder(FavoriteFolderType.MOVE, folderId, '', albumId);
  }

  // ─── 登录系统 ───

  /**
   * 用户登录
   * 对应官方 App 2.1.15。
   * 对应官方 App 2.1.15。
   *
   * API: POST /login
   * body: username=xxx&password=xxx
   *
   * 返回用户信息，同时将 session token 存入内部 session
   *
   * @param username 用户名
   * @param password 密码
   * @returns 用户信息
   */
  async login(username: string, password: string): Promise<UserSession> {
    // 确保已初始化（获取了初始 cookies）
    await this.initialize();

    // 关键检查：确保 AVS cookie 存在
    let cookiesStr = HttpClient.getCookiesString();
    if (!cookiesStr.includes('AVS=')) {
      console.warn('[ApiService] ⚠ AVS cookie 丢失，重新初始化...');
      // 清除所有 cookies 并重新初始化
      HttpClient.clearAllCookies();
      this.isInitialized = false;
      this.initialCookies = '';
      await this.initialize();
      
      // 再次检查
      cookiesStr = HttpClient.getCookiesString();
      if (!cookiesStr.includes('AVS=')) {
        console.error('[ApiService] ✗ 重新初始化后仍未获取到 AVS cookie');
        throw new Error('初始化失败，请检查网络连接');
      }
    }

    console.info(`[ApiService] 准备登录, username=${username}, cookiesLength=${cookiesStr.length}`);
    // 密码不落日志：只记录账号与长度，避免明文凭据泄露
    console.info(`[ApiService] 登录 body: username=${username}, passwordLength=${password.length}`);

    let resp = await this.sendAndDecrypt<JmUserData>(API_MEMBER_LOGIN, 'POST', {
      'username': username,
      'password': password,
    });
    if (resp.code !== 200) {
      console.error(`[ApiService] 登录失败: code=${resp.code}, message=${resp.message}`);
      
      // 根据错误码提供更友好的提示
      let errorMessage = '登录失败';
      if (resp.code === 401 || resp.code === 403) {
        errorMessage = '账号或密码错误，请检查后重试';
      } else if (resp.code === 429) {
        errorMessage = '请求过于频繁，请稍后再试';
      } else if (resp.message && resp.message.length > 0) {
        errorMessage = resp.message;
      }
      
      throw new Error(errorMessage);
    }

    // 关键修复：从登录响应中提取 AVS cookie（参考 Python 项目实现）
    // Python: cookies.update({'AVS': resp.res_data['s']})
    let userData = resp.data as JmUserData;
    if (userData.s && userData.s.length > 0) {
      console.info(`[ApiService] 从登录响应中提取 AVS: ${userData.s.substring(0, 20)}...`);
      // 强制更新 AVS cookie（使用 forceSetCookie 而不是 setCookie）
      HttpClient.forceSetCookie('AVS', userData.s);
    } else {
      console.warn('[ApiService] ⚠ 登录响应中未找到 AVS (s 字段)');
    }

    let previousJwt: string = this.userSession.jwtToken;
    this.userSession = UserSession.fromApiData(userData);
    // 部分服务端响应不重复下发 jwttoken；沿用上一轮仍有效的 JWT，避免写请求退化成仅 AVS
    if (this.userSession.jwtToken.length === 0 && previousJwt.length > 0) {
      this.userSession.jwtToken = previousJwt;
    }
    console.info(`[ApiService] login success: uid=${this.userSession.uid}, username=${this.userSession.username}, ` +
      `jwtLength=${this.userSession.jwtToken.length}`);
    AppStorage.setOrCreate('isLoggedIn', true);
    return this.userSession;
  }

  /**
   * 检查用户是否已登录
   */
  isLoggedIn(): boolean {
    return this.userSession.isLoggedIn;
  }

  /**
   * 获取当前用户会话
   */
  getUserSession(): UserSession {
    return this.userSession;
  }

  /**
   * 采用本地会话快照：冷启动先用它点亮登录态，服务端有效性由随后的静默登录复验。
   *
   * 与 login() 的区别是纯本地、不发请求、不碰 cookie，因此只是「显示上已登录」。
   */
  adoptSession(session: UserSession): void {
    this.userSession = session;
    AppStorage.setOrCreate('isLoggedIn', true);
    console.info('[ApiService] adopt local session: username=' + session.username);
  }

  /**
   * 退出登录
   */
  logout(): void {
    // 官方 logout action：通知服务端注销；失败不阻塞本地退出
    this.sendAndDecrypt<Record<string, Object>>(API_MEMBER_LOOUT, 'POST', {}, APP_TOKEN_SECRET, true)
      .catch((err: Error) => {
        console.warn('[ApiService] server logout failed: ' + err.message);
      });
    this.userSession.logout();
    HttpClient.deleteCookie('AVS');
    AppStorage.setOrCreate('isLoggedIn', false);
    console.info('[ApiService] logout');
  }

  // ─── 评论系统 ───

  /**
   * 获取评论列表
   * 对应官方 App 2.1.15。
   *
   * @param mode 评论模式: all(所有)/manhua(漫画)/chat(闲聊)
   * @param albumId 漫画ID (可选，指定漫画时传入)
   * @param page 页码 (从1开始)
   * @returns 评论列表和总数
   */
  async forum(mode: string = 'manhua', albumId: string = '', page: number = 1,
    uid: string = '', novelId: string = ''): Promise<CommentPageData> {
    let params: Record<string, string> = {
      'mode': mode,
      'page': page.toString(),
    };
    if (albumId) {
      params['aid'] = albumId;
    }
    if (uid) {
      params['uid'] = uid;
    }
    if (novelId) {
      params['nid'] = novelId;
    }

    let resp = await this.executeGet<CommentPageData>(API_FORUM_LIST, params);
    let pageData: CommentPageData | null = resp.data as CommentPageData;
    let listLen: number = pageData && pageData.list ? pageData.list.length : 0;
    console.info(`[getComments] aid=${albumId}, code=${resp.code} message=${resp.message} ` +
      `total=${pageData ? pageData.total : -1} listLen=${listLen}`);
    if (resp.code !== 200) {
      throw new Error(resp.message || '获取评论失败');
    }
    return resp.data as CommentPageData;
  }

  /**
   * 获取我的评论
   * 对应官方 App 2.1.15。
   *
   * @param uid 用户ID
   * @param page 页码
   */
  async getMyComments(uid: string, page: number = 1): Promise<CommentPageData> {
    return this.forum('undefined', '', page, uid);
  }

  /**
   * 发送评论
   * 对应官方 App 2.1.15。
   *
   * @param albumId 漫画ID
   * @param comment 评论内容
   * @param commentId 父评论ID (可选，回复时传入)
   */
  async forumSend(albumId: string, comment: string, commentId: string = ''): Promise<string> {
    let params: Record<string, string> = {
      'comment': comment,
      'aid': albumId,
    };
    // 官方新评论不传 comment_id；只有回复时才带父评论 ID
    if (commentId) {
      params['comment_id'] = commentId;
    }
    console.info(`[sendComment] request aid=${albumId}, commentLength=${comment.length}, ` +
      `commentId=${commentId}`);

    let resp = await this.executePost<SendCommentData>(API_COMMENT_SEND, params,
      true, '网络超时，评论可能已发送，请刷新评论确认后再重试');
    let sendData: SendCommentData | null = resp.data as SendCommentData;
    console.info(`[sendComment] code=${resp.code} message=${resp.message} data=${JSON.stringify(sendData)}`);
    if (resp.code !== 200) {
      throw new AppError('COMMENT_FAILED', resp.message || '发送评论失败', JSON.stringify(resp), false);
    }
    // 外层 code=200 只代表 HTTP 信封成功；评论是否成功看内层 status
    if (sendData === null || (sendData.status ?? '').toLowerCase() !== 'ok') {
      let failMsg: string = sendData !== null && sendData.msg ? sendData.msg : '发送评论失败，请稍后重试';
      throw new AppError('COMMENT_FAILED', failMsg, JSON.stringify(sendData), false);
    }
    // 服务端成功文案可能带 <br>；Toast 只支持纯文本，换成换行
    let msg: string = (sendData.msg || '评论成功').replace(/<br\s*\/?>/gi, '\n');
    console.info(`[sendComment] success, return msg=${msg}`);
    return msg;
  }

  // ─── 官方命名 API（App 2.1.15）───

  /** 官方 getSettings：读取 App 配置。参数按官方 action 的表单/查询字段原样传入。 */
  async getSettings(appImgShunt: string = '', lang: string = CacheManager.currentLang()): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_APP_SETTING, {
      'app_img_shunt': appImgShunt,
      'lang': lang,
      't': Math.floor(Date.now() / 1000).toString(),
    });
  }

  /** 官方 settings：提交语言等设置。参数按官方 action 的表单/查询字段原样传入。 */
  async settings(language: string): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_APP_SETTING, {
      'language': language,
      't': Math.floor(Date.now() / 1000).toString(),
    }, false);
  }

  /** 官方 register：注册账号。参数按官方 action 的表单/查询字段原样传入。 */
  async signUp(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_MEMBER_REGISTER, params, true);
  }

  /** 官方 confirm：确认注册。参数按官方 action 的表单/查询字段原样传入。 */
  async signUpConfirm(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_MEMBER_REGISTER_CONFIRM, params, true);
  }

  /** 官方 forgot：找回密码。参数按官方 action 的表单/查询字段原样传入。 */
  async forgot(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_MEMBER_FORGOT, params, true);
  }

  /** 官方 hot_tags：热门标签。参数按官方 action 的表单/查询字段原样传入。 */
  async hot_tags(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_COMIC_HOT_TAGS, params);
  }

  /** 官方 random_recommend：随机推荐。参数按官方 action 的表单/查询字段原样传入。 */
  async recommend(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_COMIC_RANDOM_RECOMMEND, params);
  }

  /** 官方 promote_list：按分区 id 与页码获取更多，返回 {list,total}。 */
  async more(id: string, page: number = 1): Promise<JmApiResponse<PromoteListData>> {
    return await this.executeGet<PromoteListData>(API_COMIC_PROMOTE_LIST, {
      'id': id,
      'page': page.toString(),
    });
  }

  /** 官方 serialization：系列更多。参数按官方 action 的表单/查询字段原样传入。 */
  async serializationMore(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_COMIC_SER_MORE_LIST, params);
  }

  /** 官方 categories：分类列表。参数按官方 action 的表单/查询字段原样传入。 */
  async categoriesList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_CATEGORIES_LIST, params);
  }

  /** 官方 comment_delete：删除评论。参数按官方 action 的表单/查询字段原样传入。 */
  async commentDelete(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_COMMENT_DETELE, params, true);
  }

  /** 官方 check_recommend_book：推荐本校验。参数按官方 action 的表单/查询字段原样传入。 */
  async checkRecommendBN(albumId: string): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_CHECK_RECOMMEND_BN, { 'aid': albumId }, false);
  }

  /** 官方 like：点赞/取消点赞。参数按官方 action 的表单/查询字段原样传入。 */
  async addLike(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_LIKE_DATA, params, true);
  }

  /** 官方 useredit：读取用户资料，路径为 /useredit/{uid}。 */
  async getInfoList(uid: string): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(`${API_USEREDIT}/${uid}`);
  }

  /** 官方 useredit：修改用户资料，路径为 /useredit/{uid}。 */
  async editInfoList(uid: string, params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(`${API_USEREDIT}/${uid}`, params, true);
  }

  /** 官方 tags_favorite：收藏标签。参数按官方 action 的表单/查询字段原样传入。 */
  async tagsFavoriteList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_TAGS_FAVORITE, params);
  }

  /** 官方 tags_favorite_update：更新收藏标签。参数按官方 action 的表单/查询字段原样传入。 */
  async tagsFavoriteUpdate(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_TAGS_FAVORITE_UPDATE, params, true);
  }

  /** 官方 novels：小说列表。参数按官方 action 的表单/查询字段原样传入。 */
  async novel(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOVEL_LIST, params);
  }

  /** 官方 novel：小说详情。参数按官方 action 的表单/查询字段原样传入。 */
  async novelDetail(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOVEL_DETAIL, params);
  }

  /** 官方 novelchapters：小说章节。参数按官方 action 的表单/查询字段原样传入。 */
  async novelChapters(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOVEL_CHAPTERS, params);
  }

  /** 官方 search_novels：搜索小说。参数按官方 action 的表单/查询字段原样传入。 */
  async novelSearch(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOVEL_SEARCH, params);
  }

  /** 官方 like：小说点赞。参数按官方 action 的表单/查询字段原样传入。 */
  async novelAddLike(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_NOVEL_LIKE, params, true);
  }

  /** 官方 comment：小说评论。参数按官方 action 的表单/查询字段原样传入。 */
  async novelAddComment(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_NOVEL_COMMENT, params, true);
  }

  /** 官方 novel_favorites：小说收藏列表。参数按官方 action 的表单/查询字段原样传入。 */
  async novelFavoritesList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOVEL_FAVORITES, params);
  }

  /** 官方 novel_favorites：添加/取消小说收藏（POST）。参数按官方 action 原样传入。 */
  async novelAddFavorites(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_NOVEL_FAVORITES, params, true);
  }

  /** 官方 novel_favorites_folder：编辑小说收藏夹。参数按官方 action 的表单/查询字段原样传入。 */
  async editNovelFavoritesList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_EDIT_NOVEL_FAVORITES, params, true);
  }

  /** 官方 coin_buy_nc：购买小说。参数按官方 action 的表单/查询字段原样传入。 */
  async novelCoinBuy(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_NOVEL_COIN_BUY, params, true);
  }

  /** 官方 allgames：游戏列表。参数按官方 action 的表单/查询字段原样传入。 */
  async gamesList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_GAMES_LIST, params);
  }

  /** 官方 game：游戏详情。参数按官方 action 的表单/查询字段原样传入。 */
  async gameInfo(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_GAME_INFO, params);
  }

  /** 官方 videos：视频列表。参数按官方 action 的表单/查询字段原样传入。 */
  async moviesList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_VIDEOS_LIST, params);
  }

  /** 官方 videos/filter：视频筛选。参数按官方 action 的表单/查询字段原样传入。 */
  async videosFilter(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_VIDEOS_FILTER, params);
  }

  /** 官方 latest_hanime：最新里番。参数按官方 action 的表单/查询字段原样传入。 */
  async latestHanime(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_LATEST_HANIME, params);
  }

  /** 官方 video：视频详情。参数按官方 action 的表单/查询字段原样传入。 */
  async videoDetail(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_VIDEO_INFO, params);
  }

  /** 官方 blogs：博客列表。参数按官方 action 的表单/查询字段原样传入。 */
  async blogsList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_BLOGS_LIST, params);
  }

  /** 官方 blog：博客详情。参数按官方 action 的表单/查询字段原样传入。 */
  async blogsInfo(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_BLOG_INFO, params);
  }

  /** 官方 creator_author：创作者作者。参数按官方 action 的表单/查询字段原样传入。 */
  async creator_author(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_CREATOR_AUTHOR, params);
  }

  /** 官方 creator_work：创作者作品。参数按官方 action 的表单/查询字段原样传入。 */
  async creator_work(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_CREATOR_WORK, params);
  }

  /** 官方 creator_author_work：创作者作品详情。参数按官方 action 的表单/查询字段原样传入。 */
  async creator_author_work(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_CREATOR_WORK_DETAIL, params);
  }

  /** 官方 creator_work_info：创作者作品信息。参数按官方 action 的表单/查询字段原样传入。 */
  async creator_work_info(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_CREATOR_WORK_INFO, params);
  }

  /** 官方 creator_work_info_detail：创作者作品信息详情。参数按官方 action 的表单/查询字段原样传入。 */
  async creator_work_info_detail(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_CREATOR_WORK_INFO_DETAIL, params);
  }

  /** 官方 tasks：任务列表。 */
  async tasksList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_TASKS_LIST, params);
  }

  /** 官方 tasks：更新任务状态（官方 fetchPost）。 */
  async changeTasks(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_TASKS_LIST, params, true);
  }

  /** 官方 coin：金币任务（官方 fetchPost）。 */
  async tasksBuy(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_TASKS_BUY_LIST, params, false);
  }

  /** 官方 coin_buy_comics：金币购买漫画。参数按官方 action 的表单/查询字段原样传入。 */
  async coinBuy(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_COIN_BUY_COMICS, params, true);
  }

  /** 官方 coin_buy_charge：充值金币。参数按官方 action 的表单/查询字段原样传入。 */
  async charge(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_COIN_BUY_CHARGE, params, true);
  }

  /** 官方 advertise：广告配置。参数按官方 action 的表单/查询字段原样传入。 */
  async gamesBanners(type: string, group: string, version: string = ''): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_ADVERTISE, {
      'type': type,
      'group': group,
      'v': version,
    });
  }

  /** 官方 ad_content_all：全部广告。参数按官方 action 的表单/查询字段原样传入。 */
  async allAdsContent(ipcountry: string = 'TW', version: string = ''): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_ADVERTISE_ALL, {
      'ipcountry': ipcountry,
      'v': version,
    });
  }

  /** 官方 advertise_all：封面广告。参数按官方 action 的表单/查询字段原样传入。 */
  async coverAds(ipcountry: string = 'TW', version: string = ''): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_ADVERTISE_CONTENT_COVER, {
      'ipcountry': ipcountry,
      'v': version,
    });
  }

  /** 官方 ad_free：免广告信息（官方 fetchPost）。 */
  async AdFree(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_AD_FREE, params, false);
  }

  /** 官方 payment：免广告支付（官方 fetchGet）。 */
  async AdFreePay(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_AD_FREE_PAY, params);
  }

  /** 官方 daily：每日内容。参数按官方 action 的表单/查询字段原样传入。 */
  async getDaily(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_DAILY, params);
  }

  /** 官方 daily_chk：每日签到。参数按官方 action 的表单/查询字段原样传入。 */
  async dailySignCheck(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_DAILY_CHECK, params, true);
  }

  /** 官方 daily_list：每日列表。参数按官方 action 的表单/查询字段原样传入。 */
  async getDailyOption(userId: string): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_DAILY_LIST, { 'user_id': userId });
  }

  /** 官方 daily_list/filter：每日筛选（官方 fetchPost，参数 data）。 */
  async dailyListFilter(data: string): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_DAILY_LIST_FILTER, { 'data': data }, false);
  }

  /** 官方 week：周榜。参数按官方 action 的表单/查询字段原样传入。 */
  async week(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_WEEK, params);
  }

  /** 官方 week/filter：周榜筛选。参数按官方 action 的表单/查询字段原样传入。 */
  async weekFilter(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_WEEK__FILTER_LIST, params);
  }

  /** 官方 notifications：通知列表。 */
  async getNotificationsList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOTIFICATIONS, params);
  }

  /** 官方 notifications：标记通知已读（官方 fetchPost）。 */
  async postNotificationsList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_NOTIFICATIONS, params, true);
  }

  /** 官方 notifications/unreadCount：未读数。参数按官方 action 的表单/查询字段原样传入。 */
  async notificationsUnread(): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOTIFICATIONS_UNREAD);
  }

  /** 官方 album_sertracking：读取作品追踪状态（官方 fetchGet）。 */
  async notificationsSertrack(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_NOTIFICATIONS_SERTRACK, params);
  }

  /** 官方 album_sertracking：设置作品追踪（官方 fetchPost）。 */
  async postNotificationsSertrack(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_NOTIFICATIONS_SERTRACK, params, true);
  }

  /** 官方 album_tracking：作品追踪列表（官方 fetchPost）。 */
  async notificationsTrackList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_NOTIFICATIONS_TRACK_LIST, params, false);
  }

  /** 官方 tag_block：标签屏蔽设置。参数按官方 action 的表单/查询字段原样传入。 */
  async tagBlock(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_TAG_BLOCK_SETTING, params);
  }

  /** 官方 support_report：读取反馈表单/列表/详情（官方 fetchGet）。 */
  async supportReportList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_SUPPORT_REPORT, params);
  }

  /** 官方 support_report：提交反馈（官方 fetchPost）。 */
  async supportReportImg(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executePost<Record<string, Object>>(API_SUPPORT_REPORT, params, true);
  }

  /** 官方 baitu-create-token：创建百度 token（官方 fetchGet）。 */
  async baituToken(): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_BAITU_CREATE_TOKEN);
  }

  /** 官方 bonus：扭蛋列表。参数按官方 action 的表单/查询字段原样传入。 */
  async ichibanList(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_ICHIBAN_LIST, params);
  }

  /** 官方 bonus_detail：扭蛋详情。参数按官方 action 的表单/查询字段原样传入。 */
  async ichibanDetail(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_ICHIBAN_DETAIL, params);
  }

  /** 官方 bonus_draw：扭蛋抽取（官方 fetchGet）。 */
  async ichibanDraw(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_ICHIBAN_DRAW, params);
  }

  /** 官方 bonus_record：扭蛋记录。参数按官方 action 的表单/查询字段原样传入。 */
  async ichibanRecord(params: Record<string, string> = {}): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(API_ICHIBAN_RECORD, params);
  }

  /** 官方 album_download_2：按作品 ID 获取下载信息。 */
  async getAlbumDownload(albumId: string): Promise<OfficialApiResponse> {
    return await this.executeGet<Record<string, Object>>(`${API_ALBUM_DOWNLOAD}/${albumId}`);
  }

  // ─── 辅助方法 ───

  /**
   * 构建带 token/tokenparam 的请求头
   * 对应官方 App 2.1.15。
   *
   * token = MD5(timestamp + secret)
   * tokenparam = "timestamp,version"
   *
   * @param ts 时间戳字符串
   * @param secret 密钥，默认 APP_TOKEN_SECRET
   */
  private async buildTokenHeaders(
    ts: string,
    secret: string = APP_TOKEN_SECRET
  ): Promise<Record<string, string>> {
    let tokenResult = await CryptoUtils.tokenAndTokenparam(ts, secret);
    let headers: Record<string, string> = {
      'token': tokenResult[0],
      'tokenparam': tokenResult[1],
    };
    // 官方 App 2.1.15 的写请求同时携带 JWT；仅 AVS 时评论等写操作会被服务端拒绝
    if (this.userSession.jwtToken.length > 0) {
      headers['Authorization'] = `Bearer ${this.userSession.jwtToken}`;
    }
    return headers;
  }

  /**
   * 解密 API 响应
   *
   * 响应为双层结构：
   * 外层明文 JSON: {"code": 200, "data": "<base64加密字符串>", "message": "..."}
   * data 字段: base64 → AES-ECB 解密 → 明文 JSON: {"total": "...", "content": [...]}
   *
   * 对应官方 App 2.1.15。
   */
  private async decryptResponse<T>(respStr: string, ts: string): Promise<JmApiResponse<T>> {
    // 0. 清洗响应文本：服务器可能在 JSON 开头返回 UTF-8 BOM（U+FEFF），
    //    ArkTS 的 JSON.parse 不接受前置 BOM，不剥离会直接抛 SyntaxError
    let cleaned = HttpClient.sanitizeResponseText(respStr);

    // 1. 解析外层 JSON
    let outer: JmApiResponse<T>;
    try {
      outer = JSON.parse(cleaned) as JmApiResponse<T>;
    } catch (parseErr) {
      // 外层不是合法 JSON。只有当整体确实是合法 base64 时才走"整体解密"兜底，
      // 否则直接抛出原始响应特征的错误，避免把 JSON 原文当 base64 解密
      // 报出 "The input string contains unsupported characters" 这类难以定位的错误。
      if (!ApiService.isBase64(cleaned)) {
        console.error(`[ApiService] decryptResponse 响应非 JSON 且非 base64, ts=${ts}, 长度=${cleaned.length}`);
        console.error(`[ApiService] 响应前200字符: ${cleaned.substring(0, 200)}`);
        console.error(`[ApiService] JSON.parse 错误: ${JSON.stringify(parseErr)}`);
        throw new Error(`响应格式异常（既不是 JSON 也不是 base64）: ${cleaned.substring(0, 200)}`);
      }
      let decrypted = await CryptoUtils.decodeRespData(cleaned, ts);
      return JSON.parse(decrypted) as JmApiResponse<T>;
    }

    // 2. 检查 code，如果请求失败直接返回
    if (outer.code !== 200) {
      return outer;
    }

    // 3. data 字段是 base64 加密字符串，需要解密
    if (typeof outer.data === 'string' && (outer.data as string).length > 0) {
      try {
        let decrypted = await CryptoUtils.decodeRespData(outer.data as string, ts);
        let innerData = JSON.parse(decrypted) as T;
        outer.data = innerData;
      } catch (err) {
        console.error(`[ApiService] decryptResponse data field error: ${JSON.stringify(err)}`);
        console.error(`[ApiService] raw data field: ${(outer.data as string).substring(0, 100)}`);
        throw err as Error;
      }
    }

    return outer;
  }

  /**
   * 判断字符串是否为合法的 base64 文本
   * 用于区分「响应整体被加密」与「响应是格式异常的明文」两种情况
   */
  private static isBase64(text: string): boolean {
    if (text.length === 0) {
      return false;
    }
    let pattern: RegExp = /^[A-Za-z0-9+/]+={0,2}$/;
    return pattern.test(text);
  }

  /**
   * 构建官方 fetchPost 同款 multipart/form-data body
   */
  private static buildMultipartBody(params: Record<string, string>, boundary: string): string {
    let parts: string[] = [];
    let keys = Object.keys(params);
    for (let i = 0; i < keys.length; i++) {
      let key = keys[i];
      parts.push(`--${boundary}\r\n` +
        `Content-Disposition: form-data; name="${key}"\r\n\r\n` +
        `${params[key]}\r\n`);
    }
    parts.push(`--${boundary}--\r\n`);
    return parts.join('');
  }

  /**
   * 构建 form-urlencoded body
   */
  private static buildFormBody(params: Record<string, string>): string {
    let parts: string[] = [];
    let keys = Object.keys(params);
    for (let i = 0; i < keys.length; i++) {
      let k = keys[i];
      parts.push(encodeURIComponent(k) + '=' + encodeURIComponent(params[k]));
    }
    return parts.join('&');
  }

  /**
   * 构建图片 URL
   * 使用 DomainManager 获取最佳图片域名
   */
  getImageUrl(imgName: string, photoId: string | number): string {
    let baseUrl = this.getImageBaseUrl();
    return `${baseUrl}/media/photos/${photoId}/${imgName}`;
  }

  /**
   * 获取图片 URL（带后缀探测）
   */
  getImageUrlWithSuffix(imgName: string, photoId: string | number, suffix: string = '.jpg'): string {
    let baseUrl = this.getImageBaseUrl();
    return `${baseUrl}/media/photos/${photoId}/${imgName}${suffix}`;
  }

  // ─── 清理 ───

  /** 释放资源（关闭后台探活定时器） */
  destroy(): void {
    this.domainManager.shutdown();
  }
}
