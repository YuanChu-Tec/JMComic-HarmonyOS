/**
 * API 传输 DTO（最底层，零依赖）
 *
 * 服务器响应的原样快照：字段命名/类型/嵌套结构与服务器逐字一致，
 * 供 ApiService.decryptResponse<T>() 直接 JSON.parse as T 使用。
 * 不做规范化、不含逻辑；DTO → 本地模型的转换在 Album.ets（应用层转换函数）。
 */

// ─── 专辑 / 列表 ───

export interface JmPromoteSection {
  id?: string | number;
  type?: string;

  /** category_id 类型分区对应的分类 slug（官方 /categories?slug=） */
  slug?: string;
  title: string;
  content: RespJmAlbumInfo[];
}

/** 官方 /setting 返回的图源项 */
export interface JmImageSource {
  title: string;
  key: string | number;
}

/** 官方 /setting 中与图源有关的字段 */
export interface AppSettingData {
  img_host?: string;
  app_shunts?: JmImageSource[];
  ipcountry?: string;

  /** 官方 /setting.main_web_host：作品分享链接主站域名 */
  main_web_host?: string;
}

/** 官方 promote_list 返回：{ list, total } */
export interface PromoteListData {
  list: RespJmAlbumInfo[];
  total: string | number;
}

export interface RespJmAlbumInfo {
  id: number | string;
  name: string;
  author: string | string[];
  image: string;
  description: string;
  category: CategoryBean | string;
  total_views?: string;
  total_picture?: string;
  likes?: string;
  addtime?: string;

  /** 连载更新页等接口返回的最近更新秒级时间戳（官方“更新”角标用它判断 3 天内） */
  update_at?: string;
  series?: JmAlbumSeries[];
}

export interface CategoryBean {
  id: number;
  title: string;
}

export interface JmAlbumSeries {
  id: number | string;
  name: string;
  sort: number | string;
}

/** Album 完整详情（API 返回结构） */
export interface JmAlbumDetail {
  id: number;
  name: string;
  author: string | string[];
  description: string | null;
  /** 收录时间（Unix 时间戳字符串） */
  addtime?: string;
  category?: CategoryBean;
  category_sub?: CategoryBean;
  total_views: string;
  total_photos?: string;
  likes: string;
  series: JmAlbumSeries[];
  series_id: string;
  /** 评论总数（服务器返回数值） */
  comment_total: number;
  tags: string[];
  works: string[];
  actors?: string[];
  related_list?: JmRelatedWork[];
  liked?: boolean;
  is_favorite?: boolean;
  /** 成人内容标识 */
  is_aids?: boolean;
  /** 价格（通常为空字符串） */
  price?: string;
  /** 是否已购买（通常为空字符串） */
  purchased?: string;
  /** 封面文件名（单张；图片数组只出现在 comic_read 响应） */
  image?: string;
}

export interface JmPhotoInfo {
  id: number;
  photo_id: string;
  name: string;
  index: number;
  scramble_id: number;
  addtime: string;
  publish_time: string;
  sort: number;
}

export interface JmTagInfo {
  id: number;
  name: string;
}

export interface JmRelatedWork {
  id: number;
  name: string;
  image: string;
  author: string;
  description?: string;
  category?: CategoryBean;
  category_sub?: CategoryBean;
}

export interface JmActorInfo {
  id: number;
  name: string;
  image: string | null;
}

// ─── 章节 / 图片 ───

export interface JmImageInfo {
  img_name: string;
  img_url: string;
  download_url: string;
}

export interface JmPictureResp {
  id: number;
  photo_id: string;
  name: string;
  images: JmImageInfo[];
  scramble_id: number;
}

export interface PictureData {
  pictures: JmPictureResp;
}

// ─── 通用响应封装 ───

export interface JmApiResponse<T> {
  code: number;
  message: string;
  data: T;
}

export interface SearchResultData {
  content: RespJmAlbumInfo[];
  total: string;
}

export interface AlbumDetailData {
  album: JmAlbumDetail;
}

// ─── 收藏 ───

export interface FavoriteFolderItem {
  FID: string;
  name: string;
}

export interface FavoriteAlbumItem {
  id: string;
  name: string;
  author: string | string[];
  description: string;
  image: string;
  category: CategoryBean;
  category_sub: CategoryBean;
}

