/**
 * 首页 promote 多分区快照。
 * 所有 pageN 分页列表已统一由 PagedFeedProvider 负责。
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { albumToJmAlbumInfo, JmAlbumInfo } from '../models/Album';
import { FEED_HOME_LATEST, FEED_HOME_PROMOTE, FeedAlbums } from '../models/AlbumFeed';
import { DataEntry, DataProvider } from './DataRepository';
import { dataOf } from './FeedUtil';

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
