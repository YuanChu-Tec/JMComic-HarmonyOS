/**
 * 章节元数据的取值策略（不是 DataProvider）。
 *
 * 章节元数据不进数据库：它只落在 ComicLibrary 的 meta.json 里，由整章下载完成后的
 * commit 写入。所以这里不用 DataPolicy 那一套，而是按"本地图片齐不齐"决定要不要请求。
 *
 * 规则：
 * - 本地 PNG 齐全 → 不请求，返回 null（调用方沿用本地上下文）
 * - 本地不齐全 → 请求服务器元数据
 * - 请求失败但本地可用 → 返回 null，不打断阅读
 * - 请求失败且本地也没内容 → 抛错，由页面显示失败态
 */

import { ComicLibrary, LibraryContext } from '../services/ComicLibrary';
import { ApiService } from '../network/ApiService';
import { PictureData } from '../models/dto/ApiDto';

export class ChapterMetaService {
  private static instance: ChapterMetaService | null = null;

  private api: ApiService = ApiService.getInstance();

  static getInstance(): ChapterMetaService {
    if (ChapterMetaService.instance === null) {
      ChapterMetaService.instance = new ChapterMetaService();
    }
    return ChapterMetaService.instance;
  }

  /** 本地已缓存的图片是否覆盖了整章 */
  private isComplete(library: ComicLibrary, ctx: LibraryContext): boolean {
    return ctx.imgNames.length > 0 && library.cachedImageCount(ctx) >= ctx.imgNames.length;
  }

  /**
   * 取章节元数据。
   * @returns 服务器元数据；本地已齐全或失败但本地可用时为 null
   */
  async ensure(
    library: ComicLibrary,
    photoId: string,
    scrambleId: number,
    localCtx: LibraryContext | null
  ): Promise<PictureData | null> {
    let localLoaded = localCtx !== null && localCtx.imgNames.length > 0;
    if (localCtx !== null && this.isComplete(library, localCtx)) {
      console.info(`[ChapterMeta] local complete, skip server meta: ${photoId}`);
      return null;
    }
    try {
      return await this.api.getChapterPictures(photoId, scrambleId);
    } catch (err) {
      if (!localLoaded) {
        // ArkTS 限制：不能把任意类型抛出去，统一包成 Error
        throw err instanceof Error ? err : new Error(String(err));
      }
      console.warn(`[ChapterMeta] server meta fetch failed, continue with local: ${JSON.stringify(err)}`);
      return null;
    }
  }
}
