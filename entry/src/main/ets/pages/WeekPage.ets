import { ApiService } from '../network/ApiService';
import { ErrorCenter } from '../common/ErrorCenter';
import { navPop, navPush } from '../common/NavHelper';
import { AlbumDetailParams } from '../common/RouteParams';
import { AlbumViewModel } from '../models/Album';
import { WeekCategoryRaw, WeekTypeRaw } from '../models/dto/ApiDto';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { DataResource } from '../repository/Resource';
import { AlbumPage, WeekMetaSnapshot } from '../repository/ResourceProvider';
import { MemoryCache } from '../services/MemoryCache';
import { AlbumList } from '../components/AlbumList';
import { LoadingDialog } from '../components/LoadingDialog';
import { BackTopButton } from '../components/BackTopButton';

/** 官方每页 20 条 */
const WEEK_PAGE_SIZE: number = 20;
/** 官方类型顺序：manga / another；其余排末尾 */
const WEEK_TYPE_ORDER: string[] = ['manga', 'another'];
/** 官方过滤掉 hanman 类型 */
const WEEK_HIDDEN_TYPES: string[] = ['hanman'];

/** 官方 /week（模块 23726）：每周必看 */
@Component
struct WeekPage {
  @State types: WeekTypeRaw[] = [];
  @State categories: WeekCategoryRaw[] = [];
  @State selectedType: string = '';
  @State selectedCategoryId: string = '';
  @State selectedEpisode: string = '';
  @State albums: AlbumViewModel[] = [];
  @State page: number = 1;
  @State totalPages: number = 1;
  @State isLoading: boolean = true;
  @State loadFailed: boolean = false;
  @State dataVersion: number = 0;
  @State favoritedIds: Set<number> = new Set<number>();
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 官方 77397：滚动超过 500 显示回顶浮层按钮 */
  @State showBackTop: boolean = false;

  private api: ApiService = ApiService.getInstance();
  private repo: DataRepository = DataRepository.getInstance();
  private scroller: Scroller = new Scroller();

  // ─── 取数 ───

