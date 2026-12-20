/**
 * 评论分页的数据提供者。
 *
 * 评论走 CacheManager 的页缓存（自带时间戳 TTL），与 feed 表是两套存储。
 * key 格式：comment:{kind}:{ownerId}:p{page}
 */

import { ApiService } from '../network/ApiService';
import { CacheManager } from '../services/CacheManager';
import { CommentInfo, parseCommentRaw } from '../models/ComicAlbum';
import { CommentInfoRaw } from '../models/dto/ApiDto';
import { DataEntry, DataProvider } from './DataRepository';
import { parseTrailingNumber } from './FeedUtil';

/** 评论一页的快照 */
export interface CommentPageSnapshot extends DataEntry {
  comments: CommentInfo[];
  total: number;
  page: number;
}

/** 论坛评论在缓存里的固定 ownerId（接口不收 ownerId，缓存需要区分归属） */
export const FORUM_OWNER_ID: string = 'forum';

interface ParsedCommentKey {
  kind: string;
  ownerId: string;
  page: number;
}

/** 评论 Provider：key = comment:{kind}:{ownerId}:p{page} */
export class CommentPageProvider implements DataProvider {
  readonly type: string = 'commentPage';

  private api: ApiService = ApiService.getInstance();

  /** 生成 key，供页面调用，避免两边格式不一致 */
  static key(kind: string, ownerId: string, page: number): string {
    return `comment:${kind}:${ownerId}:p${page}`;
  }

  private parseKey(key: string): ParsedCommentKey | null {
    let page = parseTrailingNumber(key, ':p');
    if (page < 1) {
      return null;
    }
    let parts = key.substring(0, key.lastIndexOf(':p')).split(':');
    // comment : kind : ownerId
    if (parts.length < 3) {
      return null;
    }
    return { kind: parts[1], ownerId: parts[2], page: page } as ParsedCommentKey;
  }

  async readLocal(key: string): Promise<DataEntry | null> {
    let parsed = this.parseKey(key);
    if (parsed === null) {
      return null;
    }
    let cache = await CacheManager.getInstance();
    // 用原始读：过期与否由调用方选的策略决定，否则 TTL 为 0 时连刚写入的都读不回来
    let entry = cache.loadCommentPageRaw(parsed.kind, parsed.ownerId, parsed.page);
    if (entry === null) {
      return null;
    }
    let raws = JSON.parse(entry.data) as CommentInfoRaw[];
    let comments = raws.map((raw: CommentInfoRaw) => parseCommentRaw(raw));
    return { comments: comments, total: entry.total, page: parsed.page } as CommentPageSnapshot;
  }

  async fetch(key: string): Promise<void> {
    let parsed = this.parseKey(key);
    if (parsed === null) {
      return;
    }
    // 论坛评论的 ownerId 在缓存里固定为 forum，但接口不收 ownerId
    let owner = parsed.ownerId === FORUM_OWNER_ID ? '' : parsed.ownerId;
    let data = await this.api.getComments(parsed.kind, owner, parsed.page);
    let list = data.list !== undefined && data.list !== null ? data.list : [];
    let cache = await CacheManager.getInstance();
    cache.saveCommentPage(parsed.kind, parsed.ownerId, parsed.page, JSON.stringify(list), data.total);
  }
}
