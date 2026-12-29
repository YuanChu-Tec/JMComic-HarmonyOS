/**
 * 类型化的资源描述：页面用它向 DataRepository 要数据。
 *
 * - 资源种类由 enum 穷尽，Provider 用 switch 分派；新增资源必须两边都补，漏一处编译不过
 * - 缓存 key 只在 cacheKey() 一处生成，Provider 不再解析字符串
 */

export enum ResourceType {
  Album = 0,
  FeedPromote = 1,
  FeedLatest = 2,
  FeedCategory = 3,
  FeedSearch = 4,
  FeedFavorite = 5,
  FeedWatch = 6,
  FeedMore = 7,
  FeedWeekly = 8,
  Comments = 9,
  NovelList = 10,
  NovelSearch = 11,
  NovelDetail = 12,
  NovelComments = 13,
  NovelChapterText = 14,
  WeekMeta = 15,
  WeekList = 16
}

export class DataResource {
  type: ResourceType = ResourceType.Album;

  /** Album */
  albumId: number = 0;

  /** 列表分页：从 0 或 1 开始由资源类型决定 */
  page: number = 0;

  /** FeedCategory */
  category: string = '';
  /** FeedCategory / FeedSearch / FeedFavorite */
  order: string = '';

  /** FeedSearch */
  keyword: string = '';
  searchType: string = '';
  year: string = '';
  month: string = '';

  /** FeedFavorite */
  folder: string = '';

  /** FeedMore */
  sectionId: string = '';

  /** FeedWeekly */
  weeklyType: string = '';
  date: number = 0;

  /** Comments */
  kind: string = '';
  ownerId: string = '';

  /** NovelList：时间筛选 t */
  novelDate: string = '';
  /** NovelDetail / NovelChapterText */
  novelId: number = 0;
  /** NovelChapterText */
  ncid: string = '';
  novelLang: string = '';
  /** WeekList：期数 id 与分类 type */
  weekId: string = '';
  weekType: string = '';

  static album(albumId: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.Album;
    r.albumId = albumId;
    return r;
  }

  static feedPromote(): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedPromote;
    return r;
  }

  static feedLatest(page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedLatest;
    r.page = page;
    return r;
  }

  static feedCategory(category: string, order: string, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedCategory;
    r.category = category;
    r.order = order;
    r.page = page;
    return r;
  }

  static feedSearch(keyword: string, order: string, searchType: string,
    year: string, month: string, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedSearch;
    r.keyword = keyword;
    r.order = order;
    r.searchType = searchType;
    r.year = year;
    r.month = month;
    r.page = page;
    return r;
  }

  static feedFavorite(folder: string, order: string, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedFavorite;
    r.folder = folder;
    r.order = order;
    r.page = page;
    return r;
  }

  static feedWatch(page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedWatch;
    r.page = page;
    return r;
  }

  static feedMore(sectionId: string, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedMore;
    r.sectionId = sectionId;
    r.page = page;
    return r;
  }

  static feedWeekly(weeklyType: string, date: number, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.FeedWeekly;
    r.weeklyType = weeklyType;
    r.date = date;
    r.page = page;
    return r;
  }

  static comments(kind: string, ownerId: string, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.Comments;
    r.kind = kind;
    r.ownerId = ownerId;
    r.page = page;
    return r;
  }

  static novelList(order: string, date: string): DataResource {
    let r = new DataResource();
    r.type = ResourceType.NovelList;
    r.order = order;
    r.novelDate = date;
    return r;
  }

  static novelSearch(query: string): DataResource {
    let r = new DataResource();
    r.type = ResourceType.NovelSearch;
    r.keyword = query;
    return r;
  }

  static novelDetail(novelId: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.NovelDetail;
    r.novelId = novelId;
    return r;
  }

  static novelComments(novelId: string, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.NovelComments;
    r.ownerId = novelId;
    r.page = page;
    return r;
  }

  static novelChapterText(novelId: number, ncid: string, lang: string): DataResource {
    let r = new DataResource();
    r.type = ResourceType.NovelChapterText;
    r.novelId = novelId;
    r.ncid = ncid;
    r.novelLang = lang;
    return r;
  }

  static weekMeta(): DataResource {
    let r = new DataResource();
    r.type = ResourceType.WeekMeta;
    return r;
  }

  static weekList(weekId: string, weekType: string, page: number): DataResource {
    let r = new DataResource();
    r.type = ResourceType.WeekList;
    r.weekId = weekId;
    r.weekType = weekType;
    r.page = page;
    return r;
  }

  /** 缓存 key 的唯一生成入口 */
  cacheKey(): string {
    switch (this.type) {
      case ResourceType.Album:
        return `album:${this.albumId}`;
      case ResourceType.FeedPromote:
        return 'feed:promote';
      case ResourceType.FeedLatest:
        return `feed:latest:p${this.page}`;
      case ResourceType.FeedCategory:
        return `feed:cat:${this.category}:${this.order}:p${this.page}`;
      case ResourceType.FeedSearch:
        return `feed:search:${this.keyword}:${this.order}:${this.searchType}:`
          + `${this.year}:${this.month}:p${this.page}`;
      case ResourceType.FeedFavorite:
        return `feed:fav:${this.folder}:${this.order}:p${this.page}`;
      case ResourceType.FeedWatch:
        return `feed:watch:p${this.page}`;
      case ResourceType.FeedMore:
        return `feed:more:${this.sectionId}:p${this.page}`;
      case ResourceType.FeedWeekly:
        return `feed:weekly:${this.weeklyType}:${this.date}:p${this.page}`;
      case ResourceType.Comments:
        return `comments:${this.kind}:${this.ownerId}:p${this.page}`;
      case ResourceType.NovelList:
        return `novel:list:${this.order}:${this.novelDate}`;
      case ResourceType.NovelSearch:
        return `novel:search:${this.keyword}`;
      case ResourceType.NovelDetail:
        return `novel:detail:${this.novelId}`;
      case ResourceType.NovelComments:
        return `comments:novel:${this.ownerId}:p${this.page}`;
      case ResourceType.NovelChapterText:
        return `novel:chapter:${this.novelId}:${this.ncid}:${this.novelLang}`;
      case ResourceType.WeekMeta:
        return 'week:meta';
      case ResourceType.WeekList:
        return `week:list:${this.weekId}:${this.weekType}:p${this.page}`;
      default:
        return 'unknown';
    }
  }
}
