import { curves, display, LengthMetrics, uiMaterial } from '@kit.ArkUI';
import { motion } from '@kit.MultimodalAwarenessKit';
import { HoldingHandleUtil } from '../utils/HoldingHandleUtil';
import { getDialogMaterial, getLightMaterial, HAIRLINE_BORDER } from '../utils/UiEffects';
import { ErrorCenter } from '../common/ErrorCenter';
import {
  FavoriteFolderDialog,
  FavoriteFolderManageDialog,
  loadLatestFavoriteFolders,
  normalizeFavoriteFolders
} from '../components/FavoriteFolderDialog';
import { HttpClient } from '../network/HttpClient';
import { ApiService } from '../network/ApiService';
import { AlbumViewModel } from '../models/Album';
import {
  ComicAlbum,
  COMMENT_MODE_ALL,
  COMMENT_MODE_CHAT,
  COMMENT_MODE_MANHUA,
  COMMENT_MODE_NAME_MAP,
  CommentInfo,
  parseCommentRaw
} from '../models/ComicAlbum';
import { CommentInfoRaw, CommentPageData, FavoriteFolderItem } from '../models/dto/ApiDto';
import { CacheManager } from '../services/CacheManager';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { AlbumPage, CommentPageSnapshot, FORUM_OWNER_ID } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { CATEGORY_ALL, ORDER_BY_LATEST, PAGE_SIZE_FAVORITE, } from '../common/Constants';
import { hdsMaterial, HdsTabs, HdsTabsController } from '@kit.UIDesignKit';
import { CommentItemComponent } from '../components/CommentItem';
import { DeviceUtils } from 'common';
import { AccountManager, ActiveCredentials } from '../services/AccountManager';
import { CleanupRule, ComicLibrary } from '../services/ComicLibrary';
import { JmAlbumCard } from '../components/JmAlbumCard';
import { CoverInfoView } from '../components/CoverInfoView';
import { PagedGridList } from '../components/PagedGridList';
import { navPush } from '../common/NavHelper';
import { AlbumDetailParams } from '../common/RouteParams';

class FavoriteTagItem {
  tag: string = '';
  updatedAt: string = '';
}

class SearchKeywordParams {
  keyword: string = '';
}

class CategoryBlockItem {
  title: string = '';
  content: string[] = [];
}

class CategoryCatItem {
  slug: string = '';
  name: string = '';
}

class CategoryRankingItem {
  key: string = '';
  title: ResourceStr = '';
}



// ═══════════════════════════════════════════
// 分类页
// ═══════════════════════════════════════════
@Component
export struct CategoryView {
  @State albums: AlbumViewModel[] = [];
  // 初值 true：首次安装库为空时，读库这几毫秒也要有加载指示而不是空白
  @State isLoading: boolean = true;
  @State currentPage: number = 1;
  @State hasMore: boolean = true;
  @State currentCategory: string = CATEGORY_ALL;
  @State currentOrder: string = ORDER_BY_LATEST;
  @State searchKeyword: string = '';
  @State loadFailed: boolean = false;
  /** 下拉刷新指示器：用户显式拉取，与首屏 isLoading 分开 */
  @State isRefreshing: boolean = false;
  /** 官方分类页：热门标签 / 我的收藏标签 / catMore 弹窗动态块 */
  @State hotTagList: string[] = [];
  /** 官方 /categories 返回的 categories / blocks */
  @State catListCats: CategoryCatItem[] = [];
  @State moreBlocks: CategoryBlockItem[] = [];
  @State favoriteTags: FavoriteTagItem[] = [];
  @State favoriteExpanded: boolean = true;
  /** 展开收起动画目标：官方 animate opacity + height, duration 0.3s */
  @State favoriteHeight: number = 0;
  @State favoriteOpacity: number = 1;
  @State loggedIn: boolean = false;
  @StorageProp('isLoggedIn') @Watch('onLoggedInChanged') storageLoggedIn: boolean = false;
  /** 列表数据版本：通知 PagedGridList 刷新槽内内容 */
  @State dataVersion: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 首页查看更多请求切到某个分类（slug），消费后复位为空串 */
  @StorageProp('categoryJumpSlug') @Watch('onCategoryJumpRequest') categoryJumpSlug: string = '';
  private apiService: ApiService = ApiService.getInstance();
  private repo: DataRepository = DataRepository.getInstance();
  private cache: CacheManager | null = null;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 更多分类弹窗 id（openCustomDialog 返回） */
  private moreDialogId: number = -1;
  /** 弹窗沉浸光感材质（ULTRA_THICK，与图源弹窗一致） */
  private dialogMaterial: uiMaterial.ImmersiveMaterial | undefined = getDialogMaterial();
  /** 分类 Tab 自己的导航栈 */
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  private isTablet: boolean = this.screenWidth >= 600;

