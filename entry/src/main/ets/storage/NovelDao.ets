import { relationalStore } from '@kit.ArkData';
import { NovelItemRaw } from '../models/dto/ApiDto';
import {
  Novel,
  NovelChapter,
  NovelChapterText,
  NovelChapterTextPatch,
  NovelPatch,
  novelPatchFromListItem,
  NovelRelatedRef,
} from '../models/Novel';
import { AppDatabase, TABLE_NOVEL, TABLE_NOVEL_CHAPTER, TABLE_NOVEL_CHAPTER_TEXT, } from './AppDatabase';

/**
 * 一部小说的持久化入口（DAO），与 AlbumDao 同套路：
 * - 表是唯一数据源：网络响应只写表，页面写完再读表展示
 * - novel 一行存摘要/详情字段，novel_chapter 按 (novel_id, ncid) 存目录，
 *   novel_chapter_text 按 (novel_id, ncid) 存正文（与目录分表，避免目录刷新清掉正文）
 * - 列表顺序不落库，只存在于页面内存
 *
 * 读接口同步（querySqlSync），写入走列级 UPSERT：只覆盖 patch 里出现的字段。
 */
export class NovelDao {
  private static instance: NovelDao | null = null;
  private db: relationalStore.RdbStore;

  private constructor(db: relationalStore.RdbStore) {
    this.db = db;
  }

  static async getInstance(): Promise<NovelDao> {
    if (NovelDao.instance === null) {
      let db = await AppDatabase.getInstance();
      NovelDao.instance = new NovelDao(db);
    }
    return NovelDao.instance;
  }

  // ─── 读取 ───

  /** 只缓存小说摘要（列表接口字段），不写列表顺序 */
  static async cacheList(list: NovelItemRaw[]): Promise<void> {
    let dao = await NovelDao.getInstance();
    for (let item of list) {
      let novelId = Number(item.id) || 0;
      if (novelId <= 0) {
        continue;
      }
      dao.updateNovel(novelId, novelPatchFromListItem(item));
    }
  }

