import { HttpClient } from './HttpClient';
import { DomainManager } from './DomainManager';
import { CryptoUtils } from '../common/CryptoUtils';
import { ComicLibrary } from '../services/ComicLibrary';
import { AppError } from '../common/AppError';
import {
  DOMAIN_API_LIST,
  DOMAIN_IMAGE_LIST,
  PROT,
  API_SEARCH,
  API_ALBUM,
  API_CHAPTER,
  API_SCRAMBLE,
  API_CATEGORIES_FILTER,
  API_FAVORITE,
  API_FAVORITE_FOLDER,
  API_SETTING,
  API_LOGIN,
  API_FORUM,
  API_COMMENT,
  API_WATCH_LIST,
  PAGE_SIZE_SEARCH,
  PAGE_SIZE_FAVORITE,
  IMAGE_SUFFIX_LIST,
  APP_HEADERS_IMAGE,
  APP_TOKEN_SECRET,
  APP_TOKEN_SECRET_2,
  APP_VERSION,
  DEFAULT_RETRY_TIMES,
} from '../common/Constants';
import {
  JmApiResponse,
  JmAlbumDetail,
  JmPromoteSection,
  SearchResultData,
  AlbumDetailData,
  PictureData,
  JmImageInfo,
  FavoritePageData,
  FavoriteActionResult,
  JmUserData,
  CommentPageData,
  CommentInfoRaw,
  SendCommentData,
  WatchListData,
  RespJmAlbumInfo,
} from '../models/dto/ApiDto';
import { FavoriteFolderType, UserSession } from '../models/Album';

