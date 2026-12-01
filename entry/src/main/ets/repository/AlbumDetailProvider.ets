/**
 * 单本漫画详情的数据提供者。
 *
 * 与列表不同，详情是实体型数据：一个 key 对应一部漫画的完整实体（含章节目录）。
 * 页面只给 albumId，不关心本地有没有、要不要联网。
 */

import { ApiService } from '../network/ApiService';
import { AlbumDao } from '../storage/AlbumDao';
import { ComicAlbum } from '../models/ComicAlbum';
import { JmAlbumDetail } from '../models/dto/ApiDto';
import { DataEntry, DataProvider } from './DataRepository';
import { dataOf } from './FeedUtil';

/** 详情快照：一部漫画实体 */
export interface AlbumDetailSnapshot extends DataEntry {
  album: ComicAlbum;
}

/** 详情 Provider：key = album:{id} */
export class AlbumDetailProvider implements DataProvider {
  readonly type: string = 'albumDetail';

  private api: ApiService = ApiService.getInstance();

  /** 从 key 解析 albumId */
  private idOf(key: string): number {
    let idx = key.lastIndexOf(':');
    if (idx < 0) {
      return -1;
    }
    let id = Number(key.substring(idx + 1));
    return Number.isFinite(id) && id > 0 ? Math.floor(id) : -1;
  }

  async readLocal(key: string): Promise<DataEntry | null> {
    let id = this.idOf(key);
    if (id <= 0) {
      return null;
    }
    let album = await AlbumDao.load(id);
    if (album === null) {
      return null;
    }
    return { album: album } as AlbumDetailSnapshot;
  }

  async fetch(key: string): Promise<void> {
    let id = this.idOf(key);
    if (id <= 0) {
      return;
    }
    let data = dataOf(await this.api.getAlbumDetail(id));
    if (data === null) {
      return;
    }
    await AlbumDao.saveFromDetail(data as JmAlbumDetail);
  }
}