  async aboutToAppear(): Promise<void> {
    this.cache = await CacheManager.getInstance();
    // 首页查看更多跳分类：Tab 内容延迟挂载时也能消费到待处理的 slug
    let pendingSlug: string = AppStorage.get<string>('categoryJumpSlug') ?? '';
    if (pendingSlug.length > 0) {
      AppStorage.setOrCreate('categoryJumpSlug', '');
      this.currentCategory = pendingSlug;
    }
    this.loggedIn = this.apiService.isLoggedIn();
    this.loadPopularTags();
    this.loadCategoryList();
    this.loadFavoriteTags();
    await this.loadFirstPage();
  }

  async loadAlbums(force: boolean = false): Promise<void> {
    let page = this.currentPage;
    // 只有页面上还没有内容（首次启动）才进加载态；换分类 / 排序时已有内容静默替换，
    // 翻页（page > 1）仍显示底部加载条
    this.isLoading = page > 1 || this.albums.length === 0;
    this.loadFailed = false;
    try {
      let key = DataResource.feedCategory(this.currentCategory, this.currentOrder, page);
      let result = await this.repo.get<AlbumPage>(key,
        force ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
      if (result === null) {
        this.loadFailed = true;
        return;
      }
      if (this.cache) {
        this.cache.saveLastCategory(this.currentCategory);
        this.cache.saveLastOrder(this.currentOrder);
      }
      let albums: AlbumViewModel[] = [];
      for (let raw of result.list) {
        albums.push(AlbumViewModel.fromApiInfo(raw,
          this.apiService.coverSource(raw.id, '_3x4', raw.image ?? '')));
      }
      if (page === 1) {
        this.albums = albums;
      } else {
        this.albums = this.albums.concat(albums);
      }
      this.dataVersion++;
      this.hasMore = albums.length >= 20;
    } catch (err) {
      console.error('loadAlbums error:', JSON.stringify(err));
      this.loadFailed = true;
    } finally {
      this.isLoading = false;
    }
  }

  /** 首页查看更多：官方 /categories?slug= 等价行为，切到该分类 */
  onCategoryJumpRequest(): void {
    let slug: string = AppStorage.get<string>('categoryJumpSlug') ?? '';
    if (slug.length === 0) {
      return;
    }
    AppStorage.setOrCreate('categoryJumpSlug', '');
    this.onCategoryChange(slug);
  }

  async onCategoryChange(category: string): Promise<void> {
    if (this.currentCategory === category) return;
    this.currentCategory = category;
    this.hasMore = true;
    // 不清 albums、不置 isLoading：旧列表留在屏上，新分类数据回来后整体替换
    await this.loadFirstPage();
  }

  @Builder
  MoreCategoryCell(label: ResourceStr, onTap: () => void) {
    Text(label)
      .fontSize(14)
      .fontColor($r('app.color.fg'))
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .constraintSize({ minWidth: this.cellMinWidth(), maxWidth: this.cellMaxWidth() })
      .padding({
        left: 8,
        right: 8,
        top: 12,
        bottom: 12
      })
      .border({ width: 1, color: $r('app.color.tgy') })
      .borderRadius(4)
      .onClick(onTap)
  }

  @Builder
  MoreCategoriesDialogContent() {
    Column() {
      // 大标题：透明底，关闭 + 更多分类
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(24)
          .fontColor([$r('app.color.lgy')])
          .onClick(() => this.closeMoreDialog())

        Text($r('app.string.cat_sort_more_categories'))
          .fontSize(18)
          .fontColor($r('app.color.fg'))
          .layoutWeight(1)
      }
      .width('100%')
      .height(56)
      .padding({ left: 12, right: 12 })

      Scroll() {
        Column({ space: 12 }) {
          // 热门成人主题
          Column() {
            Text($r('app.string.search_popular_adult_topics'))
              .fontSize(18)
              .fontColor($r('app.color.fg'))
              .width('100%')
              .textAlign(TextAlign.Start)

            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
            }) {
              ForEach(this.hotTagList, (tag: string) => {
                this.MoreCategoryCell(tag, () => {
                  this.closeMoreDialog();
                  this.onTagClick(tag);
                })
              }, (tag: string) => `h_${tag}`)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({
            left: 16,
            right: 16,
            top: 12,
            bottom: 12
          })

          // 更多分类（cat_sort.more_cat[0]）
          Column() {
            Text($r('app.string.cat_sort_more_cat_0'))
              .fontSize(18)
              .fontColor($r('app.color.fg'))
              .width('100%')
              .textAlign(TextAlign.Start)

            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
            }) {
              ForEach(this.catListCats, (cat: CategoryCatItem) => {
                this.MoreCategoryCell(cat.name, () => {
                  this.closeMoreDialog();
                  this.onCategoryChange(cat.slug);
                })
              }, (cat: CategoryCatItem) => `c_${cat.slug}`)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({
            left: 16,
            right: 16,
            top: 12,
            bottom: 12
          })

          // 漫画排行榜（cat_sort.more_cat[1]）
          Column() {
            Text($r('app.string.cat_sort_more_cat_1'))
              .fontSize(18)
              .fontColor($r('app.color.fg'))
              .width('100%')
              .textAlign(TextAlign.Start)

            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
            }) {
              ForEach(this.officialRanking(), (item: CategoryRankingItem) => {
                this.MoreCategoryCell(item.title, () => {
                  this.closeMoreDialog();
                  this.onOrderChange(item.key.length === 0 ? ORDER_BY_LATEST : item.key);
                })
              }, (item: CategoryRankingItem) => `o_${item.key}`)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({
            left: 16,
            right: 16,
            top: 12,
            bottom: 12
          })

          // 官方 catList.blocks：额外标签分区（共 3 + blocks.length 块）
          ForEach(this.moreBlocks, (block: CategoryBlockItem) => {
            Column() {
              Text(block.title)
                .fontSize(18)
                .fontColor($r('app.color.fg'))
                .width('100%')
                .textAlign(TextAlign.Start)

              Flex({
                wrap: FlexWrap.Wrap,
                space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
              }) {
                ForEach(block.content, (tag: string) => {
                  this.MoreCategoryCell(tag, () => {
                    this.closeMoreDialog();
                    this.onTagClick(tag);
                  })
                }, (tag: string) => `b_${tag}`)
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({
              left: 16,
              right: 16,
              top: 12,
              bottom: 12
            })
          }, (block: CategoryBlockItem) => block.title)
        }
        .width('100%')
        .padding({ top: 12, bottom: 12 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }

  onMoreCategory(): void {
    this.getUIContext().getPromptAction().openCustomDialog({
      builder: () => {
        this.MoreCategoriesDialogContent();
      },
      autoCancel: true,
      alignment: DialogAlignment.Center,
      width: '90%',
      height: '70%',
      cornerRadius: 16,
      backgroundColor: Color.Transparent,
      backgroundBlurStyle: BlurStyle.NONE,
      systemMaterial: this.dialogMaterial
    }).then((id: number) => {
      this.moreDialogId = id;
    });
  }

  @Builder
  CategoryCoverItem(album: AlbumViewModel) {
    CoverInfoView({
      src: album.coverUrl,
      viewWidth: '100%',
      viewHeight: this.coverHeight(),
      title: album.name,
      author: album.author,
      onCoverClick: () => this.onAlbumClick(album),
      onTitleClick: () => this.onAlbumClick(album)
    })
  }

  /** 官方分类行：bg-nbk，分类横向滚动，更多按钮绝对定位固定右侧 */
  @Builder
  CategoryBar() {
    Stack({ alignContent: Alignment.TopStart }) {
      Scroll() {
        Row() {
          ForEach(this.catListCats, (cat: CategoryCatItem) => {
            Text(cat.name)
              .fontSize(16)
              .fontColor(this.currentCategory === cat.slug
                ? $r('app.color.og') : $r('app.color.tgy'))
              .padding({
                left: 14,
                right: 14,
                top: 10,
                bottom: 10
              })
              .onClick(() => this.onCategoryChange(cat.slug))
          }, (cat: CategoryCatItem) => cat.slug)
        }
      }
      .width('91.7%')
      .height(40)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .padding({ right: 32 })

      // 官方 absolute top-0 right-0，bg-bbk p-1，og 28
      Column() {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(28)
          .fontColor([$r('app.color.og')])
      }
      .width(40)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.bbk')) // 官方 bg-bbk
      .position({ right: 0, top: 0 })
      .onClick(() => this.onMoreCategory())
    }
    .width('100%')
    .height(40)
    .backgroundColor($r('app.color.nbk')) // 官方 bg-nbk
  }

  /** 官方排序行：在分类下方 */
  @Builder
  OrderBar() {
    Scroll() {
      Row() {
        ForEach(this.rankingBarItems(), (item: CategoryRankingItem) => {
          Text(item.title)
            .fontSize(16)
            .fontColor((item.key.length === 0
              ? this.currentOrder === ORDER_BY_LATEST
              : this.currentOrder === item.key)
              ? $r('app.color.og') : $r('app.color.tgy'))
            .padding({
              left: 14,
              right: 14,
              top: 10,
              bottom: 10
            })
            .onClick(() => this.onOrderChange(
              item.key.length === 0 ? ORDER_BY_LATEST : item.key))
        }, (item: CategoryRankingItem) => `o_${item.key}`)
      }
    }
    .width('100%')
    .height(40)
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .backgroundColor($r('app.color.nbk')) // 官方 bg-nbk
  }

  /** 官方 comic.popular_tags：独立分区，标题在左、标签横向滚动 */
  @Builder
  PopularTagsBlock() {
    Column() {
      Row({ space: 12 }) {
        Text($r('app.string.comic_popular_tags'))
          .fontSize(18)
          .fontColor($r('app.color.fg'))
          .width(80)

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.hotTagList, (tag: string) => {
              Text(tag)
                .fontSize(16)
                .fontColor($r('app.color.fg'))
                .padding({
                  left: 8,
                  right: 8,
                  top: 4,
                  bottom: 4
                })
                .borderRadius(6)
                .backgroundColor($r('app.color.white'))
                .border({ width: 1, color: $r('app.color.bk') })
                .onClick(() => this.onTagClick(tag))
            }, (tag: string) => tag)
          }
        }
        .layoutWeight(1)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(12)
    .margin({ top: 8, bottom: 8 }) // 官方 my-2，与顶栏和我的收藏分开
    .backgroundColor($r('app.color.default_bg'))
  }

  /** 官方 comic.my_favorites：独立分区，未登录显示登录注册按钮 */
  @Builder
  MyFavoritesBlock() {
    Column() {
      Row() {
        Text($r('app.string.comic_my_favorites'))
          .fontSize(18)
          .fontColor($r('app.color.fg'))
        Blank()
        SymbolGlyph(this.favoriteExpanded
          ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(24)
          .fontColor([$r('app.color.og')])
          .onClick(() => this.toggleFavorites())
      }
      .width('100%')

      // 官方 motion.div：animate opacity + height，duration .3
      Column() {
        if (this.loggedIn) {
          Grid() {
            ForEach(this.favoriteTags, (item: FavoriteTagItem) => {
              GridItem() {
                Column({ space: 4 }) {
                  Text(`#${item.tag}`)
                    .fontSize(16)
                    .fontColor($r('app.color.fg'))
                    .textAlign(TextAlign.Center)
                    .width('100%')
                    .padding(4)
                    .borderRadius(6)
                    .backgroundColor($r('app.color.white'))
                    .border({ width: 1, color: $r('app.color.bk') })
                    .onClick(() => this.onTagClick(item.tag))

                  Text(item.updatedAt)
                    .fontSize(14)
                    .fontColor($r('app.color.gy'))
                }
                .width('100%')
              }
            }, (item: FavoriteTagItem) => item.tag)
          }
          .columnsTemplate('1fr 1fr 1fr 1fr')
          .columnsGap(8)
          .rowsGap(8)
          .width('100%')
        } else {
          Row() {
            Button($r('app.string.login_login_register'), { type: ButtonType.Normal })
              .fontSize(16)
              .fontColor($r('app.color.on_og'))
              .backgroundColor($r('app.color.og'))
              .border({ width: 2, color: $r('app.color.stone_600') })
              .borderRadius(6)
              .padding({
                left: 16,
                right: 16,
                top: 8,
                bottom: 8
              })
              .onClick(() => navPush('LoginPage'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .height(this.favoriteHeight)
      .opacity(this.favoriteOpacity)
      .clip(true)
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.default_bg'))
  }

  build() {
    Column() {
      // 顶部固定区（对齐官方 sticky top-0）：分类行 / 排序行 / 热门标签 / 我的收藏
      Column() {
        this.CategoryBar()
        this.OrderBar()
        this.PopularTagsBlock()
        this.MyFavoritesBlock()
      }
      .width('100%')

      // 只有下面的列表滚动
      Refresh({ refreshing: $$this.isRefreshing }) {
        Scroll() {
          Column() {

            if (this.albums.length === 0 && this.isLoading) {
              Column() {
                LoadingProgress()
                  .width(40)
                  .height(40)
                  .color($r('app.color.og'))
                Text($r('app.string.comic_loading'))
                  .fontSize(14)
                  .fontColor($r('app.color.gy'))
                  .margin({ top: 12 })
              }
              .width('100%')
              .padding({ top: 60, bottom: 60 })
              .justifyContent(FlexAlign.Center)
            } else if (this.albums.length === 0 && this.loadFailed) {
              Column() {
                Text('加载失败')
                  .fontSize(16)
                  .fontColor($r('app.color.gy'))
                Button('重新加载')
                  .fontSize(14)
                  .fontColor($r('app.color.on_og'))
                  .backgroundColor($r('app.color.og'))
                  .borderRadius(18)
                  .padding({ left: 24, right: 24 })
                  .height(36)
                  .margin({ top: 16 })
                  .onClick(() => this.loadAlbums())
              }
              .width('100%')
              .padding({ top: 60, bottom: 60 })
              .justifyContent(FlexAlign.Center)
            } else if (this.albums.length === 0) {
              Column() {
                Text('暂无数据')
                  .fontSize(16)
                  .fontColor($r('app.color.gy'))
              }
              .width('100%')
              .padding({ top: 60, bottom: 60 })
              .justifyContent(FlexAlign.Center)
            } else {
              Column() {
                PagedGridList({
                  itemCount: this.albums.length,
                  dataVersion: this.dataVersion,
                  useOwnScroll: false,
                  scrollMode: true,
                  columnsTemplate: this.isTablet ? '1fr 1fr 1fr 1fr' : '1fr 1fr 1fr',
                  columnsGap: 8,
                  rowsGap: 8,
                  contentLeft: 8,
                  contentRight: 8,
                  contentTop: 8,
                  contentBottom: 8,
                  itemBuilder: (index: number) => {
                    this.CategoryCoverItem(this.albums[index])
                  },
                  keyBuilder: (index: number) => `${this.albums[index].id}`
                })

                // 加载更多失败时给出重试入口
                if (this.loadFailed) {
                  Row() {
                    Text('加载失败')
                      .fontSize(13)
                      .fontColor($r('app.color.gy'))
                    Text('重新加载')
                      .fontSize(13)
                      .fontColor($r('app.color.og'))
                      .margin({ left: 12 })
                  }
                  .width('100%')
                  .height(48)
                  .justifyContent(FlexAlign.Center)
                  .onClick(() => this.loadAlbums())
                } else if (this.isLoading) {
                  Row() {
                    LoadingProgress()
                      .width(20)
                      .height(20)
                      .color($r('app.color.og'))
                    Text($r('app.string.comic_loading'))
                      .fontSize(13)
                      .fontColor($r('app.color.gy'))
                      .margin({ left: 8 })
                  }
                  .width('100%')
                  .height(48)
                  .justifyContent(FlexAlign.Center)
                }
              }
              .width('100%')
              .margin({ top: 12, bottom: 12 }) // 官方 my-3
              .backgroundColor($r('app.color.white'))
            }
          }
          .width('100%')
          .padding({ bottom: this.bottomSafeHeight + 100 })
        }
        .width('100%')
        .height('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .onReachEnd(() => this.loadMore())
      }
      .onRefreshing(() => {
        this.pullRefresh();
      })
      .layoutWeight(1)
      .width('100%')
      .backgroundColor($r('app.color.white'))
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.default_bg'))
  }

  /** 3 列（平板 4 列）封面高度，与官方 p-2 / gap-2 及 0.72 封面比例一致 */
  private coverHeight(): number {
    let columns = this.isTablet ? 4 : 3;
    return (this.screenWidth - 16 - 8 * (columns - 1)) / columns / 0.72;
  }

  /** 官方 comic.popular_tags：与搜索页同源的 hot_tags */
  private async loadPopularTags(): Promise<void> {
    try {
      let resp = await this.apiService.hot_tags();
      if (resp.code === 200 && resp.data) {
        this.hotTagList = resp.data as Object as string[];
      }
    } catch (err) {
      console.error(`[CategoryView] hot_tags failed: ${JSON.stringify(err)}`);
    }
  }

  async onOrderChange(order: string): Promise<void> {
    if (this.currentOrder === order) return;
    this.currentOrder = order;
    this.hasMore = true;
    // 同上：排序切换也走替换式，避免整页闪成加载态
    await this.loadFirstPage();
  }

  loadMore(): void {
    if (!this.hasMore || this.isLoading) return;
    this.currentPage++;
    this.loadAlbums();
  }

  /** 官方 47271.nu() 的 5 项排行榜：最新 / 最多爱心 / 总排名 / 月排名 / 周排名 */
  private officialRanking(): CategoryRankingItem[] {
    let items: CategoryRankingItem[] = [];
    let keys: string[] = ['', 'tf', 'mv', 'mv_m', 'mp_w'];
    let labels: ResourceStr[] = [
      $r('app.string.cat_sort_latest'),
      $r('app.string.cat_sort_mostHearts'),
      $r('app.string.cat_sort_totalRanking'),
      $r('app.string.cat_sort_monthlyRanking'),
      $r('app.string.cat_sort_weeklyRanking')
    ];
    for (let i = 0; i < keys.length; i++) {
      let rank: CategoryRankingItem = new CategoryRankingItem();
      rank.key = keys[i];
      rank.title = labels[i];
      items.push(rank);
    }
    return items;
  }

  buildAvatarUrl(): string {
    let photo = this.apiService.getUserSession().photo;
    if (!photo) return '';
    let domain = this.apiService.getImageDomain();
    return `https://${domain}/media/users/${photo}`;
  }

  onAlbumClick(album: AlbumViewModel): void {
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  // 注：原 onSearch/onLogin/onFavorites 为无调用的死代码（onFavorites 指向不存在的
  // pages/FavoritePage），随 router 迁移一并删除。

  /** 官方 /categories 的 categories / blocks，供 catMore 弹窗使用 */
  private async loadCategoryList(): Promise<void> {
    try {
      let resp = await this.apiService.categoriesList({});
      if (resp.code !== 200 || !resp.data) {
        return;
      }
      let raw: Record<string, Object> = resp.data as Record<string, Object>;
      let cats: Object | undefined = raw['categories'];
      if (cats !== undefined && Array.isArray(cats)) {
        let items: CategoryCatItem[] = [];
        for (let item of cats as Record<string, Object>[]) {
          let cat: CategoryCatItem = new CategoryCatItem();
          cat.slug = typeof item['slug'] === 'string' ? item['slug'] : '';
          cat.name = typeof item['name'] === 'string' ? item['name'] : '';
          if (cat.slug.length > 0 && cat.name.length > 0) {
            items.push(cat);
          }
        }
        this.catListCats = items;
      }
      let list: Object | undefined = raw['blocks'];
      if (list === undefined || !Array.isArray(list)) {
        return;
      }
      let blocks: CategoryBlockItem[] = [];
      for (let item of list as Record<string, Object>[]) {
        let title: string = typeof item['title'] === 'string' ? item['title'] : '';
        let content: Object | undefined = item['content'];
        if (title.length === 0 || content === undefined || !Array.isArray(content)) {
          continue;
        }
        let block: CategoryBlockItem = new CategoryBlockItem();
        block.title = title;
        block.content = content as string[];
        blocks.push(block);
      }
      this.moreBlocks = blocks;
    } catch (err) {
      console.error(`[CategoryView] categories list failed: ${JSON.stringify(err)}`);
    }
  }

  /** 官方 comic.my_favorites：tags_favorite 返回收藏标签与更新时间 */
  private async loadFavoriteTags(): Promise<void> {
    if (!this.loggedIn) {
      this.favoriteTags = [];
      this.syncFavoriteHeight();
      return;
    }
    try {
      let resp = await this.apiService.tagsFavoriteList({});
      if (resp.code !== 200 || !resp.data) {
        return;
      }
      let raw: Object = resp.data as Object;
      let list: Record<string, string>[] = [];
      if (Array.isArray(raw)) {
        list = raw as Record<string, string>[];
      } else {
        let inner: Object | undefined = (raw as Record<string, Object>)['list'];
        if (inner !== undefined && Array.isArray(inner)) {
          list = inner as Record<string, string>[];
        }
      }
      let tags: FavoriteTagItem[] = [];
      for (let item of list) {
        let tag: string = item['tag'] ?? '';
        if (tag.length === 0) {
          continue;
        }
        let fav: FavoriteTagItem = new FavoriteTagItem();
        fav.tag = tag;
        fav.updatedAt = item['updated_at'] ?? '';
        tags.push(fav);
      }
      this.favoriteTags = tags;
    } catch (err) {
      console.error(`[CategoryView] tags_favorite failed: ${JSON.stringify(err)}`);
    } finally {
      this.syncFavoriteHeight();
    }
  }

  /** 官方 grid-cols-4 每行高度：#tag(约 36) + 4 + 日期(约 20)，行距 8，块上边距 8 */
  private favoriteContentHeight(): number {
    if (!this.loggedIn) {
      return 48; // 登录按钮 36 + 上边距 12
    }
    if (this.favoriteTags.length === 0) {
      return 0; // 官方无收藏标签时不占位
    }
    let rows: number = Math.ceil(this.favoriteTags.length / 4);
    return rows * 60 + (rows - 1) * 8 + 8;
  }

  private syncFavoriteHeight(): void {
    this.favoriteHeight = this.favoriteExpanded ? this.favoriteContentHeight() : 0;
    this.favoriteOpacity = this.favoriteExpanded ? 1 : 0;
  }

  private toggleFavorites(): void {
    this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
      this.favoriteExpanded = !this.favoriteExpanded;
      this.syncFavoriteHeight();
    });
  }

  private onLoggedInChanged(): void {
    this.loggedIn = this.storageLoggedIn;
    this.loadFavoriteTags();
  }

  private onTagClick(tag: string): void {
    let params: SearchKeywordParams = new SearchKeywordParams();
    params.keyword = tag;
    navPush('SearchPage', params);
  }

  /** 首屏 / 切分类 / 切排序：从第一页重新拉取（列表不再落库） */
  private async loadFirstPage(): Promise<void> {
    this.loadFailed = false;
    this.currentPage = 1;
    await this.loadAlbums();
  }

  /** 下拉刷新：当前分类 / 排序从第一页重拉（列表不落库） */
  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      this.isRefreshing = false;
      return;
    }
    this.isPulling = true;
    try {
      this.loadPopularTags();
      this.loadCategoryList();
      this.loadFavoriteTags();
      this.currentPage = 1;
      await this.loadAlbums(true);
    } catch (err) {
      console.error('[CategoryView] pull refresh error:', JSON.stringify(err));
      ErrorCenter.toast('刷新失败，已保留本地内容');
    } finally {
      this.isPulling = false;
      this.isRefreshing = false;
    }
  }

  /** 官方 catMore：全屏弹窗而非页面 */
  private closeMoreDialog(): void {
    if (this.moreDialogId >= 0) {
      this.getUIContext().getPromptAction().closeCustomDialog(this.moreDialogId);
      this.moreDialogId = -1;
    }
  }

  /** 选项框宽度上下限：最窄约原单格宽（留 4vp 余量保证 4 个可同行），最宽整行 */
  private cellMinWidth(): number {
    return (this.screenWidth * 0.9 - 32 - 24) / 4 - 4;
  }

  private cellMaxWidth(): number {
    return this.screenWidth * 0.9 - 32;
  }

  /** 官方："" === slug 时显示 N.ranking 全部，否则 slice(0,-1) */
  private rankingBarItems(): CategoryRankingItem[] {
    let items: CategoryRankingItem[] = this.officialRanking();
    return this.currentCategory === CATEGORY_ALL ? items : items.slice(0, -1);
  }

}

