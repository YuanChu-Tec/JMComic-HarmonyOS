/**
 * 搜索列表的数据提供者：封装搜索 feed 的 key 解析、本地读写、网络拉取。
 * 页面只把 feedKey 交给 DataRepository，不直接接触 ApiService / AlbumDao。
 *
 * feedKey 格式：search:<keyword>:<order>:<time>:sp<N>
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { DataEntry, DataProvider } from './DataRepository';
import { FeedSnapshot, feedToSnapshot } from './FeedSnapshot';

export class SearchFeedProvider implements DataProvider {
  readonly type: string = 'searchFeed';

  private api: ApiService = ApiService.getInstance();

  /** 构造搜索 feed 的 key，供页面调用 */
  static key(keyword: string, order: string, time: string, serverPage: number): string {
    return `search:${keyword}:${order}:${time}:sp${serverPage}`;
  }

  /** feedKey 的前缀（不含 spN），用于查 pageNumbers / 清理 */
  static prefix(keyword: string, order: string, time: string): string {
    return `search:${keyword}:${order}:${time}:sp`;
  }

  async readLocal(key: string): Promise<DataEntry | null> {
    let feed = await AlbumDao.loadFeed(key);
    if (feed.sections.length === 0 || feed.sections[0].albums.length === 0) {
      return null;
    }
    return feedToSnapshot(feed, this.api);
  }

  /** 只负责拉取并落库；读回交给 DataRepository，网络数据不直接返回给页面 */
  async fetch(key: string): Promise<void> {
    let parsed = this.parseKey(key);
    if (parsed === null) {
      return;
    }
    let resp = await this.api.search(parsed.keyword, parsed.serverPage, parsed.order, parsed.time);
    if (resp.code !== 200 || resp.data === undefined || resp.data === null) {
      return;
    }
    let total = parseInt(String(resp.data.total ?? '').replace(/,/g, ''), 10) || 0;
    await AlbumDao.saveFeed(key, resp.data.content, total);
  }

  /** 解析 key；返回 null 表示格式不对 */
  private parseKey(key: string): ParsedKey | null {
    // search:<keyword>:<order>:<time>:spN —— keyword 可能含 ':'，从右侧定位 spN
    let marker = ':sp';
    let idx = key.lastIndexOf(marker);
    if (idx <= 0) {
      return null;
    }
    let sp = Number(key.substring(idx + marker.length));
    if (!Number.isFinite(sp) || sp < 1) {
      return null;
    }
    let head = key.substring(0, idx);                  // search:<keyword>:<order>:<time>
    let parts = head.split(':');
    if (parts.length < 4 || parts[0] !== 'search') {
      return null;
    }
    let time = parts[parts.length - 1];
    let order = parts[parts.length - 2];
    let keyword = parts.slice(1, parts.length - 2).join(':');
    if (keyword.length === 0) {
      return null;
    }
    return {
      keyword: keyword,
      order: order,
      time: time,
      serverPage: Math.floor(sp)
    } as ParsedKey;
  }
}

interface ParsedKey {
  keyword: string;
  order: string;
  time: string;
  serverPage: number;
}
