import { display, uiMaterial, curves } from '@kit.ArkUI';
import { motion } from '@kit.MultimodalAwarenessKit';
import { HoldingHandleUtil } from '../utils/HoldingHandleUtil';
import { getLightMaterial, HAIRLINE_BORDER } from '../utils/UiEffects';
import { ErrorCenter } from '../common/ErrorCenter';
import {
  FavoriteFolderDialog,
  FavoriteFolderManageDialog,
  loadLatestFavoriteFolders,
  normalizeFavoriteFolders
} from '../components/FavoriteFolderDialog';
import { HttpClient } from '../network/HttpClient';
import { ApiService } from '../network/ApiService';
import {
  AlbumViewModel, JmAlbumInfo, albumToJmAlbumInfo, respToJmAlbumInfo
} from '../models/Album';
import { parseCommentRaw } from '../models/ComicAlbum';
import {
  CommentPageData, CommentInfoRaw, FavoriteFolderItem
} from '../models/dto/ApiDto';
import { CacheManager } from '../services/CacheManager';
import { DataRepository, DataPolicy } from '../repository/DataRepository';
import { HomeFeedSnapshot } from '../repository/HomeFeedProvider';
import { MoreFeedSnapshot } from '../repository/FeedUtil';
import {
  CommentPageProvider, CommentPageSnapshot, FORUM_OWNER_ID
} from '../repository/CommentPageProvider';
import {
  CATEGORY_ALL, CATEGORY_DOUJIN, CATEGORY_SINGLE, CATEGORY_SHORT,
  CATEGORY_ANOTHER, CATEGORY_HANMAN, CATEGORY_MEIMAN,
  CATEGORY_DOUJIN_COSPLAY, CATEGORY_3D, CATEGORY_ENGLISH_SITE,
  CATEGORY_NAME_MAP, ORDER_BY_LATEST, ORDER_MONTH_RANKING,
  ORDER_WEEK_RANKING, ORDER_DAY_RANKING, ORDER_BY_LIKE,
  ORDER_NAME_MAP, PAGE_SIZE_FAVORITE,
  MORE_FEED_PREFIX, SECTION_SOURCE_LATEST, SECTION_SOURCE_PROMOTE,
} from '../common/Constants';
import { HdsTabs, HdsTabsController, hdsMaterial } from '@kit.UIDesignKit';
import { CommentItemComponent } from '../components/CommentItem';
import { DeviceUtils } from 'common';
import { AccountManager, ActiveCredentials } from '../services/AccountManager';
import { ComicLibrary, CleanupRule } from '../services/ComicLibrary';
import { ComicAlbum, CommentInfo, COMMENT_MODE_ALL, COMMENT_MODE_MANHUA, COMMENT_MODE_CHAT,
  COMMENT_MODE_NAME_MAP } from '../models/ComicAlbum';
import { FEED_HOME_LATEST, FEED_HOME_PROMOTE } from '../models/AlbumFeed';
import { AlbumDao } from '../storage/AlbumDao';
import { JmAlbumCard } from '../components/JmAlbumCard';
import { navPush } from '../common/NavHelper';
import { AlbumDetailParams, SectionMoreParams } from '../common/RouteParams';
import { ProfilePage } from './ProfilePage';


// ═══════════════════════════════════════════
// 首页 — 推荐分区横向滑动
// ═══════════════════════════════════════════
/** 首页一个推广分区：标题 + 卡片的显示数据（全部来自库） */
interface PromoteSectionVM {
  key: string;
  title: string;
  albums: JmAlbumInfo[];
}

@Component
export struct HomePage {
  @State sections: PromoteSectionVM[] = [];
  @State latestAlbums: JmAlbumInfo[] = [];
  @State isLoading: boolean = true;
  @State loadFailed: boolean = false;
  /** 下拉刷新指示器：只表示用户手动拉取中，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 切回首页时递增：先渲染本地，再联网拉最新 */
  @StorageProp('feedRefreshTick') @Watch('onFeedRefreshTick') feedRefreshTick: number = 0;
  private repo: DataRepository = DataRepository.getInstance();
  private isTablet: boolean = (display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels) >= 600;
  /** 本地数据的落库时间，用来判断要不要刷新 */
  private localUpdatedAt: number = 0;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 首页 Tab 自己的导航栈 */
  pathStack: NavPathStack = new NavPathStack();

  async aboutToAppear(): Promise<void> {
    console.info('[HomePage] aboutToAppear');
    await this.loadData();
  }