/**
 * API 服务层
 * 封装所有 JMComic API 调用
 * 对应 Python 项目中的 JmApiClient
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
   * 对应 Python: JmApiClient.ensure_have_cookies() -> setting()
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
      let ts = CryptoUtils.timestamp();
      let headers = await this.buildTokenHeaders(ts);
      
      console.info(`[ApiService] 调用 /setting 接口, ts=${ts}, ` +
        `tokenLength=${(headers['token'] ?? '').length}, tokenparam=${headers['tokenparam'] ?? ''}`);
      // 调用 /setting 接口获取初始 cookies
      let respStr = await this.requestApi(API_SETTING, 'GET', null, headers);
      
      console.info(`[ApiService] /setting 响应长度: ${respStr.length}, 前100字符: ${respStr.substring(0, 100)}`);
      // setting 响应也是加密的，需要解密
      let resp = await this.decryptResponse<Record<string, Object>>(respStr, ts);
      
      console.info(`[ApiService] /setting 解密后 code=${resp.code}, message=${resp.message}`);
      
      if (resp.code === 200) {
        console.info('[ApiService] ✓ 初始化成功，已获取服务器配置');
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
   * 这个方法是所有 API 调用的统一入口，对应 Java RetryAndDomainRedirectInterceptor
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
          if (path === API_LOGIN) {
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
      if (path === API_LOGIN) {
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
   * 对应 QT: GetSearchReq2 — GET /search?search_query=xxx&page=N&o=mr&t=a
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
    time: string = 'a'
  ): Promise<JmApiResponse<SearchResultData>> {
    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts);

    let queryParams: Record<string, string> = {};
    queryParams['main_tag'] = '0';
    queryParams['search_query'] = keyword;
    queryParams['page'] = page.toString();
    queryParams['o'] = order || 'mr';
    queryParams['t'] = time || 'a';
    let queryString = ApiService.buildFormBody(queryParams);

    let path = `${API_SEARCH}?${queryString}`;

    let respStr = await this.requestApi(path, 'GET', null, headers);
    return await this.decryptResponse<SearchResultData>(respStr, ts);
  }

  /**
   * 获取首页推荐分类列表
   * 对应 QT: GetIndexInfoReq2 — GET /promote?page=0
   *
   * 返回数据结构: [{title: "最新上传", content: [JmAlbumInfo, ...]}, ...]
   */
  async getPromote(page: number = 0): Promise<JmApiResponse<JmPromoteSection[]>> {
    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts);

    let path = `/promote?page=${page}`;

    let respStr = await this.requestApi(path, 'GET', null, headers);
    return await this.decryptResponse<JmPromoteSection[]>(respStr, ts);
  }

  /**
   * 获取最新上传列表
   * 对应 QT: GetLatestInfoReq2 — GET /latest?page=0
   */
  async getLatest(page: number = 0): Promise<JmApiResponse<RespJmAlbumInfo[]>> {
    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts);

    let path = `/latest?page=${page}`;

    let respStr = await this.requestApi(path, 'GET', null, headers);
    return await this.decryptResponse<RespJmAlbumInfo[]>(respStr, ts);
  }

  /**
   * 获取分类列表 (首页推荐)
   * 对应 QT: GetSearchCategoryReq2 — GET /categories/filter/?c=0&page=N&o=mr
   *
   * @param category 分类标识
   * @param order 排序方式
   * @param page 页码
   */
  async getCategoryList(
    category: string = '0',
    order: string = 'mr',
    page: number = 1
  ): Promise<JmApiResponse<SearchResultData>> {
    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts);

    let queryParams: Record<string, string> = {};
    queryParams['page'] = page.toString();
    queryParams['order'] = '';
    queryParams['o'] = order;
    if (category && category !== '0') {
      queryParams['c'] = category;
    }
    let queryString = ApiService.buildFormBody(queryParams);

    let path = `${API_CATEGORIES_FILTER}?${queryString}`;

    let respStr = await this.requestApi(path, 'GET', null, headers);
    return await this.decryptResponse<SearchResultData>(respStr, ts);
  }

  // ─── Album 详情 ───

  /**
   * 获取 Album 详情
   * 对应 QT: GetBookInfoReq2 — GET /album/?comicName=&id=xxx
   *
   * @param albumId Album ID
   */
  async getAlbumDetail(albumId: number): Promise<JmApiResponse<JmAlbumDetail>> {
    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts);

    let queryParams: Record<string, string> = {};
    queryParams['id'] = albumId.toString();
    let queryString = ApiService.buildFormBody(queryParams);

    let path = `${API_ALBUM}?${queryString}`;

    let respStr = await this.requestApi(path, 'GET', null, headers);
    return await this.decryptResponse<JmAlbumDetail>(respStr, ts);
  }

  // ─── 图片/章节 ───

  /**
   * 获取章节的图片列表
   * 对应 QT: GetBookEpsInfoReq2 — GET /chapter/?comicName=&skip=&id=xxx
   * 对应 QT: GetBookEpsScrambleReq2 — GET /chapter_view_template/?id=xxx&mode=vertical&page=0&app_img_shunt=NaN
   *
   * 正确流程：
   * 1. GET /chapter?id=xxx → 获取图片文件名等元数据
   * 2. GET /chapter_view_template?id=xxx&mode=vertical&page=0&app_img_shunt=NaN → 从 HTML 提取 scramble_id
   * 3. 用 scramble_id + imageDomain 构建正确的图片 URL
   *
   * @param photoId photo_id
   * @param scrambleId scramble_id（从 album detail 预取，作为 fallback）
   */
  async getChapterPictures(photoId: string, scrambleId: number): Promise<PictureData> {
    // ── 步骤 1: GET /chapter 获取图片元数据 ──
    // 对应 QT: GetBookEpsInfoReq2 — GET /chapter/?comicName=&skip=&id={epsId}
    let ts1 = CryptoUtils.timestamp();
    let headers1 = await this.buildTokenHeaders(ts1);

    let chapterParams: Record<string, string> = {};
    chapterParams['comicName'] = '';
    chapterParams['skip'] = '';
    chapterParams['id'] = photoId;
    let chapterQuery = ApiService.buildFormBody(chapterParams);
    let chapterPath = `${API_CHAPTER}/?${chapterQuery}`;

    let chapterResp = await this.requestApi(chapterPath, 'GET', null, headers1);
    // /chapter 解密后是扁平结构: {id, name, series_id, series, tags, images: ["f1.webp", ...]}
    // 不能用 PictureData 泛型，直接按 Record 解析
    let apiResp = await this.decryptResponse<Record<string, Object>>(chapterResp, ts1);

    if (apiResp.code !== 200) {
      throw new Error(`获取章节失败: code=${apiResp.code}, msg=${apiResp.message}`);
    }
    let raw = apiResp.data;
    if (!raw) {
      throw new Error('章节数据为空，photoId=' + photoId);
    }

    // ── 步骤 2: GET /chapter_view_template 获取 scramble_id ──
    // 该接口使用 APP_TOKEN_SECRET_2 密钥
    let ts2 = CryptoUtils.timestamp();
    let headers2 = await this.buildTokenHeaders(ts2, APP_TOKEN_SECRET_2);

    let fetchedScrambleId: number = scrambleId;
    try {
      let scrambleParams: Record<string, string> = {};
      scrambleParams['id'] = photoId;
      scrambleParams['mode'] = 'vertical';
      scrambleParams['page'] = '0';
      scrambleParams['app_img_shunt'] = 'NaN';
      let scrambleQuery = ApiService.buildFormBody(scrambleParams);
      let scramblePath = `${API_SCRAMBLE}?${scrambleQuery}`;

      let scrambleHtml = await this.requestApi(scramblePath, 'GET', null, headers2);
      // 从 HTML 中提取 var scramble_id = 220980;
      let regex = /var scramble_id = (\d+);/;
      let match = scrambleHtml.match(regex);
      if (match && match[1]) {
        fetchedScrambleId = parseInt(match[1]);
        console.info(`[ApiService] fetched scramble_id=${fetchedScrambleId} for photo=${photoId}`);
      } else {
        console.warn(`[ApiService] scramble_id not found in HTML, using fallback=${scrambleId}`);
      }
    } catch (err) {
      console.error(`[ApiService] fetch scramble_id failed: ${JSON.stringify(err)}, using fallback=${scrambleId}`);
    }

    // ── 步骤 3: 构建正确的图片 URL ──
    // images 是文件名字符串数组: ["00001.webp", "00002.webp", ...]
    let imageBaseUrl = this.getImageBaseUrl();
    let rawImages: string[] = raw['images'] as string[] || [];
    let photoName: string = (raw['name'] as string) || '';

    let jmImages: JmImageInfo[] = [];
    for (let filename of rawImages) {
      let imgUrl = `${imageBaseUrl}/media/photos/${photoId}/${filename}`;
      jmImages.push({
        img_name: filename,
        img_url: imgUrl,
        download_url: imgUrl,
      });
    }

    // 封装为 PictureData 返回
    return {
      pictures: {
        id: parseInt(photoId) || 0,
        photo_id: photoId,
        name: photoName,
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

  // ─── 收藏系统 ───

  /**
   * 获取收藏夹分页数据
   * 对应 Java: JmApiClient.getFavorites(FavoriteQuery)
   * 对应 Python: JmApiClient.favorite_folder()
   *
   * API: GET /favorite?page=N&folder_id=N&o=mr|mp (需要登录 cookies)
   *
   * @param page 页码（从1开始）
   * @param folderId 收藏夹ID，'0'表示全部
   * @param order 排序方式：'mr' 按收藏时间，'mp' 按更新时间
   * @returns 收藏夹一页数据
   */
  async getFavorites(page: number = 1, folderId: string = '0', order: string = 'mr'): Promise<JmApiResponse<FavoritePageData>> {
    return await this.callWithRelogin<JmApiResponse<FavoritePageData>>(async (): Promise<JmApiResponse<FavoritePageData>> => {
      let ts = CryptoUtils.timestamp();
      let headers = await this.buildTokenHeaders(ts);

      let path = `${API_FAVORITE}?page=${page}&folder_id=${folderId}&o=${order}`;
      let respStr = await this.requestApi(path, 'GET', null, headers);
      return await this.decryptResponse<FavoritePageData>(respStr, ts);
    }, (r: JmApiResponse<FavoritePageData>): boolean => ApiService.isAuthExpiredResp(r));
  }

  /**
   * 切换收藏状态（收藏/取消收藏）
   * 服务端自动判断：已收藏则取消，未收藏则添加
   *
   * API: POST /favorite  body: aid=albumId
   * 对应 Java: JmApiClient.toggleAlbumFavorite()
   * 对应 Python: JmApiClient.add_favorite_album()
   *
   * @param albumId 本子ID
   * @returns 操作结果 {status: "ok", msg: "..."}
   */
  async toggleFavorite(albumId: string): Promise<FavoriteActionResult> {
    let resp = await this.callWithRelogin<JmApiResponse<FavoriteActionResult>>(async (): Promise<JmApiResponse<FavoriteActionResult>> => {
      let ts = CryptoUtils.timestamp();
      let headers = await this.buildTokenHeaders(ts);

      let bodyParams: Record<string, string> = {};
      bodyParams['aid'] = albumId;
      let body = ApiService.buildFormBody(bodyParams);

      let respStr = await this.postWriteOnce(API_FAVORITE, body, headers,
        '网络异常，收藏状态可能已变化，请刷新确认后再重试');
      return await this.decryptResponse<FavoriteActionResult>(respStr, ts);
    }, (r: JmApiResponse<FavoriteActionResult>): boolean => ApiService.isAuthExpiredResp(r));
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
    return await this.callWithRelogin<JmApiResponse<WatchListData>>(async (): Promise<JmApiResponse<WatchListData>> => {
      let ts = CryptoUtils.timestamp();
      let headers = await this.buildTokenHeaders(ts);

      let path = `${API_WATCH_LIST}?page=${page}`;
      let respStr = await this.requestApi(path, 'GET', null, headers);
      return await this.decryptResponse<WatchListData>(respStr, ts);
    }, (r: JmApiResponse<WatchListData>): boolean => ApiService.isAuthExpiredResp(r));
  }

  /**
   * 删除单条观看记录
   *
   * API: POST /watch_list，表单参数 id（官方 App watchListUpdate thunk 同款契约）
   * 接口来源：官方客户端 v2.1.14 JS bundle 静态逆向（2026-11-22）
   * 注意：接口一次只删一条，批量删除由调用方循环本方法
   *
   * @param albumId 作品ID（字符串形式，与列表项 id 对应）
   */
  async deleteWatchRecord(albumId: string): Promise<void> {
    let resp = await this.callWithRelogin<JmApiResponse<WatchListData>>(async (): Promise<JmApiResponse<WatchListData>> => {
      let ts = CryptoUtils.timestamp();
      let headers = await this.buildTokenHeaders(ts);

      let params: Record<string, string> = {};
      params['id'] = albumId;
      let body = ApiService.buildFormBody(params);

      let respStr = await this.postWriteOnce(API_WATCH_LIST, body, headers,
        '网络异常，观看记录可能已删除，请刷新确认后再重试');
      return await this.decryptResponse<WatchListData>(respStr, ts);
    }, (r: JmApiResponse<WatchListData>): boolean => ApiService.isAuthExpiredResp(r));
    if (resp.code !== 200) {
      throw new Error(resp.message || '删除观看记录失败');
    }
  }

  /**
   * 管理收藏夹（新建/重命名/移动/删除文件夹）
   *
   * API: POST /favorite_folder
   * 对应 Java: JmApiClient.manageFavoriteFolder()
   *
   * @param type       操作类型：add/edit/move/del
   * @param folderId   文件夹ID
   * @param folderName 文件夹名称（add/edit时需要）
   * @param albumId    本子ID（move时需要）
   * @returns 操作结果
   */
  async manageFavoriteFolder(
    type: FavoriteFolderType,
    folderId: string = '',
    folderName: string = '',
    albumId: string = ''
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
    let resp = await this.callWithRelogin<JmApiResponse<FavoriteActionResult>>(async (): Promise<JmApiResponse<FavoriteActionResult>> => {
      let ts = CryptoUtils.timestamp();
      let headers = await this.buildTokenHeaders(ts);

      let params: Record<string, string> = {};
      params['type'] = type;
      if (folderId) {
        params['folder_id'] = folderId;
      }
      if (folderName) {
        params['folder_name'] = folderName;
      }
      if (albumId) {
        params['aid'] = albumId;
      }

      let body = ApiService.buildFormBody(params);
      let respStr = await this.postWriteOnce(API_FAVORITE_FOLDER, body, headers,
        `网络异常，${actionText}可能已生效，请刷新确认后再重试`);
      return await this.decryptResponse<FavoriteActionResult>(respStr, ts);
    }, (r: JmApiResponse<FavoriteActionResult>): boolean => ApiService.isAuthExpiredResp(r));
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
    return await this.manageFavoriteFolder(FavoriteFolderType.MOVE, folderId, '', albumId);
  }

  // ─── 登录系统 ───

  /**
   * 用户登录
   * 对应 Python: JmApiClient.login() — App API 版本
   * 对应 QT: LoginReq2 — POST /login {username, password}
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

    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts);

    let bodyParams: Record<string, string> = {};
    bodyParams['username'] = username;
    bodyParams['password'] = password;
    let body = ApiService.buildFormBody(bodyParams);

    console.info(`[ApiService] 准备登录, username=${username}, ts=${ts}`);
    // token 不落日志，只记录长度与版本参数
    console.info(`[ApiService] 登录 headers: tokenLength=${(headers['token'] ?? '').length}, ` +
      `tokenparam=${headers['tokenparam'] ?? ''}, auth=${headers['Authorization'] ? 'yes' : 'no'}`);
    // 密码不落日志：只记录账号与长度，避免明文凭据泄露
    console.info(`[ApiService] 登录 body: username=${username}, passwordLength=${password.length}`);
    console.info(`[ApiService] 当前 cookies 长度: ${cookiesStr.length}`);
    
    let respStr = await this.requestApi(API_LOGIN, 'POST', body, headers);

    console.info(`[ApiService] 登录响应长度: ${respStr.length}`);
    
    // login 响应也是加密的（双层结构），需要解密
    let resp = await this.decryptResponse<JmUserData>(respStr, ts);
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
    this.userSession.logout();
    HttpClient.deleteCookie('AVS');
    AppStorage.setOrCreate('isLoggedIn', false);
    console.info('[ApiService] logout');
  }

  // ─── 评论系统 ───

  /**
   * 获取评论列表
   * 对应 QT: GetCommentReq2 — GET /forum?mode=manhua&aid=xxx&page=N
   *
   * @param mode 评论模式: all(所有)/manhua(漫画)/chat(闲聊)
   * @param albumId 漫画ID (可选，指定漫画时传入)
   * @param page 页码 (从1开始)
   * @returns 评论列表和总数
   */
  async getComments(mode: string = 'manhua', albumId: string = '', page: number = 1): Promise<CommentPageData> {
    let ts = CryptoUtils.timestamp();
    let headers = await this.buildTokenHeaders(ts);

    let queryParams: Record<string, string> = {};
    queryParams['mode'] = mode;
    if (albumId) {
      queryParams['aid'] = albumId;
    }
    queryParams['page'] = page.toString();
    let queryString = ApiService.buildFormBody(queryParams);

    let path = `${API_FORUM}?${queryString}`;
    let respStr = await this.requestApi(path, 'GET', null, headers);

    // 评论接口也是加密响应
    let resp = await this.decryptResponse<CommentPageData>(respStr, ts);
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
   * 对应 QT: GetMyCommentReq2 — GET /forum?mode=undefined&uid=xxx&page=N
   *
   * @param uid 用户ID
   * @param page 页码
   */
  async getMyComments(uid: string, page: number = 1): Promise<CommentPageData> {
    return this.getComments('undefined', '', page);
  }

  /**
   * 发送评论
   * 对应 QT: SendCommentReq2 — POST /comment {comment, aid, comment_id}
   *
   * @param albumId 漫画ID
   * @param comment 评论内容
   * @param commentId 父评论ID (可选，回复时传入)
   */
  async sendComment(albumId: string, comment: string, commentId: string = ''): Promise<string> {
    let resp = await this.callWithRelogin<JmApiResponse<SendCommentData>>(async (): Promise<JmApiResponse<SendCommentData>> => {
      let ts = CryptoUtils.timestamp();
      let headers = await this.buildTokenHeaders(ts);

      let bodyParams: Record<string, string> = {};
      bodyParams['comment'] = comment;
      bodyParams['aid'] = albumId;
      // /comment 必须带 comment_id；省略会被服务端判为 Bad ID（Java 参考同样传 0）
      bodyParams['comment_id'] = commentId || '0';
      let body = ApiService.buildFormBody(bodyParams);
      console.info(`[sendComment] request aid=${albumId}, commentLength=${comment.length}, ` +
        `commentId=${commentId || '0'}, authHeader=${headers['Authorization'] ? 'yes' : 'no'}`);

      // 评论是非幂等写操作：超时/网络中断不自动换域重发，避免服务端重复留言
      let respStr: string = await this.postWriteOnce(API_COMMENT, body, headers,
        '网络超时，评论可能已发送，请刷新评论确认后再重试');
      console.info(`[sendComment] raw resp: ${respStr.substring(0, 600)}`);
      return await this.decryptResponse<SendCommentData>(respStr, ts);
    }, (r: JmApiResponse<SendCommentData>): boolean => ApiService.isAuthExpiredResp(r));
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

  // ─── 辅助方法 ───

  /**
   * 构建带 token/tokenparam 的请求头
   * 对应 QT: ServerReq.GetHeader()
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
      // 本端是 x-www-form-urlencoded 登录流；服务端需要它才下发 jwttoken（官方 FormData 流可不带）
      'version': APP_VERSION,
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
   * 对应 QT: v = json.loads(response); result = ParseData(v.get("data"))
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
