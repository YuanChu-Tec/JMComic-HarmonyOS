/**
 * 所有按 pageN 分页的列表共用这一个 Provider。
 *
 * 统一 key 规则：feedId(:业务参数):pN
 * 页面只认 type = pagedFeed；Provider 内部按 feedId 直接分派 ApiService。
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { CacheManager } from '../services/CacheManager';
import { normalizeFavoriteFolders } from '../components/FavoriteFolderDialog';
import { FavoriteAlbumItem, RespJmAlbumInfo, SearchResultData } from '../models/dto/ApiDto';
import { FEED_HOME_LATEST, FEED_HOME_PROMOTE } from '../models/AlbumFeed';
import { MORE_FEED_PREFIX } from '../common/Constants';
import { DataEntry, DataProvider } from './DataRepository';
import { dataOf, parseTotal, parseTrailingNumber, readSingleSection } from './FeedUtil';

/** 统一分页 key 构造器 */
export class PagedFeedKey {
  static latest(page: number): string {
    return `latest:p${page}`;
  }

  static latestPrefix(): string {
    return 'latest:p';
  }

  static search(keyword: string, order: string, searchType: string, year: string,
    month: string, page: number): string {
    return `search:${keyword}:${order}:${searchType}:${year}:${month}:p${page}`;
  }

  static searchPrefix(keyword: string, order: string, searchType: string,
    year: string, month: string): string {
    return `search:${keyword}:${order}:${searchType}:${year}:${month}:p`;
  }

  static more(feedKey: string, sectionKey: string, page: number): string {
    return `${MORE_FEED_PREFIX}${feedKey}:${sectionKey}:p${page}`;
  }

  static morePrefix(feedKey: string, sectionKey: string): string {
    return `${MORE_FEED_PREFIX}${feedKey}:${sectionKey}:p`;
  }

  static category(category: string, order: string, page: number): string {
    return `cat:${category}:${order}:p${page}`;
  }

  static categoryPrefix(category: string, order: string): string {
    return `cat:${category}:${order}:p`;
  }

  static favorite(user: string, folder: string, order: string, page: number): string {
    return `fav:${user}:${folder}:${order}:p${page}`;
  }

  static favoritePrefix(user: string, folder: string, order: string): string {
    return `fav:${user}:${folder}:${order}:p`;
  }

  static watch(user: string, page: number): string {
    return `watch:${user}:p${page}`;
  }

  static watchPrefix(user: string): string {
    return `watch:${user}:p`;
  }
}

export class PagedFeedProvider implements DataProvider {
  readonly type: string = 'pagedFeed';

  private api: ApiService = ApiService.getInstance();

  async readLocal(key: string): Promise<DataEntry | null> {
    if (this.parseKey(key) === null) {
      return null;
    }
    return readSingleSection(key);
  }

  async fetch(key: string): Promise<void> {
    let parsed = this.parseKey(key);
    if (parsed === null) {
      return;
    }
    let page = parsed.page;
    let parts = parsed.parts;
    let feedId = parts[0];

    if (feedId === 'latest') {
      let data = dataOf(await this.api.latest(page));
      if (data !== null) {
        await AlbumDao.saveFeed(key, data, -1);
      }
      return;
    }

    if (feedId === 'more') {
      let body = key.substring(MORE_FEED_PREFIX.length, key.lastIndexOf(':p'));
      let feedKey = '';
      let sectionKey = '';
      if (body.startsWith(FEED_HOME_PROMOTE)) {
        feedKey = FEED_HOME_PROMOTE;
        sectionKey = body.substring(FEED_HOME_PROMOTE.length + 1);
      } else if (body.startsWith(FEED_HOME_LATEST)) {
        feedKey = FEED_HOME_LATEST;
        sectionKey = body.substring(FEED_HOME_LATEST.length + 1);
      }
      if (sectionKey.length === 0) {
        return;
      }
      if (feedKey === FEED_HOME_LATEST) {
        let data = dataOf(await this.api.latest(page));
        if (data !== null) {
          await AlbumDao.saveFeed(key, data, -1);
        }
        return;
      }
      let data = dataOf(await this.api.more(sectionKey, page));
      if (data !== null) {
        await AlbumDao.saveFeed(key, data.list, isNaN(Number(data.total)) ? -1 : Number(data.total));
      }
      return;
    }

    if (feedId === 'search') {
      if (parts.length < 6) {
        return;
      }
      let month = parts[parts.length - 1];
      let year = parts[parts.length - 2];
      let searchType = parts[parts.length - 3];
      let order = parts[parts.length - 4];
      let keyword = parts.slice(1, parts.length - 4).join(':');
      if (keyword.length === 0) {
        return;
      }
      let data = dataOf(await this.api.search(keyword, page, order, searchType, year, month));
      if (data !== null) {
        await AlbumDao.saveFeed(key, data.content, parseTotal(data.total));
      }
      return;
    }

    if (feedId === 'cat') {
      if (parts.length < 3) {
        return;
      }
      let data = dataOf(await this.api.categoriesFilterList(parts[1], parts[2], page));
      if (data !== null) {
        let result = data as SearchResultData;
        await AlbumDao.saveFeed(key, result.content, parseTotal(result.total));
      }
      return;
    }

    if (feedId === 'fav') {
      if (parts.length < 4) {
        return;
      }
      let data = dataOf(await this.api.getFavoriteList(page, parts[2], parts[3]));
      if (data === null) {
        return;
      }
      let items: RespJmAlbumInfo[] = data.list.map((item: FavoriteAlbumItem) => {
        return {
          id: item.id,
          name: item.name,
          author: item.author,
          image: item.image,
          description: item.description,
          category: item.category,
        } as RespJmAlbumInfo;
      });
      await AlbumDao.saveFeed(key, items, data.total);
      let folders = normalizeFavoriteFolders(data.folder_list);
      if (folders.length > 0) {
        let cache = await CacheManager.getInstance();
        cache.saveFavoriteFolders(parts[1], folders);
      }
      return;
    }

    if (feedId === 'watch') {
      let data = dataOf(await this.api.getWatchList(page));
      if (data !== null && data.list !== undefined && data.list !== null) {
        await AlbumDao.saveFeed(key, data.list, -1);
      }
    }
  }

  /** 解析 feedId(:参数):pN；不是已知分页 key 返回 null */
  private parseKey(key: string): ParsedPagedKey | null {
    let page = parseTrailingNumber(key, ':p');
    let idx = key.lastIndexOf(':p');
    if (page < 0 || idx <= 0) {
      return null;
    }
    let parts = key.substring(0, idx).split(':');
    if (parts.length === 0 || parts[0].length === 0 || !this.isKnownFeedId(parts[0])) {
      return null;
    }
    // latest / more 从第 0 页开始；搜索、分类、收藏、历史从第 1 页开始
    let minPage = (parts[0] === 'latest' || parts[0] === 'more') ? 0 : 1;
    if (page < minPage) {
      return null;
    }
    return { page: page, parts: parts } as ParsedPagedKey;
  }

  private isKnownFeedId(feedId: string): boolean {
    switch (feedId) {
      case 'latest':
      case 'more':
      case 'search':
      case 'cat':
      case 'fav':
      case 'watch':
        return true;
      default:
        return false;
    }
  }
}

interface ParsedPagedKey {
  page: number;
  parts: string[];
}
