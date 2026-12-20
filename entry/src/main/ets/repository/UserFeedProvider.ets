/**
 * 账号相关列表的数据提供者：收藏、观看历史、分类。
 *
 * key 里已经编好了各自的业务参数，Provider 只负责解析、拉取、落库。
 * 页面只给 key 和策略，不需要知道本地有没有、要不要联网。
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { CacheManager } from '../services/CacheManager';
import { normalizeFavoriteFolders } from '../components/FavoriteFolderDialog';
import { FavoriteAlbumItem, RespJmAlbumInfo, SearchResultData } from '../models/dto/ApiDto';
import { DataEntry, DataProvider } from './DataRepository';
import { dataOf, parseTotal, parseTrailingNumber, readSingleSection } from './FeedUtil';

/** 收藏项 → 列表项（字段与 RespJmAlbumInfo 兼容，落库用） */
function favoriteToInfo(item: FavoriteAlbumItem): RespJmAlbumInfo {
  return {
    id: item.id,
    name: item.name,
    author: item.author,
    image: item.image,
    description: item.description,
    category: item.category,
  } as RespJmAlbumInfo;
}

/** 收藏列表：key = fav:{用户名}:{收藏夹}:{排序}:p{页} */
export class FavoriteFeedProvider implements DataProvider {
  readonly type: string = 'favoriteFeed';

  private api: ApiService = ApiService.getInstance();

  async readLocal(key: string): Promise<DataEntry | null> {
    return readSingleSection(key);
  }

  async fetch(key: string): Promise<void> {
    let page = parseTrailingNumber(key, ':p');
    let parts = key.split(':');
    // fav : 用户名 : 收藏夹 : 排序 : p{页}
    if (page < 1 || parts.length < 5) {
      return;
    }
    let data = dataOf(await this.api.getFavoriteList(page, parts[2], parts[3]));
    if (data === null) {
      return;
    }
    let items: RespJmAlbumInfo[] = data.list.map((item: FavoriteAlbumItem) => favoriteToInfo(item));
    await AlbumDao.saveFeed(key, items, data.total);
    // 收藏夹清单只在这个接口里返回，顺手写进缓存，页面从缓存读
    let folders = normalizeFavoriteFolders(data.folder_list);
    if (folders.length > 0) {
      let cache = await CacheManager.getInstance();
      cache.saveFavoriteFolders(parts[1], folders);
    }
  }
}

/** 观看历史：key = watch:{用户名}:p{页} */
export class WatchFeedProvider implements DataProvider {
  readonly type: string = 'watchFeed';

  private api: ApiService = ApiService.getInstance();

  async readLocal(key: string): Promise<DataEntry | null> {
    return readSingleSection(key);
  }

  async fetch(key: string): Promise<void> {
    let page = parseTrailingNumber(key, ':p');
    if (page < 1) {
      return;
    }
    let data = dataOf(await this.api.getWatchList(page));
    if (data === null) {
      return;
    }
    let items = data.list;
    if (items === undefined || items === null) {
      return;
    }
    // 历史接口不返回总数，total 记 -1（未知）
    await AlbumDao.saveFeed(key, items, -1);
  }
}

/** 分类列表：key = cat:{分类}:{排序}:p{页} */
export class CategoryFeedProvider implements DataProvider {
  readonly type: string = 'categoryFeed';

  private api: ApiService = ApiService.getInstance();

  async readLocal(key: string): Promise<DataEntry | null> {
    return readSingleSection(key);
  }

  async fetch(key: string): Promise<void> {
    let page = parseTrailingNumber(key, ':p');
    let parts = key.split(':');
    // cat : 分类 : 排序 : p{页}
    if (page < 1 || parts.length < 4) {
      return;
    }
    let data = dataOf(await this.api.categoriesFilterList(parts[1], parts[2], page));
    if (data === null) {
      return;
    }
    let result = data as SearchResultData;
    await AlbumDao.saveFeed(key, result.content, parseTotal(result.total));
  }
}
