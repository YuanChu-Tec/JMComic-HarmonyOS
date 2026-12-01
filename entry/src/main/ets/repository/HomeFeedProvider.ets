/**
 * 首页列表与「分区更多」列表的数据提供者。
 *
 * - homeFeed：FEED_HOME_LATEST / FEED_HOME_PROMOTE，整表一个 key，不分页
 * - moreFeed：`more:{feedKey}:{sectionKey}:p{N}`，按页拉取某个分区的后续内容
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { JmAlbumInfo, albumToJmAlbumInfo } from '../models/Album';
import { FEED_HOME_LATEST, FEED_HOME_PROMOTE, FeedAlbums } from '../models/AlbumFeed';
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
      let data = dataOf(await this.api.getLatest(0));
      if (data === null) {
        return;
      }
      await AlbumDao.saveFeed(FEED_HOME_LATEST, data, -1);
      return;
    }
    if (key === FEED_HOME_PROMOTE) {
      let data = dataOf(await this.api.getPromote(0));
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

  /** key 前缀：more:{feedKey}:{sectionKey}:p */
  static prefix(feedKey: string, sectionKey: string): string {
    return `${MORE_FEED_PREFIX}${feedKey}:${sectionKey}:p`;
  }

  async readLocal(key: string): Promise<DataEntry | null> {
    return readSingleSection(key);
  }

  async fetch(key: string): Promise<void> {
    let parsed = this.parseKey(key);
    if (parsed === null) {
      return;
    }
    if (parsed.feedKey === FEED_HOME_LATEST) {
      let data = dataOf(await this.api.getLatest(parsed.page));
      if (data === null) {
        return;
      }
      await AlbumDao.saveFeed(key, data, -1);
      return;
    }
    // promote：先从本地首页 feed 里取该分区的标题，再按标题匹配服务器返回的分段
    let title = await this.sectionTitleOf(parsed.feedKey, parsed.sectionKey);
    let sections = dataOf(await this.api.getPromote(parsed.page));
    if (sections === null) {
      return;
    }
    for (let section of sections) {
      if (section.title === title) {
        let content = section.content;
        if (content === undefined || content === null) {
          return;
        }
        await AlbumDao.saveFeed(key, content, -1);
        return;
      }
    }
  }

  /** 从本地首页 feed 里取某个分区的标题；找不到返回空串 */
  private async sectionTitleOf(feedKey: string, sectionKey: string): Promise<string> {
    let source = await AlbumDao.loadFeed(feedKey);
    for (let section of source.sections) {
      if (section.key === sectionKey) {
        return section.title;
      }
    }
    return '';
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
