import {
  NovelChapterTextRaw,
  NovelDetailRaw,
  NovelItemRaw,
  NovelRelatedRaw,
  NovelSeriesRaw,
} from './dto/ApiDto';

/**
 * 一部小说的完整数据模型（纯类型 + 纯函数，无 IO）
 *
 * 按官方接口分块，每块只存一份：
 * - novel:         /novels 列表摘要、/novel 详情 → novel 表 → Novel
 * - novel_chapter: /novel 的 series → novel_chapter 表（目录）
 * - novel_chapter_text: /novelchapters 的 content（HTML）→ novel_chapter_text 表 → NovelChapterText
 *   正文是几 KB 的纯文本，与漫画二进制 PNG 不同：直接入 RDB，不建文件仓库；
 *   与目录分表，避免详情刷新重建目录时清掉已拉取的正文。
 *
 * 与 ComicAlbum 的差异（对齐官方小说接口，不套用漫画字段）：
 * - author 为单字符串（漫画为 string[]）
 * - 章节主键是 NCID，另有 new / is_need_buy_nc / is_buy_ok
 * - 有 serial_status（连载状态）与 update_time（更新日期）
 * - total_views / likes 属于可刷新统计列（fetchedAt === 0 时落库写 NULL）
 *
 * 依赖方向：仅依赖底层 dto/ApiDto.ets（服务器契约）。
 */
export interface Novel {
  // ── 身份 ──
  id: number;
  name: string;

  // ── 基本展示 ──
  author: string;

  /** 封面（服务器原始字段 image / images，不存拼好的 URL） */
  image: string;

  /** 列表接口返回的最近章节标题 */
  lastChapterTitle: string;

  // ── 简介与标签 ──
  description: string;
  tags: string[];

  // ── 状态与时间 ──
  /** 连载状态（服务器 serial_status，"Ongoing" 表示连载中） */
  serialStatus: string;

  /** 上架日期（服务器 addtime） */
  addTime: string;

  /** 更新日期（服务器 update_time，缺省回退 addtime） */
  updateTime: string;

  // ── 章节目录与关联推荐 ──
  chapters: NovelChapter[];
  related: NovelRelatedRef[];

  // ── 实时统计（服务器下发；'' 表示从未拉取）──
  totalViews: string;
  likes: string;

  // ── 拉取游标 ──
  /** 统计与详情字段最后一次拉取时间，0 表示从未拉取 */
  fetchedAt: number;

  // ── 本地元数据 ──
  /** 本实体最后一次从服务器刷新的时间 */
  updatedAt: number;
}

/** 小说章节目录项（对应详情 series[]） */
export interface NovelChapter {
  /** 数值化章节 id（缺省回退 NCID 数值） */
  id: number;

  /** 章节阅读接口用主键 NCID（字符串形态） */
  ncid: string;
  title: string;
  sort: number;

  /** 是否最新章节 */
  isNew: boolean;

  /** 是否需要购买 */
  needBuyNc: boolean;

  /** 是否已购买解锁 */
  isBuyOk: boolean;
}

/** 单章正文部分更新：只覆盖出现的字段，未出现的保持原值 */
export interface NovelChapterTextPatch {
  name?: string;
  content?: string;
  related?: NovelRelatedRef[];
  fetchedAt?: number;
}

/** 小说关联推荐（对应 related_list[]） */
export interface NovelRelatedRef {
  id: number;
  name: string;
  image: string;
  author: string;
}

/**
 * 单章正文实体（对应官方 /novelchapters 的 novelReadDetail）。
 * 落在 novel_chapter_text 表，按 (novelId, ncid) 独立存储，与目录表分开。
 */
export interface NovelChapterText {
  novelId: number;
  ncid: string;

  /** 章节标题（服务器 name） */
  name: string;

  /** 章节正文 HTML（官方按 </p> 分段渲染） */
  content: string;
  related: NovelRelatedRef[];
  fetchedAt: number;
}

/**
 * 小说部分更新：只覆盖出现的字段，未出现的保持原值。
 * 列表接口只返回摘要时用 novelPatchFromListItem()，详情接口用 novelPatchFromDetail()。
 */
export interface NovelPatch {
  name?: string;
  author?: string;
  image?: string;
  lastChapterTitle?: string;
  description?: string;
  tags?: string[];
  serialStatus?: string;
  addTime?: string;
  updateTime?: string;
  chapters?: NovelChapter[];
  related?: NovelRelatedRef[];
  totalViews?: string;
  likes?: string;
  fetchedAt?: number;
}

// ─── 纯数据操作（无副作用、无 IO）───

/** 空实体骨架 */
export function emptyNovel(novelId: number): Novel {
  return {
    id: novelId,
    name: '',
    author: '',
    image: '',
    lastChapterTitle: '',
    description: '',
    tags: [],
    serialStatus: '',
    addTime: '',
    updateTime: '',
    chapters: [],
    related: [],
    totalViews: '',
    likes: '',
    fetchedAt: 0,
    updatedAt: Date.now(),
  } as Novel;
}