  /** 本地优先：有本地数据先渲染，缺失或过期才联网 */
  async loadData(): Promise<void> {
    this.loadFailed = false;
    try {
      let hasLocal = await this.renderFromStore();
      console.info(`[HomePage] hasLocal=${hasLocal}, updatedAt=${this.localUpdatedAt}, stale=${this.isStale()}`);
      this.isLoading = !hasLocal;
      if (hasLocal && !this.isStale()) {
        return;
      }
      await this.refresh();
    } catch (err) {
      // 读库本身出错时不会进 refresh，这里兜底，避免界面永远停在加载中
      console.error('[HomePage] loadData error:', JSON.stringify(err));
      this.isLoading = false;
      this.loadFailed = true;
    }
  }

  /** 本地是否过期：落库时间早于 TTL（间隔与开关都由设置页控制） */
  private isStale(): boolean {
    return Date.now() - this.localUpdatedAt > CacheManager.feedTtlMs();
  }

  onFeedRefreshTick(): void {
    if (this.isLoading) return;
    this.loadData();
  }

  /** 从 repository 读并渲染，返回本地是否有可显示内容 */
  private async renderFromStore(): Promise<boolean> {
    let latest = await this.repo.get<HomeFeedSnapshot>('homeFeed',
      FEED_HOME_LATEST, DataPolicy.LocalOnly);
    let promote = await this.repo.get<HomeFeedSnapshot>('homeFeed',
      FEED_HOME_PROMOTE, DataPolicy.LocalOnly);
    return this.applySnapshots(latest, promote);
  }

  /** 快照 → 页面状态；latest 单分区，promote 多分区 */
  private applySnapshots(
    latest: HomeFeedSnapshot | null,
    promote: HomeFeedSnapshot | null
  ): boolean {
    let latestAlbums: JmAlbumInfo[] = [];
    if (latest !== null && latest.sections.length > 0) {
      latestAlbums = latest.sections[0].albums;
    }
    let sections: PromoteSectionVM[] = [];
    if (promote !== null) {
      for (let section of promote.sections) {
        if (section.albums.length === 0) continue;
        // /promote 的首段常常也叫「最新上传」，而首页顶部已经用 /latest 单独渲染了它。
        // 两块同名列表来自两个接口、内容并不一致，会让人以为「最新上传」在不停切换。
        if (section.title === '最新上传') continue;
        sections.push({
          key: section.key,
          title: section.title,
          albums: section.albums,
        } as PromoteSectionVM);
      }
    }
    this.latestAlbums = latestAlbums;
    this.sections = sections;
    let latestAt = latest !== null ? latest.updatedAt : 0;
    let promoteAt = promote !== null ? promote.updatedAt : 0;
    this.localUpdatedAt = Math.max(latestAt, promoteAt);
    return latestAlbums.length > 0 || sections.length > 0;
  }

  /** 联网刷新：repository 负责下载并落库，这里只读回渲染 */
  private async refresh(): Promise<void> {
    try {
      let results = await Promise.all([
        this.repo.get<HomeFeedSnapshot>('homeFeed', FEED_HOME_LATEST, DataPolicy.RefreshBlocking),
        this.repo.get<HomeFeedSnapshot>('homeFeed', FEED_HOME_PROMOTE, DataPolicy.RefreshBlocking)
      ]);
      if (!this.applySnapshots(results[0], results[1])) {
        this.loadFailed = true;
      }
    } catch (err) {
      console.error('[HomePage] load error:', JSON.stringify(err));
      // 本地已有内容时不打扰用户，只有全空才提示加载失败
      this.loadFailed = this.latestAlbums.length === 0 && this.sections.length === 0;
    } finally {
      this.isLoading = false;
    }
  }

