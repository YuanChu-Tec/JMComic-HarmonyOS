/**
 * 唯一的数据 Provider：按资源类型分派到内存缓存 / 网络 / 落库。
 *
 * 页面只通过 DataRepository.get(resource, policy) 取数，不关心来源。
 * 内存统一走 MemoryCache，落库统一走 AlbumDao / CacheManager。
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { CacheManager } from '../services/CacheManager';
import { MemoryCache } from '../services/MemoryCache';
import { ComicAlbum, CommentInfo, parseCommentRaw } from '../models/ComicAlbum';
import {
  CommentInfoRaw,
  FavoriteAlbumItem,
  JmAlbumDetail,
  JmPromoteSection,
  RespJmAlbumInfo,
  SearchResultData
} from '../models/dto/ApiDto';
import { DataEntry, dataOf, DataProvider } from './DataRepository';
import { DataResource, ResourceType } from './Resource';

/** 一页漫画列表 */
export class AlbumPage implements DataEntry {
  list: RespJmAlbumInfo[] = [];
  /** 服务器总数，-1 表示未知 */
  total: number = -1;
  /** 是否命中内存缓存 */
  cached: boolean = false;
}

/** 漫画详情快照 */
export interface AlbumDetailSnapshot extends DataEntry {
  album: ComicAlbum;
}

/** 首页分区快照 */
export interface PromoteSnapshot extends DataEntry {
  sections: JmPromoteSection[];
}

/** 评论一页 */
export interface CommentPageSnapshot extends DataEntry {
  comments: CommentInfo[];
  total: number;
  page: number;
}

/** 论坛评论固定 ownerId */
export const FORUM_OWNER_ID: string = 'forum';

/** 列表页进程内缓存 5 分钟 */
const FEED_TTL_MS: number = 5 * 60 * 1000;

export class ResourceProvider implements DataProvider {
  readonly type: string = 'resource';

  private api: ApiService = ApiService.getInstance();
  private memory: MemoryCache = MemoryCache.getInstance();

  async readLocal(resource: DataResource): Promise<DataEntry | null> {
    switch (resource.type) {
      case ResourceType.Album: {
        let album = await this.memory.album(resource.albumId);
        return album === null ? null : { album: album } as AlbumDetailSnapshot;
      }
      case ResourceType.FeedPromote: {
        let sections = this.memory.get<JmPromoteSection[]>(resource.cacheKey());
        return sections === null ? null : { sections: sections } as PromoteSnapshot;
      }
      case ResourceType.Comments:
        return await this.readCommentPage(resource);
      default: {
        let page = this.memory.get<AlbumPage>(resource.cacheKey());
        if (page === null) {
          return null;
        }
        let copy = new AlbumPage();
        copy.list = page.list;
        copy.total = page.total;
        copy.cached = true;
        return copy;
      }
    }
  }

  async fetch(resource: DataResource): Promise<void> {
    switch (resource.type) {
      case ResourceType.Album:
        await this.fetchAlbum(resource);
        return;
      case ResourceType.Comments:
        await this.fetchComments(resource);
        return;
      default:
        await this.fetchFeed(resource);
    }
  }

  /** 清某前缀的进程内数据（comments: 同时清评论页缓存） */
  async clear(prefix: string): Promise<void> {
    this.memory.invalidate(prefix);
    if (prefix.startsWith('comments:') || prefix.length === 0) {
      let cache = await CacheManager.getInstance();
      cache.clearAllCommentPages();
    }
  }

  // ─── 详情 ───

  private async fetchAlbum(resource: DataResource): Promise<void> {
    if (resource.albumId <= 0) {
      return;
    }
    let data = dataOf(await this.api.detail(resource.albumId));
    if (data === null) {
      return;
    }
    await AlbumDao.saveFromDetail(data as JmAlbumDetail);
  }

  // ─── 列表 ───