  build() {
    NavDestination() {
      Stack() {
        Column() {
          // 顶栏：官方 h-14 bg-bbk text-white flex items-end p-2 py-3
          Row() {
            Stack() {
              SymbolGlyph($r('sys.symbol.chevron_left'))
                .fontSize(24)
                .fontColor([$r('app.color.on_og')])
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor($r('app.color.nbk'))
            .onClick(() => navPop())

            Text($r('app.string.comic_must_watch'))
              .fontSize(24)
              .fontColor($r('app.color.og'))
              .margin({ left: 16 })

            Text($r('app.string.comic_update_time'))
              .fontSize(14)
              .fontColor($r('app.color.white'))
              .margin({ left: 20 })
          }
          .width('100%')
          .padding({
            left: 8,
            right: 8,
            top: this.topSafeHeight + 4,
            bottom: 12
          })
          .backgroundColor($r('app.color.bbk'))
          .alignItems(VerticalAlign.Bottom)

          // 筛选区：官方 bg-defaultBg py-1
          Column() {
            Row() {
              Text(this.selectedEpisode)
                .fontSize(18)
                .fontColor($r('app.color.gy'))
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(24)
                .fontColor([$r('app.color.og')])
            }
            .width('100%')
            .padding({ top: 16, bottom: 16 })
            .bindMenu(this.categoryMenuItems(), {
              placement: Placement.BottomLeft
            })

            Row() {
              ForEach(this.types, (item: WeekTypeRaw) => {
                Column() {
                  Text(item.title)
                    .fontSize(18)
                    .fontColor(this.selectedType === item.id
                      ? $r('app.color.og') : $r('app.color.gy'))
                    .padding({ bottom: this.selectedType === item.id ? 8 : 12 })
                    .borderWidth({ bottom: this.selectedType === item.id ? 4 : 0 })
                    .borderColor($r('app.color.og'))
                    .borderRadius({ bottomLeft: 2, bottomRight: 2 })
                }
                .margin({ left: 24, right: 24 })
                .onClick(() => {
                  this.selectType(item.id);
                })
              }, (item: WeekTypeRaw) => item.id)
            }
            .width('100%')
            .padding({ left: 8, right: 8 })
          }
          .width('100%')
          .padding({ top: 4, bottom: 4 })
          .backgroundColor($r('app.color.default_bg'))

          // 列表与分页
          Scroll(this.scroller) {
            Column() {
              if (this.albums.length > 0) {
                AlbumList({
                  items: this.albums,
                  dataVersion: this.dataVersion,
                  useOwnScroll: false,
                  scrollMode: false,
                  loadMoreLocked: this.isLoading,
                  currentPage: this.page,
                  totalPages: this.totalPages,
                  showMark: true,
                  favoritedIds: Array.from(this.favoritedIds),
                  sectionBg: $r('app.color.white_bbk'),
                  onPageChange: (page: number): void => {
                    this.onPageChange(page);
                  },
                  onItemClick: (album: AlbumViewModel): void => {
                    this.onAlbumClick(album);
                  }
                })
              } else if (this.loadFailed) {
                Column() {
                  Text('加载失败')
                    .fontSize(16)
                    .fontColor($r('app.color.lgy'))
                  Button($r('app.string.crash_reload'))
                    .fontSize(14)
                    .fontColor($r('app.color.on_og'))
                    .backgroundColor($r('app.color.og'))
                    .borderRadius(18)
                    .padding({ left: 24, right: 24 })
                    .height(36)
                    .margin({ top: 16 })
                    .onClick(() => {
                      this.retry();
                    })
                }
                .width('100%')
                .padding({ top: 60 })
                .justifyContent(FlexAlign.Center)
              } else if (!this.isLoading) {
                Text($r('app.string.comic_no_more'))
                  .fontSize(14)
                  .fontColor($r('app.color.gy'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 60 })
              }
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .justifyContent(FlexAlign.Start)
            .padding({ bottom: this.bottomSafeHeight + 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .onDidScroll(() => {
            this.showBackTop = this.scroller.currentOffset().yOffset > 500;
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.default_bg'))

        // 官方 G && <Loading/>：首屏与切换/翻页请求期间都显示居中加载覆盖层，底层列表保留
        if (this.isLoading) {
          Column() {
            LoadingDialog()
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .zIndex(40)
          .hitTestBehavior(HitTestMode.None)
        }

        BackTopButton({
          visible: this.showBackTop,
          onTap: () => {
            this.scroller.scrollTo({
              xOffset: 0,
              yOffset: 0,
              animation: { duration: 300, curve: Curve.EaseInOut }
            });
          }
        })
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
  }

  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    await this.loadMeta();
    if (this.selectedType.length > 0 && this.selectedCategoryId.length > 0) {
      await this.loadPage(1, false);
    } else {
      this.isLoading = false;
    }
  }

  /** 官方 /week：分类与期数 */
  private async loadMeta(): Promise<void> {
    try {
      let snap = await this.repo.get<WeekMetaSnapshot>(DataResource.weekMeta(), DataPolicy.LoadIfMissing);
      if (snap !== null) {
        this.applyMeta(snap);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '每周必看分类加载失败');
    }
  }

  private applyMeta(snap: WeekMetaSnapshot): void {
    this.types = this.filterTypes(snap.types);
    this.categories = snap.categories;
    if (this.types.length > 0 && this.selectedType.length === 0) {
      this.selectedType = this.types[0].id;
    }
    if (this.categories.length > 0 && this.selectedCategoryId.length === 0) {
      this.selectedCategoryId = this.categories[0].id;
      this.selectedEpisode = this.categories[0].time;
    }
  }

  private filterTypes(list: WeekTypeRaw[]): WeekTypeRaw[] {
    let filtered: WeekTypeRaw[] = [];
    for (let item of list) {
      if (!WEEK_HIDDEN_TYPES.includes(item.id)) {
        filtered.push(item);
      }
    }
    filtered.sort((a: WeekTypeRaw, b: WeekTypeRaw): number =>
    this.typeOrder(a.id) - this.typeOrder(b.id));
    return filtered;
  }

  private typeOrder(id: string): number {
    let idx: number = WEEK_TYPE_ORDER.indexOf(id);
    return idx < 0 ? WEEK_TYPE_ORDER.length : idx;
  }

  /** 官方 /week/filter?id=&type=&page=；切换筛选/翻页每次重新请求，旧列表留在屏上直到新数据返回 */
  private async loadPage(page: number, force: boolean): Promise<void> {
    if (this.selectedType.length === 0 || this.selectedCategoryId.length === 0) {
      return;
    }
    this.loadFailed = false;
    // 官方 weekFilter/fetch pending 即置 isLoading：切换/翻页请求期间显示居中加载覆盖层
    this.isLoading = true;
    try {
      let result = await this.repo.get<AlbumPage>(
        DataResource.weekList(this.selectedCategoryId, this.selectedType, page),
        force ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
      if (result === null) {
        this.loadFailed = true;
        return;
      }
      let cards: AlbumViewModel[] = [];
      let ids: number[] = [];
      for (let raw of result.list) {
        let id: number = Number(raw.id) || 0;
        if (id <= 0) {
          continue;
        }
        cards.push(AlbumViewModel.fromApiInfo(raw, this.api.coverSource(id, '_3x4', raw.image)));
        ids.push(id);
      }
      this.albums = cards;
      this.page = page;
      this.totalPages = result.total > 0 ? Math.max(1, Math.ceil(result.total / WEEK_PAGE_SIZE)) : 1;
      this.dataVersion++;
      this.loadFavorited(ids);
    } catch (err) {
      ErrorCenter.reportSilent(err, '每周必看加载失败');
      this.loadFailed = true;
    } finally {
      this.isLoading = false;
    }
  }

  // ─── 交互 ───

  /** 收藏角标状态：与首页同口径读本地专辑库 */
  private async loadFavorited(ids: number[]): Promise<void> {
    if (ids.length === 0) {
      this.favoritedIds = new Set<number>();
      return;
    }
    try {
      let summaries = await MemoryCache.getInstance().summaries(ids);
      let favorited = new Set<number>();
      for (let album of summaries) {
        if (album.isFavorite) {
          favorited.add(album.id);
        }
      }
      this.favoritedIds = favorited;
    } catch (err) {
      // 角标读取失败不影响列表展示
    }
  }

  private selectType(type: string): void {
    if (type === this.selectedType) {
      return;
    }
    this.selectedType = type;
    this.resetAndLoad();
  }

  private selectCategory(cat: WeekCategoryRaw): void {
    if (cat.id === this.selectedCategoryId) {
      return;
    }
    this.selectedCategoryId = cat.id;
    this.selectedEpisode = cat.time;
    this.resetAndLoad();
  }

  private resetAndLoad(): void {
    this.page = 1;
    this.totalPages = 1;
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.loadPage(1, true);
  }

  private onPageChange(page: number): void {
    let target: number = Math.min(Math.max(page, 1), this.totalPages);
    if (target === this.page) {
      return;
    }
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.loadPage(target, true);
  }

  private retry(): void {
    this.loadPage(this.page, true);
  }

  private onAlbumClick(album: AlbumViewModel): void {
    navPush('AlbumDetailPage', { albumId: album.id, albumName: album.name } as AlbumDetailParams);
  }

  // ─── 构建 ───

  private categoryMenuItems(): MenuElement[] {
    let items: MenuElement[] = [];
    for (let cat of this.categories) {
      items.push({
        value: cat.time,
        action: () => {
          this.selectCategory(cat);
        }
      } as MenuElement);
    }
    return items;
  }
}

@Builder
export function WeekPageBuilder() {
  WeekPage();
}