  /**
   * 下拉刷新：只重建列表成员与顺序，用来拉新漫画。
   * - 不走 TTL、不看「首页」范围开关：这是用户的显式动作
   * - 不覆盖已有作品的字段与封面：那是「刷新内容」与自动刷新的职责
   */
  private async pullRefresh(): Promise<void> {
    if (this.isLoading) {
      // 首屏还在加载，这次下拉不并发写库
      this.isRefreshing = false;
      return;
    }
    if (this.isPulling) {
      // 上一轮还没落库完：忽略这次触发，指示器跟着已在跑的那轮走
      return;
    }
    this.isPulling = true;
    try {
      let results = await Promise.all([
        this.repo.get<HomeFeedSnapshot>('homeFeed', FEED_HOME_LATEST, DataPolicy.RefreshBlocking),
        this.repo.get<HomeFeedSnapshot>('homeFeed', FEED_HOME_PROMOTE, DataPolicy.RefreshBlocking)
      ]);
      let latest = results[0];
      let promote = results[1];
      if (latest === null && promote === null) {
        this.showToast('刷新失败，已保留本地内容');
        return;
      }
      // 源列表成员变了，分区「更多」的旧分页不再对应同一份列表
      await AlbumDao.clearFeedPrefix(MORE_FEED_PREFIX);
      this.repo.clearType('moreFeed');
      this.applySnapshots(latest, promote);
    } catch (err) {
      console.error('[HomePage] pull refresh error:', JSON.stringify(err));
      this.showToast('刷新失败，已保留本地内容');
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  private showToast(message: string): void {
    ErrorCenter.toast(message);
  }

  onSectionMore(title: string, feedKey: string, sectionKey: string, source: string): void {
    navPush('SectionMorePage', {
      sectionTitle: title, feedKey: feedKey, sectionKey: sectionKey, source: source
    } as SectionMoreParams);
  }

  @Builder
  SectionMoreEntry(title: string, feedKey: string, sectionKey: string, source: string) {
    Row({ space: 2 }) {
      Text('更多')
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.text_tertiary')])
    }
    .alignItems(VerticalAlign.Center)
    .padding({ left: 8, right: 8, top: 8, bottom: 8 })
    .onClick(() => this.onSectionMore(title, feedKey, sectionKey, source))
  }

  build() {
    Navigation(this.pathStack) {
      NavDestination() {
        Refresh({ refreshing: $$this.isRefreshing }) {
      Scroll() {
        Column() {
          if (this.isLoading) {
            Column() {
              LoadingProgress()
                .width(40)
                .height(40)
                .color($r('app.color.brand'))
              Text('加载中...')
                .fontSize(14)
                .fontColor($r('app.color.text_tertiary'))
                .margin({ top: 12 })
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else if (this.loadFailed && this.sections.length === 0 && this.latestAlbums.length === 0) {
            Column() {
              Text('加载失败')
                .fontSize(16)
                .fontColor($r('app.color.text_tertiary'))
              Button('重新加载')
                .fontSize(14)
                .fontColor($r('app.color.text_on_accent'))
                .backgroundColor($r('app.color.brand'))
                .borderRadius(18)
                .padding({ left: 24, right: 24 })
                .height(36)
                .margin({ top: 16 })
                .onClick(() => this.loadData())
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else if (this.sections.length === 0 && this.latestAlbums.length === 0) {
            Column() {
              Text('暂无数据')
                .fontSize(16)
                .fontColor($r('app.color.text_tertiary'))
            }
            .width('100%')
            .height(300)
            .justifyContent(FlexAlign.Center)
          } else {
            // ── 最新上传分区（始终最前） ──
            if (this.latestAlbums.length > 0) {
              Column() {
                Row() {
                  Text('最新上传')
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)

                  this.SectionMoreEntry('最新上传', FEED_HOME_LATEST, FEED_HOME_LATEST, SECTION_SOURCE_LATEST)
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 16, bottom: 10 })

                Scroll() {
                  Row({ space: 10 }) {
                    ForEach(this.latestAlbums, (album: JmAlbumInfo) => {
                      JmAlbumCard({ isTablet: this.isTablet, cardInfo: album })
                    }, (album: JmAlbumInfo) => {
                      return `${album.id}`
                    })
                  }
                  .padding({ left: 16, right: 16 })
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')
              }
            }

            // ── 推广分区 ──
            ForEach(this.sections, (section: PromoteSectionVM) => {
              Column() {
                // 分区标题
                Row() {
                  Text(section.title)
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)

                  // 传入当前推广分区自身的标识，不能用「最新上传」，
                  // 否则所有分区的更多页都会展示最新上传数据并走错分页接口
                  this.SectionMoreEntry(section.title, FEED_HOME_PROMOTE, section.key, SECTION_SOURCE_PROMOTE)
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 16, bottom: 10 })

                // 横向滑动列表
                Scroll() {
                  Row({ space: 10 }) {
                    ForEach(section.albums, (album: JmAlbumInfo) => {
                      JmAlbumCard({isTablet: this.isTablet, cardInfo: album})
                    }, (album: JmAlbumInfo) => {
                      return `${album.id}`
                    })
                  }
                  .padding({ left: 16, right: 16 })
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')
              }
            }, (section: PromoteSectionVM) => section.key)
          }
        }
        .width('100%')
        .padding({ top: this.topSafeHeight + 64, bottom: this.bottomSafeHeight + 100 })
      }
      .width('100%')
      .height('100%')
      // 内容不足一屏（空数据/加载失败）时顶部对齐，避免 Scroll 垂直居中
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .backgroundColor($r('app.color.bg_page'))
    }
    .onRefreshing(() => {
      this.pullRefresh();
    })
    .width('100%')
    .height('100%')
      }
      .hideTitleBar(true)
    }
    .hideTitleBar(true)
    .mode(NavigationMode.Stack)
    .width('100%')
    .height('100%')
  }

}


/** NavDestination 路由入口：与 TabContent 共用同一 HomePage 组件 */
@Builder
export function HomePageBuilder() {
  NavDestination() {
    HomePage()
  }
  .hideTitleBar(true)
}