  private async fetchFeed(resource: DataResource): Promise<void> {
    switch (resource.type) {
      case ResourceType.FeedPromote: {
        let resp = await this.api.main();
        if (resp.code !== 200 || !resp.data) {
          return;
        }
        let sections: JmPromoteSection[] = resp.data;
        for (let section of sections) {
          await this.memory.cacheSummaries(section.content ?? []);
        }
        this.memory.set(resource.cacheKey(), sections, FEED_TTL_MS);
        return;
      }
      case ResourceType.FeedLatest: {
        let data = dataOf(await this.api.latest(resource.page));
        if (data !== null) {
          await this.savePage(resource, data, -1);
        }
        return;
      }
      case ResourceType.FeedCategory: {
        let data = dataOf(await this.api.categoriesFilterList(resource.category,
          resource.order, resource.page));
        if (data !== null) {
          let result = data as SearchResultData;
          await this.savePage(resource, result.content, Number(result.total) || -1);
        }
        return;
      }
      case ResourceType.FeedSearch: {
        if (resource.keyword.length === 0) {
          return;
        }
        let data = dataOf(await this.api.search(resource.keyword, resource.page,
          resource.order, resource.searchType, resource.year, resource.month));
        if (data !== null) {
          await this.savePage(resource, data.content, Number(data.total) || -1);
        }
        return;
      }
      case ResourceType.FeedFavorite: {
        let data = dataOf(await this.api.getFavoriteList(resource.page,
          resource.folder, resource.order));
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
        await this.savePage(resource, items, Number(data.total) || -1);
        return;
      }
      case ResourceType.FeedWatch: {
        let data = dataOf(await this.api.getWatchList(resource.page));
        if (data !== null) {
          await this.savePage(resource, data.list ?? [], -1);
        }
        return;
      }
      case ResourceType.FeedMore: {
        let data = dataOf(await this.api.more(resource.sectionId, resource.page));
        if (data !== null) {
          await this.savePage(resource, data.list, Number(data.total) || -1);
        }
        return;
      }
      case ResourceType.FeedWeekly: {
        let data = dataOf(await this.api.serializationMore({
          'type': resource.weeklyType,
          'date': resource.date.toString(),
          'page': resource.page.toString()
        }));
        if (data === null) {
          return;
        }
        let raw: Record<string, Object> = data as Record<string, Object>;
        let list: Object | undefined = raw['list'];
        let items: RespJmAlbumInfo[] = [];
        if (list !== undefined && Array.isArray(list)) {
          items = list as RespJmAlbumInfo[];
        }
        await this.savePage(resource, items, Number(raw['total']) || -1);
        return;
      }
      default:
        return;
    }
  }

  private async savePage(resource: DataResource, list: RespJmAlbumInfo[], total: number): Promise<void> {
    await this.memory.cacheSummaries(list);
    let page = new AlbumPage();
    page.list = list;
    page.total = total;
    this.memory.set(resource.cacheKey(), page, FEED_TTL_MS);
  }

  // ─── 评论 ───

  private async readCommentPage(resource: DataResource): Promise<CommentPageSnapshot | null> {
    let cache = await CacheManager.getInstance();
    let entry = cache.loadCommentPageRaw(resource.kind, resource.ownerId, resource.page);
    if (entry === null) {
      return null;
    }
    let raws = JSON.parse(entry.data) as CommentInfoRaw[];
    let comments = raws.map((raw: CommentInfoRaw) => parseCommentRaw(raw));
    return { comments: comments, total: entry.total, page: resource.page } as CommentPageSnapshot;
  }

  private async fetchComments(resource: DataResource): Promise<void> {
    let owner = resource.ownerId === FORUM_OWNER_ID ? '' : resource.ownerId;
    let data = await this.api.forum(resource.kind, owner, resource.page);
    let list = data.list !== undefined && data.list !== null ? data.list : [];
    let cache = await CacheManager.getInstance();
    cache.saveCommentPage(resource.kind, resource.ownerId, resource.page,
      JSON.stringify(list), data.total);
  }
}
