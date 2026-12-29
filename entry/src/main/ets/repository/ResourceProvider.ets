/**
 * 唯一的数据 Provider：按资源类型分派到内存缓存 / 网络 / 落库。
 *
 * 页面只通过 DataRepository.get(resource, policy) 取数，不关心来源。
 * 内存统一走 MemoryCache，落库统一走 AlbumDao / CacheManager。
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { NovelDao } from '../storage/NovelDao';
import { MemoryCache } from '../services/MemoryCache';
import { ComicAlbum, CommentInfo, parseCommentRaw } from '../models/ComicAlbum';
import { Novel, NovelChapterText, novelChapterTextPatchFromRaw, novelPatchFromDetail } from '../models/Novel';
import {
  CommentInfoRaw,
  FavoriteAlbumItem,
  JmAlbumDetail,
  JmPromoteSection,
  NovelChapterTextRaw,
  NovelDetailRaw,
  NovelItemRaw,
  NovelListData,
  RespJmAlbumInfo,
  SearchResultData,
  WeekCategoryRaw,
  WeekFilterData,
  WeekMetaRaw,
  WeekTypeRaw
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

/** 一页小说列表（列表顺序只在内存快照里，小说实体落 novel 表） */
export class NovelPage implements DataEntry {
  list: Novel[] = [];
  /** 服务器总数，-1 表示未知 */
  total: number = -1;
  /** 是否命中内存缓存 */
  cached: boolean = false;
}

/** 小说详情快照 */
export interface NovelDetailSnapshot extends DataEntry {
  novel: Novel;
}

/** 小说单章正文快照（正文走 novel_chapter_text 表） */
export interface NovelChapterTextSnapshot extends DataEntry {
  chapter: NovelChapterText;
}

