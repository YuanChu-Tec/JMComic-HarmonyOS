/**
 * 全应用唯一的内存复用层。
 *
 * 只做三件事：
 * 1. 通用 key-value 缓存（TTL + LRU 上限 + 前缀失效）
 * 2. 漫画实体读穿透：先内存，缺失才批量查 AlbumDao，回填内存
 * 3. 漫画实体写穿透：写库的同时更新内存，避免下一次读库
 *
 * 业务层（页面、ResourceProvider）只依赖这里，不各自维护 Map。
 * 落库仍全部由 AlbumDao 负责。
 */

import { AlbumDao } from '../storage/AlbumDao';
import { ComicAlbum } from '../models/ComicAlbum';
import { RespJmAlbumInfo } from '../models/dto/ApiDto';

interface CacheEntry {
  value: Object;
  at: number;

  /** 0 表示永不过期 */
  ttl: number;
}

export class MemoryCache {
  private static instance: MemoryCache | null = null;
  /** 通用缓存上限 */
  private static readonly LIMIT: number = 200;
  private static readonly ALBUM_LIMIT: number = 300;
  private entries: Map<string, CacheEntry> = new Map<string, CacheEntry>();
  private order: string[] = [];
  /** 实体缓存：id → ComicAlbum（摘要；带 chapters 的标记单独记） */
  private albums: Map<number, ComicAlbum> = new Map<number, ComicAlbum>();
  private albumOrder: number[] = [];
  private albumsWithChapters: Set<number> = new Set<number>();

  static getInstance(): MemoryCache {
    if (MemoryCache.instance === null) {
      MemoryCache.instance = new MemoryCache();
    }
    return MemoryCache.instance;
  }

  // ─── 通用 KV ───

  get<T>(key: string): T | null {
    let entry = this.entries.get(key);
    if (entry === undefined) {
      return null;
    }
    if (entry.ttl > 0 && Date.now() - entry.at > entry.ttl) {
      this.entries.delete(key);
      return null;
    }
    return entry.value as T;
  }

  set(key: string, value: Object, ttl: number = 0): void {
    if (!this.entries.has(key)) {
      this.order.push(key);
    }
    this.entries.set(key, { value: value, at: Date.now(), ttl: ttl } as CacheEntry);
    while (this.order.length > MemoryCache.LIMIT) {
      let oldest = this.order.shift();
      if (oldest !== undefined) {
        this.entries.delete(oldest);
      }
    }
  }

  /** 按前缀失效；传空串清空全部通用缓存 */
  invalidate(prefix: string): void {
    if (prefix.length === 0) {
      this.entries.clear();
      this.order = [];
      return;
    }
    let keys: string[] = [];
    this.entries.forEach((_entry: CacheEntry, key: string) => {
      if (key.startsWith(prefix)) {
        keys.push(key);
      }
    });
    for (let key of keys) {
      this.entries.delete(key);
    }
    this.order = this.order.filter((key: string) => !key.startsWith(prefix));
  }

  // ─── 漫画实体 ───

  /** 单本读穿透：内存 → AlbumDao.get（含章节） */
  async album(albumId: number): Promise<ComicAlbum | null> {
    let hit = this.albums.get(albumId);
    if (hit !== undefined && this.albumsWithChapters.has(albumId)) {
      return hit;
    }
    let dao = await AlbumDao.getInstance();
    let album = dao.get(albumId);
    if (album !== null) {
      this.putAlbum(album);
      this.albumsWithChapters.add(albumId);
    }
    return album;
  }

  /** 批量摘要读穿透：内存命中直接返回，只对缺失 id 查一次库 */
  async summaries(ids: number[]): Promise<ComicAlbum[]> {
    if (ids.length === 0) {
      return [];
    }
    let dao = await AlbumDao.getInstance();
    let byId: Map<number, ComicAlbum> = new Map<number, ComicAlbum>();
    let missing: number[] = [];
    for (let id of ids) {
      let hit = this.albums.get(id);
      if (hit !== undefined) {
        byId.set(id, hit);
      } else {
        missing.push(id);
      }
    }
    if (missing.length > 0) {
      for (let album of dao.getSummaries(missing)) {
        byId.set(album.id, album);
        this.putAlbum(album);
      }
    }
    let result: ComicAlbum[] = [];
    for (let id of ids) {
      let album = byId.get(id);
      if (album !== undefined) {
        result.push(album);
      }
    }
    return result;
  }

  /** 列表摘要写穿透：先落库，再把摘要放进内存 */
  async cacheSummaries(list: RespJmAlbumInfo[]): Promise<void> {
    await AlbumDao.cacheSummaries(list);
    let dao = await AlbumDao.getInstance();
    let ids: number[] = [];
    for (let info of list) {
      let id = Number(info.id) || 0;
      if (id > 0) {
        ids.push(id);
      }
    }
    if (ids.length === 0) {
      return;
    }
    for (let album of dao.getSummaries(ids)) {
      this.putAlbum(album);
    }
  }

  /** 实体写后失效（收藏状态、删除等） */
  invalidateAlbums(ids: number[]): void {
    for (let id of ids) {
      this.albums.delete(id);
      this.albumsWithChapters.delete(id);
    }
    this.albumOrder = this.albumOrder.filter((id: number) => !ids.includes(id));
  }

  /** 清空全部（清缓存 / 退出登录） */
  clear(): void {
    this.entries.clear();
    this.order = [];
    this.albums.clear();
    this.albumOrder = [];
    this.albumsWithChapters.clear();
  }

  private putAlbum(album: ComicAlbum): void {
    if (!this.albums.has(album.id)) {
      this.albumOrder.push(album.id);
    }
    this.albums.set(album.id, album);
    while (this.albumOrder.length > MemoryCache.ALBUM_LIMIT) {
      let oldest = this.albumOrder.shift();
      if (oldest !== undefined) {
        this.albums.delete(oldest);
        this.albumsWithChapters.delete(oldest);
      }
    }
  }
}
