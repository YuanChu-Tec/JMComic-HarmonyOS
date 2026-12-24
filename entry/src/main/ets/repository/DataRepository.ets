/**
 * 唯一的取数入口：页面只给 key + 读取策略，不关心内存 / 网络 / 落库。
 *
 * 只有一个 Provider（ResourceProvider），按 key 前缀分派。
 * 内存统一由 MemoryCache 承担，落库由 AlbumDao / CacheManager 承担。
 */

import { JmApiResponse } from '../models/dto/ApiDto';
import { DataResource } from './Resource';

/** 所有可读数据的统一标记接口 */
export interface DataEntry {
}

/** 取响应数据：code 非 200 或 data 为空时返回 null */
export function dataOf<T>(resp: JmApiResponse<T>): T | null {
  if (resp.code !== 200 || resp.data === undefined || resp.data === null) {
    return null;
  }
  return resp.data;
}

/** 从右侧解析标记后的数字，例如 `...:p12` 配 `:p` 得到 12；格式不符返回 -1 */
export function parseTrailingNumber(key: string, marker: string): number {
  let idx = key.lastIndexOf(marker);
  if (idx <= 0) {
    return -1;
  }
  let n = Number(key.substring(idx + marker.length));
  return Number.isFinite(n) ? Math.floor(n) : -1;
}

/** 读取策略 */
export enum DataPolicy {
  /** 本地从来没有 → 必须下载；已有本地不重复下载 */
  LoadIfMissing = 0,
  /** 只读本地，不联网（没有返回 null） */
  LocalOnly = 1,
  /** 已有本地 → 立即返回本地，后台刷新 */
  Refresh = 2,
  /** 强制下载并阻塞等待 */
  RefreshBlocking = 3
}

/** 数据提供者：按资源类型分派读本地 / 联网落库 */
export interface DataProvider {
  readonly type: string;

  readLocal(resource: DataResource): Promise<DataEntry | null>;

  fetch(resource: DataResource): Promise<void>;

  /** 可选：按 key 前缀清缓存 */
  clear?(prefix: string): Promise<void>;
}

export class DataRepository {
  private static instance: DataRepository | null = null;
  private provider: DataProvider | null = null;

  static getInstance(): DataRepository {
    if (DataRepository.instance === null) {
      DataRepository.instance = new DataRepository();
    }
    return DataRepository.instance;
  }

  register(provider: DataProvider): void {
    this.provider = provider;
  }

  /**
   * 读一个资源。
   * @param resource 类型化资源描述（Resource.album / Resource.feedCategory …）
   * @param policy   读取策略
   */
  async get<T extends DataEntry>(resource: DataResource, policy: DataPolicy): Promise<T | null> {
    let provider = this.provider;
    if (provider === null) {
      console.error('[DataRepository] no provider registered');
      return null;
    }

    if (policy === DataPolicy.LocalOnly) {
      return await provider.readLocal(resource) as T | null;
    }

    if (policy === DataPolicy.LoadIfMissing) {
      let local = await provider.readLocal(resource);
      if (local !== null) {
        return local as T;
      }
      await provider.fetch(resource);
      return await provider.readLocal(resource) as T | null;
    }

    if (policy === DataPolicy.RefreshBlocking) {
      await provider.fetch(resource);
      return await provider.readLocal(resource) as T | null;
    }

    // Refresh：有本地先返回，后台刷新
    let local = await provider.readLocal(resource);
    if (local === null) {
      await provider.fetch(resource);
      return await provider.readLocal(resource) as T | null;
    }
    let key = resource.cacheKey();
    provider.fetch(resource).catch((err: Error) => {
      console.error(`[DataRepository] refresh failed: ${key}`, JSON.stringify(err));
    });
    return local as T;
  }

  /** 按 key 前缀清缓存（如 'comments:' / 'feed:cat:'） */
  async clearPrefix(prefix: string): Promise<void> {
    if (this.provider !== null && this.provider.clear !== undefined) {
      await this.provider.clear(prefix);
    }
  }
}
