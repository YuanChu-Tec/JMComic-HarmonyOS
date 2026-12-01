/** 列表数据快照：页面拿到的统一形状 */
import { AlbumViewModel } from '../models/Album';
import { FeedAlbums } from '../models/AlbumFeed';
import { ApiService } from '../network/ApiService';
import { DataEntry } from './DataRepository';

export interface FeedSnapshot extends DataEntry {
  albums: AlbumViewModel[];
  total: number;
  updatedAt: number;
}

/** feed → 快照：view model 转换的唯一入口 */
export function feedToSnapshot(feed: FeedAlbums, api: ApiService): FeedSnapshot {
  let albums: AlbumViewModel[] = [];
  if (feed.sections.length > 0) {
    for (let album of feed.sections[0].albums) {
      albums.push(AlbumViewModel.fromAlbum(album,
        api.coverSource(album.id, '_3x4', album.imageName)));
    }
  }
  return {
    albums: albums,
    total: feed.total,
    updatedAt: feed.updatedAt
  } as FeedSnapshot;
}