/** 把 patch 中的字段应用到实体（未出现的字段保持原值） */
export function applyNovelPatch(novel: Novel, patch: NovelPatch): void {
  if (patch.name !== undefined) {
    novel.name = patch.name;
  }
  if (patch.author !== undefined) {
    novel.author = patch.author;
  }
  if (patch.image !== undefined) {
    novel.image = patch.image;
  }
  if (patch.lastChapterTitle !== undefined) {
    novel.lastChapterTitle = patch.lastChapterTitle;
  }
  if (patch.description !== undefined) {
    novel.description = patch.description;
  }
  if (patch.tags !== undefined) {
    novel.tags = patch.tags;
  }
  if (patch.serialStatus !== undefined) {
    novel.serialStatus = patch.serialStatus;
  }
  if (patch.addTime !== undefined) {
    novel.addTime = patch.addTime;
  }
  if (patch.updateTime !== undefined) {
    novel.updateTime = patch.updateTime;
  }
  if (patch.chapters !== undefined) {
    novel.chapters = patch.chapters;
  }
  if (patch.related !== undefined) {
    novel.related = patch.related;
  }
  if (patch.totalViews !== undefined) {
    novel.totalViews = patch.totalViews;
  }
  if (patch.likes !== undefined) {
    novel.likes = patch.likes;
  }
  if (patch.fetchedAt !== undefined) {
    novel.fetchedAt = patch.fetchedAt;
  }
}

/** 列表项 DTO → 摘要 patch：只含列表页真正拿得到的字段 */
export function novelPatchFromListItem(item: NovelItemRaw): NovelPatch {
  return {
    name: item.name || '',
    author: item.author || '',
    image: item.image || '',
    lastChapterTitle: item.last_chapter_title || '',
  } as NovelPatch;
}

/** 详情 DTO → 全量 patch（含章节目录、标签、状态、统计与关联推荐） */
export function novelPatchFromDetail(dto: NovelDetailRaw): NovelPatch {
  let chapters: NovelChapter[] = [];
  if (dto.series && dto.series.length > 0) {
    for (let i = 0; i < dto.series.length; i++) {
      chapters.push(chapterFromSeries(dto.series[i], i));
    }
  }
  let patch: NovelPatch = {
    name: dto.name || '',
    author: dto.author || '',
    image: dto.images || '',
    description: dto.description || '',
    tags: dto.tags || [],
    serialStatus: dto.serial_status || '',
    addTime: dto.addtime || '',
    updateTime: dto.update_time || dto.addtime || '',
    chapters: chapters,
    related: relatedFromList(dto.related_list),
    fetchedAt: Date.now(),
  } as NovelPatch;
  if (dto.total_views !== undefined) {
    patch.totalViews = String(dto.total_views);
  }
  if (dto.likes !== undefined) {
    patch.likes = String(dto.likes);
  }
  return patch;
}

/** 详情 DTO → 完整实体（纯转换，目录只含目录字段） */
export function novelFromDetail(dto: NovelDetailRaw): Novel {
  let novel = emptyNovel(Number(dto.id) || 0);
  applyNovelPatch(novel, novelPatchFromDetail(dto));
  novel.updatedAt = Date.now();
  return novel;
}

/** 关联推荐 DTO → 摘要数组；undefined 表示响应未带 related_list */
export function relatedFromList(list: NovelRelatedRaw[] | undefined): NovelRelatedRef[] | undefined {
  if (!list) {
    return undefined;
  }
  let related: NovelRelatedRef[] = [];
  for (let r of list) {
    related.push({
      id: Number(r.id) || 0,
      name: r.name || '',
      image: r.image || '',
      author: r.author || '',
    } as NovelRelatedRef);
  }
  return related;
}

/** 单章正文 DTO → 部分更新 patch：响应未带的字段不覆盖本地已存值 */
export function novelChapterTextPatchFromRaw(raw: NovelChapterTextRaw): NovelChapterTextPatch {
  let patch: NovelChapterTextPatch = { fetchedAt: Date.now() } as NovelChapterTextPatch;
  if (raw.name !== undefined) {
    patch.name = raw.name;
  }
  if (raw.content !== undefined) {
    patch.content = raw.content;
  }
  if (raw.related_list !== undefined) {
    patch.related = relatedFromList(raw.related_list);
  }
  return patch;
}

/** 单章正文 DTO → 阅读快照（纯转换，用于内存快照 / 新记录） */
export function chapterTextFromRaw(
  novelId: number, ncid: string, raw: NovelChapterTextRaw
): NovelChapterText {
  return {
    novelId: novelId,
    ncid: ncid,
    name: raw.name || '',
    content: raw.content || '',
    related: relatedFromList(raw.related_list) ?? [],
    fetchedAt: Date.now(),
  } as NovelChapterText;
}

function chapterFromSeries(ep: NovelSeriesRaw, index: number): NovelChapter {
  let rawSort: number = typeof ep.sort === 'number' ? ep.sort : parseInt(ep.sort);
  let sort: number = Number.isNaN(rawSort) ? (index + 1) : rawSort;
  let rawId: string = ep.NCID !== undefined && ep.NCID !== null ? String(ep.NCID)
    : (ep.id !== undefined && ep.id !== null ? String(ep.id) : '');
  return {
    id: Number(rawId) || 0,
    ncid: rawId,
    title: ep.title || '',
    sort: sort,
    isNew: ep.new === true,
    needBuyNc: String(ep.is_need_buy_nc ?? '') === '1',
    isBuyOk: String(ep.is_buy_ok ?? '') === '1',
  } as NovelChapter;
}