/** 官方 /week 快照：每周必看分类与期数 */
export interface WeekMetaSnapshot extends DataEntry {
  types: WeekTypeRaw[];
  categories: WeekCategoryRaw[];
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
      case ResourceType.NovelComments:
        return await this.readCommentPage(resource);
      case ResourceType.NovelDetail: {
        let novel: Novel | null = (await NovelDao.getInstance()).get(resource.novelId);
        return novel === null ? null : { novel: novel } as NovelDetailSnapshot;
      }
      case ResourceType.NovelChapterText: {
        let chapter = (await NovelDao.getInstance()).getChapterText(resource.novelId, resource.ncid);
        return chapter === null ? null : { chapter: chapter } as NovelChapterTextSnapshot;
      }
      case ResourceType.WeekMeta: {
        let meta = this.memory.get<WeekMetaSnapshot>(resource.cacheKey());
        return meta === null ? null : meta;
      }
      case ResourceType.NovelList:
      case ResourceType.NovelSearch: {
        let page = this.memory.get<NovelPage>(resource.cacheKey());
        if (page === null) {
          return null;
        }
        let copy = new NovelPage();
        copy.list = page.list;
        copy.total = page.total;
        copy.cached = true;
        return copy;
      }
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
      case ResourceType.NovelComments:
        await this.fetchComments(resource);
        return;
      case ResourceType.NovelDetail:
        await this.fetchNovelDetail(resource);
        return;
      case ResourceType.NovelChapterText:
        await this.fetchNovelChapterText(resource);
        return;
      case ResourceType.NovelList:
      case ResourceType.NovelSearch:
        await this.fetchNovels(resource);
        return;
      case ResourceType.WeekMeta:
        await this.fetchWeekMeta(resource);
        return;
      case ResourceType.WeekList:
        await this.fetchWeekList(resource);
        return;
      default:
        await this.fetchFeed(resource);
    }
  }

  /** 清某前缀的进程内数据 */
  async clear(prefix: string): Promise<void> {
    this.memory.invalidate(prefix);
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

  // ─── 每周必看 ───

  /** 官方 /week：分类与期数只落内存快照 */
  private async fetchWeekMeta(resource: DataResource): Promise<void> {
    let data = dataOf(await this.api.week());
    if (data === null) {
      return;
    }
    let raw = data as Object as WeekMetaRaw;
    let snapshot: WeekMetaSnapshot = {
      types: raw.type ?? [],
      categories: raw.categories ?? []
    };
    this.memory.set(resource.cacheKey(), snapshot, FEED_TTL_MS);
  }

  /** 官方 /week/filter：按 id + type + page 分页，列表与漫画列表同构 */
  private async fetchWeekList(resource: DataResource): Promise<void> {
    if (resource.weekId.length === 0 || resource.weekType.length === 0) {
      return;
    }
    let params: Record<string, string> = {
      'id': resource.weekId,
      'type': resource.weekType,
      'page': `${resource.page}`
    };
    let data = dataOf(await this.api.weekFilter(params));
    if (data === null) {
      return;
    }
    let listData = data as Object as WeekFilterData;
    await this.savePage(resource, listData.list ?? [], Number(listData.total) || -1);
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

  // ─── 小说 ───

  /** 先写 novel 表，再按服务端顺序读回实体，最后把列表快照放进内存缓存 */
  private async fetchNovels(resource: DataResource): Promise<void> {
    let isSearch: boolean = resource.type === ResourceType.NovelSearch;
    let data = isSearch
      ? dataOf(await this.api.novelSearch({ 'search_query': resource.keyword }))
      : dataOf(await this.api.novel({ 'o': resource.order, 't': resource.novelDate }));
    if (data === null) {
      return;
    }
    let listData = data as Object as NovelListData;
    let rawList: NovelItemRaw[] = listData.list ?? [];
    await NovelDao.cacheList(rawList);
    let dao: NovelDao = await NovelDao.getInstance();
    let novels: Novel[] = [];
    for (let raw of rawList) {
      let novelId: number = Number(raw.id) || 0;
      if (novelId <= 0) {
        continue;
      }
      let novel: Novel | null = dao.get(novelId);
      if (novel !== null) {
        novels.push(novel);
      }
    }
    let page = new NovelPage();
    page.list = novels;
    page.total = Number(listData.total ?? -1);
    this.memory.set(resource.cacheKey(), page, FEED_TTL_MS);
  }

  /** 详情接口 /novel → 列级增量落 novel / novel_chapter 表，再读回实体 */
  private async fetchNovelDetail(resource: DataResource): Promise<void> {
    if (resource.novelId <= 0) {
      return;
    }
    let data = dataOf(await this.api.novelDetail({ 'nid': `${resource.novelId}` }));
    if (data === null) {
      return;
    }
    let dto = data as Object as NovelDetailRaw;
    let dao = await NovelDao.getInstance();
    dao.updateNovel(resource.novelId, novelPatchFromDetail(dto));
  }

  /** 单章正文接口 /novelchapters?ncid=&lang= → 列级增量落 novel_chapter_text 表 */
  private async fetchNovelChapterText(resource: DataResource): Promise<void> {
    if (resource.novelId <= 0 || resource.ncid.length === 0) {
      return;
    }
    let params: Record<string, string> = {
      'ncid': resource.ncid,
      'lang': resource.novelLang
    };
    let data = dataOf(await this.api.novelChapters(params));
    if (data === null) {
      return;
    }
    let raw = data as Object as NovelChapterTextRaw;
    let dao = await NovelDao.getInstance();
    dao.updateChapterText(resource.novelId, resource.ncid, novelChapterTextPatchFromRaw(raw));
  }

  // ─── 评论 ───

  /** 评论只保留进程内内存态，对齐官方不做本地持久化 */
  private async readCommentPage(resource: DataResource): Promise<CommentPageSnapshot | null> {
    return this.memory.get<CommentPageSnapshot>(resource.cacheKey());
  }

  private async fetchComments(resource: DataResource): Promise<void> {
    let isNovel: boolean = resource.type === ResourceType.NovelComments;
    let owner = isNovel || resource.ownerId === FORUM_OWNER_ID ? '' : resource.ownerId;
    let data = await this.api.forum(
      isNovel ? 'novel' : resource.kind, owner, resource.page, '', isNovel ? resource.ownerId : '');
    let list = data.list !== undefined && data.list !== null ? data.list : [];
    let comments = list.map((raw: CommentInfoRaw) => parseCommentRaw(raw));
    this.memory.set(resource.cacheKey(), {
      comments: comments, total: data.total, page: resource.page
    } as CommentPageSnapshot, 0);
  }
}