  private static novelFromRow(rs: relationalStore.ResultSet): Novel {
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      name: rs.getString(rs.getColumnIndex('name')),
      author: rs.getString(rs.getColumnIndex('author')),
      image: rs.getString(rs.getColumnIndex('image')),
      lastChapterTitle: rs.getString(rs.getColumnIndex('last_chapter_title')),
      description: rs.getString(rs.getColumnIndex('description')),
      tags: NovelDao.jsonArray(rs.getString(rs.getColumnIndex('tags'))),
      serialStatus: rs.getString(rs.getColumnIndex('serial_status')),
      addTime: rs.getString(rs.getColumnIndex('add_time')),
      updateTime: rs.getString(rs.getColumnIndex('update_time')),
      chapters: [],
      related: NovelDao.jsonRelated(rs.getString(rs.getColumnIndex('related'))),
      totalViews: NovelDao.nullString(rs, 'total_views'),
      likes: NovelDao.nullString(rs, 'likes'),
      fetchedAt: rs.getLong(rs.getColumnIndex('fetched_at')),
      updatedAt: rs.getLong(rs.getColumnIndex('updated_at')),
    } as Novel;
  }

  private static fetchedValue(value: string | number, fetchedAt: number): relationalStore.ValueType {
    return fetchedAt === 0 ? null : value;
  }

  // ─── 写入 ───

  private static nullString(rs: relationalStore.ResultSet, column: string): string {
    let idx = rs.getColumnIndex(column);
    return rs.isColumnNull(idx) ? '' : rs.getString(idx);
  }

  private static jsonArray(raw: string): string[] {
    if (!raw) {
      return [];
    }
    try {
      return JSON.parse(raw) as string[];
    } catch {
      return [];
    }
  }

  /** 章节目录整体替换（只有详情接口给了 series 时才调用） */

  private static jsonRelated(raw: string): NovelRelatedRef[] {
    if (!raw) {
      return [];
    }
    try {
      return JSON.parse(raw) as NovelRelatedRef[];
    } catch {
      return [];
    }
  }

  /** 读一部小说：novel 一行 + novel_chapter 按 sort 组装，未命中返回 null */
  get(novelId: number): Novel | null {
    let rs = this.db.querySqlSync(`SELECT * FROM ${TABLE_NOVEL} WHERE id = ?`, [novelId]);
    try {
      if (!rs.goToFirstRow()) {
        return null;
      }
      let novel = NovelDao.novelFromRow(rs);
      novel.chapters = this.readChapters(novelId);
      return novel;
    } finally {
      rs.close();
    }
  }

  /** 读单章正文：未落库返回 null */
  getChapterText(novelId: number, ncid: string): NovelChapterText | null {
    let rs = this.db.querySqlSync(
      `SELECT name, content, related, fetched_at FROM ${TABLE_NOVEL_CHAPTER_TEXT}
       WHERE novel_id = ? AND ncid = ?`, [novelId, ncid]);
    try {
      if (!rs.goToFirstRow()) {
        return null;
      }
      let fetchedAt: number = rs.getLong(rs.getColumnIndex('fetched_at'));
      // fetched_at === 0 表示从未成功拉取正文，视为无本地内容
      if (fetchedAt === 0) {
        return null;
      }
      return {
        novelId: novelId,
        ncid: ncid,
        name: rs.getString(rs.getColumnIndex('name')),
        content: NovelDao.nullString(rs, 'content'),
        related: NovelDao.jsonRelated(NovelDao.nullString(rs, 'related')),
        fetchedAt: fetchedAt,
      } as NovelChapterText;
    } finally {
      rs.close();
    }
  }

  /**
   * 部分更新：只写 patch 里出现的列，其余列一律不动。
   * 列表接口只落摘要列；详情接口落全量字段与章节目录。
   */
  updateNovel(novelId: number, patch: NovelPatch): boolean {
    let at = Date.now();
    this.db.beginTransaction();
    try {
      this.upsertPatch(novelId, patch, at);
      if (patch.chapters !== undefined) {
        this.mergeChapters(novelId, patch.chapters);
      }
      this.db.commit();
    } catch (e) {
      this.db.rollBack();
      console.warn(`[NovelDao] update failed ${novelId}: ${JSON.stringify(e)}`);
      return false;
    }
    return true;
  }

  /**
   * 单章正文增量更新：只覆盖 patch 出现的列，其余列保持原值。
   * 列级 UPSERT，与 updateNovel / AlbumDao 同口径。
   */
  updateChapterText(novelId: number, ncid: string, patch: NovelChapterTextPatch): boolean {
    this.db.beginTransaction();
    try {
      let cols: string[] = ['novel_id', 'ncid'];
      let vals: relationalStore.ValueType[] = [novelId, ncid];
      let fetchedAt: number = patch.fetchedAt !== undefined ? patch.fetchedAt : 0;
      if (patch.fetchedAt !== undefined) {
        cols.push('fetched_at');
        vals.push(patch.fetchedAt);
      }
      if (patch.name !== undefined) {
        cols.push('name');
        vals.push(patch.name);
      }
      if (patch.content !== undefined) {
        cols.push('content');
        vals.push(NovelDao.fetchedValue(patch.content, fetchedAt));
      }
      if (patch.related !== undefined) {
        cols.push('related');
        vals.push(NovelDao.fetchedValue(JSON.stringify(patch.related), fetchedAt));
      }
      if (cols.length === 2) {
        this.db.commit();
        return true;
      }
      let marks: string[] = [];
      let updates: string[] = [];
      for (let col of cols) {
        marks.push('?');
        if (col !== 'novel_id' && col !== 'ncid') {
          updates.push(`${col} = excluded.${col}`);
        }
      }
      this.db.executeSync(
        `INSERT INTO ${TABLE_NOVEL_CHAPTER_TEXT} (${cols.join(', ')}) VALUES (${marks.join(', ')})
         ON CONFLICT(novel_id, ncid) DO UPDATE SET ${updates.join(', ')}`, vals);
      this.db.commit();
      return true;
    } catch (e) {
      this.db.rollBack();
      console.warn(`[NovelDao] update chapter text failed ${novelId}:${ncid}: ${JSON.stringify(e)}`);
      return false;
    }
  }

  /** 删除一部小说：三张表里该 novel 的行 */
  remove(novelId: number): void {
    this.db.beginTransaction();
    try {
      this.db.executeSync(`DELETE FROM ${TABLE_NOVEL_CHAPTER_TEXT} WHERE novel_id = ?`, [novelId]);
      this.db.executeSync(`DELETE FROM ${TABLE_NOVEL_CHAPTER} WHERE novel_id = ?`, [novelId]);
      this.db.executeSync(`DELETE FROM ${TABLE_NOVEL} WHERE id = ?`, [novelId]);
      this.db.commit();
    } catch (e) {
      this.db.rollBack();
      console.warn(`[NovelDao] remove rows failed ${novelId}: ${JSON.stringify(e)}`);
    }
  }

  // ─── 行 → 实体 ───

  /** 枚举库中已有的小说 ID（供清理、统计、批量操作使用） */
  getAllNovelIds(): number[] {
    let ids: number[] = [];
    let rs = this.db.querySqlSync(`SELECT id FROM ${TABLE_NOVEL} ORDER BY updated_at DESC`);
    try {
      while (rs.goToNextRow()) {
        ids.push(rs.getLong(rs.getColumnIndex('id')));
      }
    } finally {
      rs.close();
    }
    return ids;
  }

  private readChapters(novelId: number): NovelChapter[] {
    let rs = this.db.querySqlSync(
      `SELECT ncid, id, title, sort, is_new, need_buy_nc, is_buy_ok FROM ${TABLE_NOVEL_CHAPTER}
       WHERE novel_id = ? ORDER BY sort`, [novelId]);
    let chapters: NovelChapter[] = [];
    try {
      while (rs.goToNextRow()) {
        chapters.push({
          id: rs.getLong(rs.getColumnIndex('id')),
          ncid: rs.getString(rs.getColumnIndex('ncid')),
          title: rs.getString(rs.getColumnIndex('title')),
          sort: rs.getLong(rs.getColumnIndex('sort')),
          isNew: rs.getLong(rs.getColumnIndex('is_new')) === 1,
          needBuyNc: rs.getLong(rs.getColumnIndex('need_buy_nc')) === 1,
          isBuyOk: rs.getLong(rs.getColumnIndex('is_buy_ok')) === 1,
        } as NovelChapter);
      }
    } finally {
      rs.close();
    }
    return chapters;
  }

  /**
   * 列级 UPSERT：INSERT 只带 patch 出现的列（未出现的走 DDL 默认值），
   * 冲突时也只更新这些列。
   */
  private upsertPatch(novelId: number, patch: NovelPatch, at: number): void {
    let cols: string[] = ['id', 'updated_at'];
    let vals: relationalStore.ValueType[] = [novelId, at];
    if (patch.name !== undefined) {
      cols.push('name');
      vals.push(patch.name);
    }
    if (patch.author !== undefined) {
      cols.push('author');
      vals.push(patch.author);
    }
    if (patch.image !== undefined) {
      cols.push('image');
      vals.push(patch.image);
    }
    if (patch.lastChapterTitle !== undefined) {
      cols.push('last_chapter_title');
      vals.push(patch.lastChapterTitle);
    }
    if (patch.description !== undefined) {
      cols.push('description');
      vals.push(patch.description);
    }
    if (patch.tags !== undefined) {
      cols.push('tags');
      vals.push(JSON.stringify(patch.tags));
    }
    if (patch.serialStatus !== undefined) {
      cols.push('serial_status');
      vals.push(patch.serialStatus);
    }
    if (patch.addTime !== undefined) {
      cols.push('add_time');
      vals.push(patch.addTime);
    }
    if (patch.updateTime !== undefined) {
      cols.push('update_time');
      vals.push(patch.updateTime);
    }
    if (patch.related !== undefined) {
      cols.push('related');
      vals.push(JSON.stringify(patch.related));
    }
    if (patch.fetchedAt !== undefined) {
      cols.push('fetched_at');
      vals.push(patch.fetchedAt);
    }
    let fetchedAt: number = patch.fetchedAt !== undefined ? patch.fetchedAt : 0;
    if (patch.totalViews !== undefined) {
      cols.push('total_views');
      vals.push(NovelDao.fetchedValue(patch.totalViews, fetchedAt));
    }
    if (patch.likes !== undefined) {
      cols.push('likes');
      vals.push(NovelDao.fetchedValue(patch.likes, fetchedAt));
    }
    let marks: string[] = [];
    let updates: string[] = [];
    for (let col of cols) {
      marks.push('?');
      if (col !== 'id') {
        updates.push(`${col} = excluded.${col}`);
      }
    }
    this.db.executeSync(
      `INSERT INTO ${TABLE_NOVEL} (${cols.join(', ')}) VALUES (${marks.join(', ')})
       ON CONFLICT(id) DO UPDATE SET ${updates.join(', ')}`, vals);
  }

  /**
   * 章节目录增量替换：逐章 UPSERT（用哪些字段覆盖哪些字段），
   * 仅删除服务端已不再返回的章节，不整表 DELETE + INSERT 重建。
   */
  private mergeChapters(novelId: number, chapters: NovelChapter[]): void {
    let keep: Set<string> = new Set<string>();
    for (let ch of chapters) {
      if (ch.ncid.length === 0) {
        continue;
      }
      keep.add(ch.ncid);
      this.db.executeSync(
        `INSERT INTO ${TABLE_NOVEL_CHAPTER}
           (novel_id, ncid, id, title, sort, is_new, need_buy_nc, is_buy_ok)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(novel_id, ncid) DO UPDATE SET
           id = excluded.id, title = excluded.title, sort = excluded.sort,
           is_new = excluded.is_new, need_buy_nc = excluded.need_buy_nc,
           is_buy_ok = excluded.is_buy_ok`,
        [novelId, ch.ncid, ch.id, ch.title, ch.sort,
          ch.isNew ? 1 : 0, ch.needBuyNc ? 1 : 0, ch.isBuyOk ? 1 : 0]);
    }
    for (let oldNcid of this.readChapterNcids(novelId)) {
      if (!keep.has(oldNcid)) {
        this.db.executeSync(
          `DELETE FROM ${TABLE_NOVEL_CHAPTER} WHERE novel_id = ? AND ncid = ?`,
          [novelId, oldNcid]);
      }
    }
  }

  private readChapterNcids(novelId: number): string[] {
    let ncids: string[] = [];
    let rs = this.db.querySqlSync(
      `SELECT ncid FROM ${TABLE_NOVEL_CHAPTER} WHERE novel_id = ?`, [novelId]);
    try {
      while (rs.goToNextRow()) {
        ncids.push(rs.getString(rs.getColumnIndex('ncid')));
      }
    } finally {
      rs.close();
    }
    return ncids;
  }
}
