/**
 * 首页列表与「分区更多」列表的数据提供者。
 *
 * - homeFeed：FEED_HOME_PROMOTE 多分区快照；FEED_HOME_LATEST 仅为旧数据兼容
 * - moreFeed：`latest:p{N}` 最新上传分页；`more:{feedKey}:{sectionKey}:p{N}` 分区后续页
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { JmAlbumInfo, albumToJmAlbumInfo } from '../models/Album';
import { FEED_HOME_LATEST, FEED_HOME_PROMOTE, FEED_LATEST, FeedAlbums } from '../models/AlbumFeed';
import { DataEntry, DataProvider } from './DataRepository';
import { dataOf, parseTrailingNumber, readSingleSection } from './FeedUtil';
import { MORE_FEED_PREFIX } from '../common/Constants';

/** 首页一个分区的快照 */
export interface HomeSectionSnapshot {
  key: string;
  title: string;
  albums: JmAlbumInfo[];
}

/** 首页列表快照（latest 单分区 / promote 多分区） */
export interface HomeFeedSnapshot extends DataEntry {
  sections: HomeSectionSnapshot[];
  updatedAt: number;
}



/** feed → 分区快照 */
function toSections(feed: FeedAlbums): HomeSectionSnapshot[] {
  let sections: HomeSectionSnapshot[] = [];
  for (let section of feed.sections) {
    sections.push({
      key: section.key,
      title: section.title,
      albums: section.albums.map((album) => albumToJmAlbumInfo(album))
    } as HomeSectionSnapshot);
  }
  return sections;
}

/** 首页列表：latest / promote */
export class HomeFeedProvider implements DataProvider {
  readonly type: string = 'homeFeed';

  private api: ApiService = ApiService.getInstance();

  async readLocal(key: string): Promise<DataEntry | null> {
    let feed = await AlbumDao.loadFeed(key);
    if (feed.sections.length === 0) {
      return null;
    }
    return { sections: toSections(feed), updatedAt: feed.updatedAt } as HomeFeedSnapshot;
  }

  async fetch(key: string): Promise<void> {
    if (key === FEED_HOME_LATEST) {
      let data = dataOf(await this.api.latest(0));
      if (data === null) {
        return;
      }
      await AlbumDao.saveFeed(FEED_HOME_LATEST, data, -1);
      return;
    }
    if (key === FEED_HOME_PROMOTE) {
      let data = dataOf(await this.api.main());
      if (data === null) {
        return;
      }
      await AlbumDao.savePromoteFeed(FEED_HOME_PROMOTE, data);
    }
  }
}

/** 分区「更多」页：按页拉取某个分区 */
export class MoreFeedProvider implements DataProvider {
  readonly type: string = 'moreFeed';

  private api: ApiService = ApiService.getInstance();

  /** 分区更多页 key 前缀：more:{feedKey}:{sectionKey}:p */
  static prefix(feedKey: string, sectionKey: string): string {
    return `${MORE_FEED_PREFIX}${feedKey}:${sectionKey}:p`;
  }

  /** 最新上传分页 key：latest:p0、latest:p1... */
  static latestPageKey(page: number): string {
    return `${FEED_LATEST}:p${page}`;
  }

  /** 最新上传分页前缀，用于枚举已落库页 */
  static latestPrefix(): string {
    return `${FEED_LATEST}:p`;
  }

  async readLocal(key: string): Promise<DataEntry | null> {
    return readSingleSection(key);
  }

  async fetch(key: string): Promise<void> {
    let latestPage = this.parseLatestPage(key);
    if (latestPage >= 0) {
      let latestData = dataOf(await this.api.latest(latestPage));
      if (latestData === null) {
        return;
      }
      await AlbumDao.saveFeed(key, latestData, -1);
      return;
    }
    let parsed = this.parseKey(key);
    if (parsed === null) {
      return;
    }
    if (parsed.feedKey === FEED_HOME_LATEST) {
      let data = dataOf(await this.api.latest(parsed.page));
      if (data === null) {
        return;
      }
      await AlbumDao.saveFeed(key, data, -1);
      return;
    }
    // promote：官方 promote_list 用分区 id + page 拉取，返回 { list, total }
    let data = dataOf(await this.api.more(parsed.sectionKey, parsed.page));
    if (data === null) {
      return;
    }
    let total = Number(data.total);
    await AlbumDao.saveFeed(key, data.list, isNaN(total) ? -1 : total);
  }

  /** 解析 latest:p{N}；不是该前缀返回 -1 */
  private parseLatestPage(key: string): number {
    let prefix = MoreFeedProvider.latestPrefix();
    if (!key.startsWith(prefix)) {
      return -1;
    }
    return parseTrailingNumber(key, ':p');
  }

  /** 解析 more:{feedKey}:{sectionKey}:p{N} */
  private parseKey(key: string): ParsedMoreKey | null {
    if (!key.startsWith(MORE_FEED_PREFIX)) {
      return null;
    }
    let body = key.substring(MORE_FEED_PREFIX.length);
    let page = parseTrailingNumber(body, ':p');
    if (page < 0) {
      return null;
    }
    let rest = body.substring(0, body.lastIndexOf(':p'));
    let feedKey = '';
    if (rest.startsWith(FEED_HOME_LATEST)) {
      feedKey = FEED_HOME_LATEST;
    } else if (rest.startsWith(FEED_HOME_PROMOTE)) {
      feedKey = FEED_HOME_PROMOTE;
    } else {
      return null;
    }
    let sectionKey = rest.substring(feedKey.length + 1);
    if (sectionKey.length === 0) {
      return null;
    }
    return { feedKey: feedKey, sectionKey: sectionKey, page: Math.floor(page) } as ParsedMoreKey;
  }
}

interface ParsedMoreKey {
  feedKey: string;
  sectionKey: string;
  page: number;
}
