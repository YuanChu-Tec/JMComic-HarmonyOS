import { bundleManager } from '@kit.AbilityKit';
import { HttpClient } from '../network/HttpClient';
import { CacheManager } from './CacheManager';

/**
 * 版本更新管理
 *
 * 职责：
 * - 读取本机已安装版本（bundleManager）
 * - 拉取 GitHub 最新 Release 版本号
 * - 版本号比较，判断是否有新版本
 *
 * 被 EntryAbility（启动检查 + 弹窗）和 AboutPage（版本展示）共用，
 * 避免版本逻辑在多处重复。
 *
 * ── 版本号规范（务必遵守，否则更新判断会失效）──
 * - GitHub Release tag 严格使用 vX.Y.Z（X/Y/Z 纯数字），去掉 v 后必须与
 *   AppScope/app.json5 的 versionName 完全一致
 * - 禁止 release-1.0.9 / JMComic_1.0.9 之类前后缀
 * - 预发布一律标记为 GitHub pre-release，/releases/latest 接口会自动跳过
 * - 发版流程：先改 app.json5 的 versionName + versionCode → 打同名 tag → 发 Release
 *
 * ── 容错策略 ──
 * 版本号一律经 normalizeVersion() 提取第一段 x.y.z；解析不出则视为空，
 * isNewer() 直接返回 false —— 宁可不提示，也不基于脏数据误提示。
 */

/** Releases 页面（供用户点击跳转下载） */
export const RELEASES_PAGE_URL: string = 'https://github.com/YuanChu-Tec/JMComic-HarmonyOS/releases/latest';

/** GitHub 最新 Release 接口 */
const LATEST_RELEASE_API: string = 'https://api.github.com/repos/YuanChu-Tec/JMComic-HarmonyOS/releases/latest';

interface GitHubRelease {
  tag_name: string;
  name: string;
}

/** 版本检查缓存：成功时刷新版本号，命中限流时记录冷却截止时间 */
interface VersionCheckCache {
  version: string;
  checkedAt: number;
  rateLimitedUntil: number;
}

export class UpdateManager {
  private static instance: UpdateManager | null = null;
  private static readonly CACHE_KEY: string = 'pref_latest_version_check';
  /** 成功拉取后 6 小时内不重复请求 GitHub API */
  private static readonly CACHE_TTL_MS: number = 6 * 60 * 60 * 1000;
  /** 403 限流后 10 分钟内不再打 API，失败后 1 分钟冷却 */
  private static readonly RATE_LIMIT_COOLDOWN_MS: number = 10 * 60 * 1000;
  private static readonly FAIL_COOLDOWN_MS: number = 60 * 1000;
  private rateLimited: boolean = false;

  static getInstance(): UpdateManager {
    if (UpdateManager.instance === null) {
      UpdateManager.instance = new UpdateManager();
    }
    return UpdateManager.instance;
  }

  /** 本机已安装版本（已归一化），读取失败或格式非法返回空串 */
  getCurrentVersion(): string {
    try {
      let info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      return this.normalizeVersion(info.versionName);
    } catch (err) {
      console.error('[UpdateManager] 读取当前版本失败: ' + JSON.stringify(err));
      return '';
    }
  }

  /** 最近一次拉取是否命中 GitHub API 限流（供页面区分提示） */
  wasRateLimited(): boolean {
    return this.rateLimited;
  }

  /** 拉取最新版本号（已归一化）；限流/失败时回退缓存，冷却期内不重复打 API */
  async fetchLatestVersion(): Promise<string> {
    let cache = await this.loadCache();
    let now = Date.now();
    if (now < cache.rateLimitedUntil) {
      this.rateLimited = true;
      return cache.version;
    }
    if (cache.version.length > 0 && now - cache.checkedAt < UpdateManager.CACHE_TTL_MS) {
      this.rateLimited = false;
      return cache.version;
    }
    try {
      let body = await HttpClient.getWithOptions(LATEST_RELEASE_API, {
        headers: { 'Accept': 'application/vnd.github+json' },
        retries: 1,
        // 第三方 API：不带 JM App 头，也不带 JM 会话 Cookie
        withAppHeaders: false,
        withCookies: false,
        connectTimeout: 10000,
        readTimeout: 10000,
        maxLimit: 512 * 1024,
      });
      let data = JSON.parse(body) as GitHubRelease;
      let version = this.normalizeVersion(data.tag_name || data.name || '');
      this.rateLimited = false;
      await this.saveCache({ version: version, checkedAt: Date.now(), rateLimitedUntil: 0 });
      return version;
    } catch (err) {
      let raw = (err as Error).message || '';
      let limited = raw.includes('403') || raw.toLowerCase().includes('rate limit');
      this.rateLimited = limited;
      console.error('[UpdateManager] 获取最新版本失败: ' + JSON.stringify(err));
      await this.saveCache({
        version: cache.version,
        checkedAt: cache.checkedAt,
        rateLimitedUntil: Date.now() + (limited
          ? UpdateManager.RATE_LIMIT_COOLDOWN_MS : UpdateManager.FAIL_COOLDOWN_MS)
      });
      return cache.version;
    }
  }

  private async loadCache(): Promise<VersionCheckCache> {
    try {
      let cache = await CacheManager.getInstance();
      let raw = cache.getStringPref(UpdateManager.CACHE_KEY, '');
      if (raw.length > 0) {
        let parsed = JSON.parse(raw) as VersionCheckCache;
        return {
          version: parsed.version || '',
          checkedAt: Number(parsed.checkedAt) || 0,
          rateLimitedUntil: Number(parsed.rateLimitedUntil) || 0
        };
      }
    } catch (err) {
      console.warn('[UpdateManager] 读取版本缓存失败: ' + JSON.stringify(err));
    }
    return { version: '', checkedAt: 0, rateLimitedUntil: 0 };
  }

  private async saveCache(cache: VersionCheckCache): Promise<void> {
    try {
      let manager = await CacheManager.getInstance();
      manager.putStringPref(UpdateManager.CACHE_KEY, JSON.stringify(cache));
    } catch (err) {
      console.warn('[UpdateManager] 写入版本缓存失败: ' + JSON.stringify(err));
    }
  }

  /**
   * 归一化版本号：从任意字符串中抽出第一段 x.y.z（要求至少两段）
   * 'v1.0.9' / 'release-1.0.9' / 'JMComic_1.0.9' → '1.0.9'
   * 解析不出返回空串，调用方按"无版本"处理（不提示更新）
   */
  normalizeVersion(raw: string): string {
    if (!raw) {
      return '';
    }
    let matched = raw.match(/\d+(?:\.\d+)+/);
    if (!matched) {
      console.warn(`[UpdateManager] 无法解析版本号: ${raw}`);
      return '';
    }
    return matched[0];
  }

  /** 是否存在新版本；任一版本号为空（含解析失败）时返回 false */
  isNewer(latest: string, current: string): boolean {
    if (!latest || !current) {
      return false;
    }
    return this.compareVersion(latest, current) > 0;
  }

  /** 比较版本号：1 表示 a>b，0 表示相等，-1 表示 a<b */
  compareVersion(a: string, b: string): number {
    let pa: string[] = a.split('.');
    let pb: string[] = b.split('.');
    let len: number = Math.max(pa.length, pb.length);
    for (let i = 0; i < len; i++) {
      let na: number = parseInt(pa[i] ? pa[i] : '0') || 0;
      let nb: number = parseInt(pb[i] ? pb[i] : '0') || 0;
      if (na > nb) {
        return 1;
      }
      if (na < nb) {
        return -1;
      }
    }
    return 0;
  }
}
