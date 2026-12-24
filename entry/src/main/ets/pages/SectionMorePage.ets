import { display } from '@kit.ArkUI';
import { ApiService } from '../network/ApiService';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { AlbumPage } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { AlbumViewModel } from '../models/Album';
import { CoverInfoView } from '../components/CoverInfoView';
import { PagedGridList } from '../components/PagedGridList';
import { navPop, navPush } from '../common/NavHelper';
import { AlbumDetailParams, SectionMoreParams } from '../common/RouteParams';

/**
 * 官方 /comic?id={id}&title={title}：promote 类型分区的「查看更多」页。
 *
 * - id=26（连载更新）：走官方周历，标题 comic.weekly_update，
 *   一周 7 天 + 已完结(date=0) 共 8 个日期页签，类型页签 全部/日漫/韩漫，
 *   数据接口 /serialization（type+date+page）。
 * - 其他 id：走 /promote_list?id=&page=（page 从 0 开始）普通分页列表。
 *
 * 列表顺序不落库，只在页面内存里按页追加。
 */
@Component
struct SectionMorePage {
  @State albums: AlbumViewModel[] = [];
  @State sectionTitle: ResourceStr = '';
  @State isLoading: boolean = true;
  @State loadFailed: boolean = false;
  @State isRefreshing: boolean = false;
  @State dataVersion: number = 0;
  /** 连载更新（id=26）：当前日期页签（1..7 周一到周日，0 已完结） */
  @State weeklyDate: number = 1;
  /** 连载更新（id=26）：当前类型页签 all / manga / hanman */
  @State weeklyType: string = 'all';
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;

  private sectionId: string = '';
  private page: number = 0;
  private total: number = 0;
  private apiService: ApiService = ApiService.getInstance();
  private repo: DataRepository = DataRepository.getInstance();
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  private isTablet: boolean = this.screenWidth >= 600;

