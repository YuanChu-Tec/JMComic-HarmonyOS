/**
 * 通用数据读取层：所有数据的读取都走这里。
 *
 * 页面只说"读这个 key"，不需要知道：本地有没有、要不要联网、怎么落库。
 * 具体每种数据怎么读本地、怎么拉网络、怎么落库，由注册进来的 DataProvider 负责。
 *
 * 严格约定：网络只落库，页面拿到的数据一律来自 readLocal。
 */

/** 所有可读数据类型的统一标记接口 */
export interface DataEntry {
}

/** 读取策略 */
export enum DataPolicy {
  /** 本地从来没有 → 必须下载；已有本地不重复下载 */
  LoadIfMissing = 0,
  /** 已有本地不需要刷新 → 只读本地，不联网（本地没有返回 null） */
  LocalOnly = 1,
  /** 已有本地需要刷新 → 立即返回本地，后台下载后通知（首选） */
  Refresh = 2,
  /**
   * 强制下载并阻塞等待读回后才返回。
   *
   * 最次策略，尽可能不用：它会让页面等待网络，破坏"立即显示本地"的体验。
   * 只在"旧数据不可接受、必须拿到服务器最新值才能继续"的场景才用。
   */
  RefreshBlocking = 3
}

/**
 * 数据提供者：一种数据类型的本地/网络/落库规则。
 * 由各数据模块实现并注册，页面不直接接触。
 */
export interface DataProvider {
  /** 数据类型名，用作注册 key，例如 "searchFeed" / "albumDetail" */
  readonly type: string;

  /** 从本地读；没有返回 null */
  readLocal(key: string): Promise<DataEntry | null>;

  /**
   * 联网拉取并落库，不返回数据。
   * 页面拿到的数据一律由 DataRepository 在 fetch 后 readLocal 读回。
   */
  fetch(key: string): Promise<void>;
}

/** 单个缓存项 */
interface CacheEntry {
  data: DataEntry;
  cachedAt: number;
}

/** 数据更新回调：后台下载完成、本地已更新后触发 */
export type DataChangeCallback = (data: DataEntry) => void;

/**
 * 通用数据仓库（单例）。
 */
export class DataRepository {
  private static instance: DataRepository | null = null;
  private providers: Map<string, DataProvider> = new Map<string, DataProvider>();
  private cache: Map<string, CacheEntry> = new Map<string, CacheEntry>();
  private listeners: Map<string, Array<DataChangeCallback>> =
    new Map<string, Array<DataChangeCallback>>();
  /** 同一 key 正在进行的「拉取+读回」任务：并发请求合并为一次网络请求 */
  private inFlight: Map<string, Promise<DataEntry | null>> =
    new Map<string, Promise<DataEntry | null>>();

  static getInstance(): DataRepository {
    if (DataRepository.instance === null) {
      DataRepository.instance = new DataRepository();
    }
    return DataRepository.instance;
  }

  /** 注册一种数据类型的提供者 */
  register(provider: DataProvider): void {
    this.providers.set(provider.type, provider);
  }

  /** 订阅某个数据的更新（刷新完成后回调新数据） */
  subscribe(type: string, key: string, callback: DataChangeCallback): void {
    let k = `${type}:${key}`;
    let list = this.listeners.get(k);
    if (list === undefined) {
      list = [];
      this.listeners.set(k, list);
    }
    list.push(callback);
  }

  /** 取消订阅 */
  unsubscribe(type: string, key: string, callback: DataChangeCallback): void {
    let list = this.listeners.get(`${type}:${key}`);
    if (list === undefined) {
      return;
    }
    let idx = list.indexOf(callback);
    if (idx >= 0) {
      list.splice(idx, 1);
    }
  }