export interface FavoritePageData {
  list: FavoriteAlbumItem[];
  folder_list: FavoriteFolderItem[];
  total: number;
  count?: number;
}

export interface FavoriteActionResult {
  status: string;
  msg: string;
}

export interface WatchListData {
  list: RespJmAlbumInfo[];
}

// ─── 登录 / 用户 ───

export interface JmUserData {
  uid: string;
  username: string;
  email: string;
  emailverified: string;
  photo: string;
  fname: string;
  gender: string;
  message: string;
  coin: number;
  album_favorites: number;
  s: string;
  level_name: string;
  level: number;
  nextLevelExp: number;
  exp: string;
  expPercent: number;
  badges: string[];
  album_favorites_max: number;
  /** 官方 App 登录返回的 JWT：写操作（评论/收藏）需随请求发送 Authorization: Bearer */
  jwttoken?: string;
}

// ─── 评论 ───

export interface CommentInfoRaw {
  CID: string;
  UID: string;
  username?: string;

  /** 小说评论用昵称字段 */
  nickname?: string;
  content: string;
  likes: number;
  addtime: string;
  photo: string;
  name: string;
  AID: string;

  /** 小说 id（小说评论返回 NID） */
  NID?: string | number;
  expinfo: CommentExpInfo;
  replys: CommentInfoRaw[];
}

export interface CommentBadge {
  content: string;
  name: string;
}

export interface CommentExpInfo {
  level: string;
  level_name: string;
  badges?: CommentBadge[];
}

export interface CommentPageData {
  list: CommentInfoRaw[];
  total: number;
}

export interface SendCommentData {
  msg: string;
  /** 业务状态：ok / fail；外层 code=200 不代表评论成功 */
  status?: string;
  aid?: number;
  cid?: number;
  spoiler?: string;
}

// ─── 小说 /novels ───

export interface NovelItemRaw {
  id: string | number;
  name: string;
  image: string;
  last_chapter_title: string;
  author: string;
}

export interface NovelListData {
  list: NovelItemRaw[];
  total: number;
}

export interface NovelActionData {
  status?: string;
  msg?: string;
  type?: string;
  code?: number;
}

export interface NovelFavoritesData {
  folder_list?: FavoriteFolderItem[];
  total?: number;
  count?: number;
}

/** 官方 /novels/detail（nid）：章节目录项 */
export interface NovelSeriesRaw {
  id?: string | number;
  NCID: string;
  title: string;
  sort: number | string;

  /** 是否最新章节（列表展示「最新」角标） */
  new?: boolean;

  /** 是否需要购买（"1" 表示需要） */
  is_need_buy_nc?: string | number;

  /** 是否已购买解锁（"1" 表示已解锁） */
  is_buy_ok?: string | number;
}

/** 官方 related_list 项（小说详情/阅读页） */
export interface NovelRelatedRaw {
  id: string | number;
  name: string;
  image: string;
  author: string;
}

/** 官方 /novelchapters?ncid=&lang= 单章正文响应 */
export interface NovelChapterTextRaw {
  name: string;

  /** 章节正文 HTML（按 </p> 分段渲染） */
  content: string;
  related_list?: NovelRelatedRaw[];
}

/** 官方 /novels/detail（nid）详情响应 */
export interface NovelDetailRaw {
  id: string | number;
  name: string;
  author: string;

  /** 详情封面（列表接口同字段为 image） */
  images?: string;
  tags?: string[];

  /** 连载状态："Ongoing" 表示连载中，其余为完结 */
  serial_status?: string;
  addtime?: string;
  update_time?: string;
  total_views?: string | number;
  likes?: string | number;
  description?: string;
  series?: NovelSeriesRaw[];
  related_list?: NovelRelatedRaw[];
}

/** 官方 /week 返回的分类项（type） */
export interface WeekTypeRaw {
  id: string;
  title: string;
}

/** 官方 /week 返回的期数项（categories） */
export interface WeekCategoryRaw {
  id: string;
  time: string;
}

/** 官方 /week 响应：每周必看分类与期数 */
export interface WeekMetaRaw {
  type?: WeekTypeRaw[];
  categories?: WeekCategoryRaw[];
}

/** 官方 /week/filter 响应：每周必看列表与总数 */
export interface WeekFilterData {
  list?: RespJmAlbumInfo[];
  total?: string | number;
}
