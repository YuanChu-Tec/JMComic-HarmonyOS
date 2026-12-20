/**
 * Provider 的公共工具：把各 Provider 里逐字重复的读取、解析、判空收在一处。
 *
 * 这里只有纯工具，不持有状态，也不发起额外请求。
 */

import { AlbumDao } from '../storage/AlbumDao';
import { JmAlbumInfo, albumToJmAlbumInfo } from '../models/Album';
import { FeedAlbums } from '../models/AlbumFeed';
import { JmApiResponse } from '../models/dto/ApiDto';
import { DataEntry } from './DataRepository';

/** 分页列表一页的快照（搜索 / 更多 / 收藏 / 历史 / 分类共用） */
export interface MoreFeedSnapshot extends DataEntry {
  albums: JmAlbumInfo[];
  /** 列表总数；接口不返回时为 -1 */
  total: number;
  updatedAt: number;
}

/** 单分区列表：feed → 快照；没有内容返回 null */
export function feedToMoreSnapshot(feed: FeedAlbums): MoreFeedSnapshot | null {
  if (feed.sections.length === 0 || feed.sections[0].albums.length === 0) {
    return null;
  }
  let albums = feed.sections[0].albums.map((album) => albumToJmAlbumInfo(album));
  return { albums: albums, total: feed.total, updatedAt: feed.updatedAt } as MoreFeedSnapshot;
}

/** 单分区列表：本地 feed → 快照；没有内容返回 null */
export async function readSingleSection(key: string): Promise<MoreFeedSnapshot | null> {
  let feed = await AlbumDao.loadFeed(key);
  return feedToMoreSnapshot(feed);
}

/**
 * 从右侧解析标记后的数字，例如 `...:p12` 配 `:p` 得到 12。
 * 格式不符或不是合法数字时返回 -1。
 */
export function parseTrailingNumber(key: string, marker: string): number {
  let idx = key.lastIndexOf(marker);
  if (idx <= 0) {
    return -1;
  }
  let n = Number(key.substring(idx + marker.length));
  return Number.isFinite(n) ? Math.floor(n) : -1;
}

/**
 * 取响应数据：code 非 200 或 data 为空时返回 null。
 * 返回数据本身而不是布尔值，便于调用处直接收窄类型。
 */
export function dataOf<T>(resp: JmApiResponse<T>): T | null {
  if (resp.code !== 200 || resp.data === undefined || resp.data === null) {
    return null;
  }
  return resp.data;
}

/** 服务器总数转数字："1,562" → 1562；解析不出时为 0 */
export function parseTotal(raw: string | undefined): number {
  let text = raw === undefined || raw === null ? '' : String(raw);
  let n = parseInt(text.replace(/,/g, ''), 10);
  return Number.isFinite(n) && n > 0 ? n : 0;
}