  /**
   * 读一个数据。
   * @param type   数据类型，对应注册的 provider.type
   * @param key    数据标识，格式由 provider 解释
   * @param policy 读取策略
   * @returns 本地读回的数据；本地和网络都没有时返回 null
   */
  async get<T extends DataEntry>(type: string, key: string, policy: DataPolicy): Promise<T | null> {
    let provider = this.providers.get(type);
    if (provider === undefined) {
      console.error(`[DataRepository] no provider for type: ${type}`);
      return null;
    }

    let cacheKey = `${type}:${key}`;
    let entry = this.cache.get(cacheKey);

    // LocalOnly：已有本地直接返回，不联网；本地没有也直接返回 null
    if (policy === DataPolicy.LocalOnly) {
      if (entry !== undefined) {
        return entry.data as T;
      }
      let localOnly = await provider.readLocal(key);
      if (localOnly !== null) {
        this.cache.set(cacheKey, { data: localOnly, cachedAt: Date.now() } as CacheEntry);
      }
      return localOnly as T | null;
    }

    // LoadIfMissing：以本地（RDB）为准，绕过内存缓存。
    // 页面可能在调用前刚清过 RDB（过期重拉、切收藏夹等），命中热内存缓存会把
    // 已作废的旧快照原样返回，表现为"清了库还是旧数据"。内存缓存只在 readLocal
    // 读回后回填，用作后续 LocalOnly/Refresh 的加速。
    if (policy === DataPolicy.LoadIfMissing) {
      let local = await provider.readLocal(key);
      if (local !== null) {
        this.cache.set(cacheKey, { data: local, cachedAt: Date.now() } as CacheEntry);
        return local as T;
      }
      let fetched = await this.startFetch(provider, type, key, cacheKey);
      return fetched as T | null;
    }

    // RefreshBlocking：阻塞下载，读回后才返回（最次策略，尽可能不用）
    if (policy === DataPolicy.RefreshBlocking) {
      let fetched = await this.startFetch(provider, type, key, cacheKey);
      return fetched as T | null;
    }

    // Refresh：前提是本地已有。本地有 → 立即返回 + 后台下载；
    // 本地没有（调用方用错策略）→ 退化为阻塞下载，不返回空数据给页面
    let local = entry !== undefined ? entry.data : await provider.readLocal(key);

    if (local === null) {
      let fetched = await this.startFetch(provider, type, key, cacheKey);
      return fetched as T | null;
    }

    // 本地已有：先写入缓存，保证订阅回调里的 peek 能读到当前快照
    if (entry === undefined) {
      this.cache.set(cacheKey, { data: local, cachedAt: Date.now() } as CacheEntry);
    }
    this.refreshInBackground(provider, type, key, cacheKey);
    return local as T;
  }

  /** 只读内存缓存，不触发任何加载；没有返回 null */
  peek<T extends DataEntry>(type: string, key: string): T | null {
    let entry = this.cache.get(`${type}:${key}`);
    return entry !== undefined ? entry.data as T : null;
  }

  /** 清掉某个数据的内存缓存 */
  clear(type: string, key: string): void {
    this.cache.delete(`${type}:${key}`);
  }

  /** 清掉某类型的全部内存缓存 */
  clearType(type: string): void {
    let prefix = `${type}:`;
    for (let k of Array.from(this.cache.keys())) {
      if (k.startsWith(prefix)) {
        this.cache.delete(k);
      }
    }
  }

  /** 清掉全部内存缓存 */
  clearAll(): void {
    this.cache.clear();
  }

  /** 后台刷新：fetch（只落库）→ readLocal 读回 → 更新缓存 → 通知订阅者 */
  private async refreshInBackground(
    provider: DataProvider,
    type: string,
    key: string,
    cacheKey: string
  ): Promise<void> {
    try {
      await this.startFetch(provider, type, key, cacheKey);
    } catch (err) {
      console.error(`[DataRepository] refresh failed: ${cacheKey}`, JSON.stringify(err));
    }
  }

  /**
   * 发起（或合并进）一次「拉取 + 读回」任务。
   * 同一 key 并发调用只触发一次 provider.fetch，后来者共享同一次结果；
   * fetch 抛错向所有等待方原样传播；无论成败，结束后移除在途标记。
   */
  private startFetch(
    provider: DataProvider,
    type: string,
    key: string,
    cacheKey: string
  ): Promise<DataEntry | null> {
    let pending = this.inFlight.get(cacheKey);
    if (pending !== undefined) {
      return pending;
    }
    let task = this.fetchAndRead(provider, type, key, cacheKey);
    this.inFlight.set(cacheKey, task);
    return task;
  }

  /** 联网拉取并读回：成功则回填内存缓存并通知订阅者 */
  private async fetchAndRead(
    provider: DataProvider,
    type: string,
    key: string,
    cacheKey: string
  ): Promise<DataEntry | null> {
    try {
      await provider.fetch(key);
      // 结构上保证：网络只落库，页面拿到的永远是 readLocal 读回的数据
      let stored = await provider.readLocal(key);
      if (stored !== null) {
        this.cache.set(cacheKey, { data: stored, cachedAt: Date.now() } as CacheEntry);
        this.notify(type, key, stored);
      }
      return stored;
    } finally {
      this.inFlight.delete(cacheKey);
    }
  }

  private notify(type: string, key: string, data: DataEntry): void {
    let list = this.listeners.get(`${type}:${key}`);
    if (list === undefined) {
      return;
    }
    for (let cb of list.slice()) {
      cb(data);
    }
  }
}
