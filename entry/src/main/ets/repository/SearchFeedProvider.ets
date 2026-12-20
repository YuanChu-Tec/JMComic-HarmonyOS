/**
 * 搜索列表的数据提供者：封装搜索 feed 的 key 解析、本地读写、网络拉取。
 * 页面只把 feedKey 交给 DataRepository，不直接接触 ApiService / AlbumDao。
 *
 * feedKey 格式：search:<keyword>:<order>:<searchType>:<year>:<month>:sp<N>
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { DataEntry, DataProvider } from './DataRepository';
import { dataOf, feedToMoreSnapshot, MoreFeedSnapshot, parseTotal, parseTrailingNumber } from './FeedUtil';

export class SearchFeedProvider implements DataProvider {
  readonly type: string = 'searchFeed';

  private api: ApiService = ApiService.getInstance();

  /** 构造搜索 feed 的 key，供页面调用 */
  static key(keyword: string, order: string, searchType: string, year: string, month: string, serverPage: number): string {
    return `search:${keyword}:${order}:${searchType}:${year}:${month}:sp${serverPage}`;
  }

  /** feedKey 的前缀（不含 spN），用于查 pageNumbers / 清理 */
  static prefix(keyword: string, order: string, searchType: string, year: string, month: string): string {
    return `search:${keyword}:${order}:${searchType}:${year}:${month}:sp`;
  }

  async readLocal(key: string): Promise<DataEntry | null> {
    let feed = await AlbumDao.loadFeed(key);
    return feedToMoreSnapshot(feed);
  }

  /** 只负责拉取并落库；读回交给 DataRepository，网络数据不直接返回给页面 */
  async fetch(key: string): Promise<void> {
    let parsed = this.parseKey(key);
    if (parsed === null) {
      return;
    }
    let data = dataOf(await this.api.search(parsed.keyword, parsed.serverPage, parsed.order, parsed.searchType, parsed.year, parsed.month));
    if (data === null) {
      return;
    }
    await AlbumDao.saveFeed(key, data.content, parseTotal(data.total));
  }

  /** 解析 key；返回 null 表示格式不对 */
  private parseKey(key: string): ParsedKey | null {
    // search:<keyword>:<order>:<time>:spN —— keyword 可能含 ':'，从右侧定位 spN
    let marker = ':sp';
    let sp = parseTrailingNumber(key, marker);
    let idx = key.lastIndexOf(marker);
    if (sp < 1 || idx <= 0) {
      return null;
    }
    let head = key.substring(0, idx);                  // search:<keyword>:<order>:<time>
    let parts = head.split(':');
    if (parts.length < 6 || parts[0] !== 'search') {
      return null;
    }
    let month = parts[parts.length - 1];
    let year = parts[parts.length - 2];
    let searchType = parts[parts.length - 3];
    let order = parts[parts.length - 4];
    let keyword = parts.slice(1, parts.length - 4).join(':');
    if (keyword.length === 0) {
      return null;
    }
    return {
      keyword: keyword,
      order: order,
      searchType: searchType,
      year: year,
      month: month,
      serverPage: sp
    } as ParsedKey;
  }
}

interface ParsedKey {
  keyword: string;
  order: string;
  searchType: string;
  year: string;
  month: string;
  serverPage: number;
}