  @Builder
  CoverItem(album: AlbumViewModel) {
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

  /** 官方周历：8 个日期页签（周一到周日 + 已完结） */
  @Builder
  WeeklyDateTabs() {
    Row() {
      ForEach(this.weeklyDates(), (date: number) => {
        Text(this.weeklyDateLabel(date))
          .fontSize(14)
          .fontColor(this.weeklyDate === date
            ? $r('app.color.og') : $r('app.color.tgy'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ top: 10, bottom: 10 })
          .onClick(() => this.onWeeklyDateChange(date))
      }, (date: number) => `d_${date}`)
    }
    .width('100%')
    .backgroundColor($r('app.color.nbk'))
  }

  /** 官方类型页签：全部 / 日漫 / 韩漫 */
  @Builder
  WeeklyTypeTabs() {
    Row({ space: 24 }) {
      ForEach(this.weeklyTypes(), (type: string) => {
        Text(this.weeklyTypeLabel(type))
          .fontSize(14)
          .fontColor(this.weeklyType === type
            ? $r('app.color.og') : $r('app.color.tgy'))
          .padding({ top: 10, bottom: 10 })
          .onClick(() => this.onWeeklyTypeChange(type))
      }, (type: string) => `t_${type}`)
    }
    .width('100%')
    .padding({ left: 16 })
    .backgroundColor($r('app.color.nbk'))
  }

  build() {
    NavDestination() {
      Column() {
        Row() {
          Stack() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(24)
              .fontColor([$r('app.color.fg')])
          }
          .width(40)
          .height(40)
          .borderRadius(20)
          .backgroundColor($r('app.color.white_90'))
          .onClick(() => navPop())

          Text(this.sectionTitle)
            .fontSize(18)
            .fontColor($r('app.color.on_og'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .margin({ left: 8 })
        }
        .width('100%')
        .padding({
          left: 12,
          right: 16,
          top: this.topSafeHeight + 4,
          bottom: 4
        })
        .backgroundColor($r('app.color.bbk'))

        if (this.sectionId === '26') {
          Column() {
            this.WeeklyDateTabs()
            this.WeeklyTypeTabs()
          }
          .width('100%')
        }

        Refresh({ refreshing: $$this.isRefreshing }) {
          Scroll() {
            Column() {
              if (this.albums.length === 0 && this.isLoading) {
                Column() {
                  LoadingProgress()
                    .width(40)
                    .height(40)
                    .color($r('app.color.og'))
                }
                .width('100%')
                .padding({ top: 80, bottom: 80 })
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
                    .onClick(() => this.loadPage())
                }
                .width('100%')
                .padding({ top: 80, bottom: 80 })
                .justifyContent(FlexAlign.Center)
              } else if (this.albums.length === 0) {
                Text('暂无数据')
                  .fontSize(14)
                  .fontColor($r('app.color.gy'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 60, bottom: 60 })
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
                      this.CoverItem(this.albums[index])
                    },
                    keyBuilder: (index: number) => `${this.albums[index].id}`
                  })
                    .margin({ top: 12, bottom: 12 })
                    .backgroundColor($r('app.color.white'))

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
                    .onClick(() => this.loadPage())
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
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.default_bg'))
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.onPageReady(ctx);
    })
  }

  /** 今天是周几：周一=1 … 周日=7（Date.getDay 里周日是 0） */
  private todayDate(): number {
    let day = new Date().getDay();
    return day === 0 ? 7 : day;
  }

  private weeklyDates(): number[] {
    return [1, 2, 3, 4, 5, 6, 7, 0];
  }

  private weeklyDateLabel(date: number): ResourceStr {
    if (date === 0) {
      return $r('app.string.comic_completed');
    }
    switch (date) {
      case 1:
        return $r('app.string.comic_weekDays_0');
      case 2:
        return $r('app.string.comic_weekDays_1');
      case 3:
        return $r('app.string.comic_weekDays_2');
      case 4:
        return $r('app.string.comic_weekDays_3');
      case 5:
        return $r('app.string.comic_weekDays_4');
      case 6:
        return $r('app.string.comic_weekDays_5');
      default:
        return $r('app.string.comic_weekDays_6');
    }
  }

  private weeklyTypes(): string[] {
    return ['all', 'manga', 'hanman'];
  }

  private weeklyTypeLabel(type: string): ResourceStr {
    if (type === 'manga') {
      return $r('app.string.comic_tab_items_1');
    }
    if (type === 'hanman') {
      return $r('app.string.comic_tab_items_2');
    }
    return $r('app.string.comic_tab_items_0');
  }

  private coverHeight(): number {
    let columns = this.isTablet ? 4 : 3;
    return (this.screenWidth - 16 - 8 * (columns - 1)) / columns / 0.72;
  }

  private async onPageReady(ctx: NavDestinationContext): Promise<void> {
    let params = ctx.pathInfo.param as SectionMoreParams | null;
    if (params === null) {
      return;
    }
    this.sectionId = params.id;
    if (this.sectionId === '26') {
      this.sectionTitle = $r('app.string.comic_weekly_update');
      this.weeklyDate = this.todayDate();
      this.weeklyType = 'all';
    } else {
      this.sectionTitle = params.title;
    }
    await this.loadPage();
  }

  private async loadPage(force: boolean = false): Promise<void> {
    if (this.sectionId.length === 0) {
      return;
    }
    this.isLoading = this.albums.length === 0;
    this.loadFailed = false;
    try {
      let key = this.sectionId === '26'
        ? DataResource.feedWeekly(this.weeklyType, this.weeklyDate, this.page)
        : DataResource.feedMore(this.sectionId, this.page);
      let result = await this.repo.get<AlbumPage>(key,
        force ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing);
      if (result === null) {
        this.loadFailed = true;
        return;
      }
      this.total = result.total;
      let albums: AlbumViewModel[] = [];
      for (let raw of result.list) {
        albums.push(AlbumViewModel.fromApiInfo(raw,
          this.apiService.coverSource(raw.id, '_3x4', raw.image ?? '')));
      }
      if (this.page === 0) {
        this.albums = albums;
      } else {
        this.albums = this.albums.concat(albums);
      }
      this.dataVersion++;
    } catch (err) {
      console.error(`[SectionMorePage] load failed: ${JSON.stringify(err)}`);
      this.loadFailed = true;
    } finally {
      this.isLoading = false;
      this.isRefreshing = false;
    }
  }

  private loadMore(): void {
    if (this.isLoading || this.loadFailed) {
      return;
    }
    if (this.total > 0 && this.albums.length >= this.total) {
      return;
    }
    this.page++;
    this.loadPage();
  }

  private reloadFromFirstPage(force: boolean = false): void {
    this.page = 0;
    this.albums = [];
    this.dataVersion++;
    this.loadPage(force);
  }

  private pullRefresh(): void {
    this.reloadFromFirstPage(true);
  }

  private onWeeklyDateChange(date: number): void {
    if (this.weeklyDate === date) {
      return;
    }
    this.weeklyDate = date;
    this.reloadFromFirstPage();
  }

  private onWeeklyTypeChange(type: string): void {
    if (this.weeklyType === type) {
      return;
    }
    this.weeklyType = type;
    this.reloadFromFirstPage();
  }

  private onAlbumClick(album: AlbumViewModel): void {
    let params = {
      albumId: album.id,
      albumName: album.name
    } as AlbumDetailParams;
    navPush('AlbumDetailPage', params);
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function SectionMorePageBuilder() {
  SectionMorePage();
}
