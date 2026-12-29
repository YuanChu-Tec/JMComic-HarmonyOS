import { ApiService } from '../network/ApiService';
import { CacheManager } from '../services/CacheManager';
import { ErrorCenter } from '../common/ErrorCenter';
import { navPush } from '../common/NavHelper';
import { NovelDetailParams } from '../common/RouteParams';
import {
  FavoriteFolderItem, NovelActionData, NovelFavoritesData,
} from '../models/dto/ApiDto';
import { Novel } from '../models/Novel';
import { DataPolicy, DataRepository } from '../repository/DataRepository';
import { NovelPage } from '../repository/ResourceProvider';
import { DataResource } from '../repository/Resource';
import { CoverContentCardView } from '../components/CoverContentCardView';
import { FolderSelectDialog } from '../components/FolderSelectDialog';
import { LoadingDialog } from '../components/LoadingDialog';
import { BackTopButton } from '../components/BackTopButton';
import { PagedGridList } from '../components/PagedGridList';

/** 官方 /novels 排序菜单项：前 4 项为时间筛选（t），后 4 项为排序（o） */
interface NovelSortItem {
  title: string;
  o: string;
  t: string;
}

const NOVEL_LIKE_PREF: string = 'pref_novel_like_items';
const NOVEL_MARK_PREF: string = 'pref_novel_mark_items';

const NOVEL_SORT_ITEMS: NovelSortItem[] = [
  { title: '全部', o: '', t: 'a' },
  { title: '时间 今天', o: '', t: 't' },
  { title: '时间 这周', o: '', t: 'w' },
  { title: '时间 本月', o: '', t: 'm' },
  { title: '最新', o: 'mr', t: '' },
  { title: '最多点击', o: 'mv', t: '' },
  { title: '最多章节', o: 'mp', t: '' },
  { title: '最多爱心', o: 'tf', t: '' },
];

/**
 * 官方 /novels（模块 11137）小说 Tab 内容体。
 * 对齐排序下拉、关键字搜索、作者点击搜索、点赞/收藏本地标记与单行总数提示。
 * 卡片详情跳转到官方 /novels/detail，本端未迁详情页，按平台等价方式用浏览器打开。
 */
@Component
export struct NovelsView {
  @State books: Novel[] = [];
  /** 同名页数不变但内容替换时，通知 PagedGridList 刷新槽内内容 */
  @State dataVersion: number = 0;
  @State total: number = 0;
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State isSearchMode: boolean = false;
  @State sortOrder: string = 'mr';
  @State sortDate: string = 'a';
  @State query: string = '';
  @State likedIds: Set<string> = new Set<string>();
  @State markedIds: Set<string> = new Set<string>();
  @State filter: string = '';
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;
  /** 官方 77397：滚动超过 500 显示回顶浮层按钮 */
  @State showBackTop: boolean = false;
  private mainScroller: Scroller = new Scroller();
  @StorageProp('isLoggedIn') loggedIn: boolean = false;
  /** 详情页标签/作者点击后请求小说 Tab 搜索该关键字 */
  @StorageProp('novelsTabFilterTick') @Watch('onTabFilterRequest') novelsTabFilterTick: number = 0;

  private api: ApiService = ApiService.getInstance();
  private cache: CacheManager | null = null;
  /** 下拉刷新是否已有一轮在跑：Refresh 只管指示器，挡不住重复触发 */
  private isPulling: boolean = false;
  /** 小说收藏夹列表（点收藏成功打开选择弹窗前拉取） */
  private folderList: FavoriteFolderItem[] = [];
  /** 当前待选收藏夹的小说 id（对应官方 editFolder.aid） */
  private pendingMarkAid: string = '';
  private folderDialogController: CustomDialogController | null = null;

  /** 左下点赞 / 右下收藏覆盖层：与首页 AlbumList.CardOverlay 同一形态，经 coverOverlay 挂载 */
  @Builder
  NovelActions(item: Novel) {
    Stack({ alignContent: Alignment.BottomStart }) {
      Stack() {
        Image($r('app.media.cover_favorite'))
          .width(24)
          .height(24)
          .fillColor(this.likedIds.has(String(item.id))
            ? $r('app.color.red_600') : $r('app.color.og'))
      }
      .padding(2)
      .borderRadius(2)
      .backgroundColor($r('app.color.cover_action_bg'))
      .margin({ left: 8, bottom: 8 })
      .onClick(() => this.onLike(item))
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)

    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        SymbolGlyph(this.markedIds.has(String(item.id))
          ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'))
          .fontSize(24)
          .fontColor([this.markedIds.has(String(item.id))
            ? $r('app.color.og') : $r('app.color.white')])
      }
      .padding(2)
      .borderRadius(2)
      .backgroundColor($r('app.color.cover_action_bg'))
      .margin({ right: 8, bottom: 8 })
      .onClick(() => this.onMark(item))
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  /** 官方作者按钮：点击按作者搜索 */
  @Builder
  NovelAuthor(item: Novel) {
    Text(item.author)
      .fontSize(12)
      .fontColor($r('app.color.og'))
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .width('100%')
      .onClick(() => this.searchNovel(item.author))
  }

  @Builder
  NovelCard(item: Novel) {
    Column() {
      CoverContentCardView({
        src: this.novelImage(item),
        viewWidth: '100%',
        viewHeight: 230,
        title: item.name,
        description: item.lastChapterTitle,
        imageAlt: `${item.id}`,
        // 官方书名 text-gy dark:text-white；最新章节 text-gy dark:text-lgy
        titleColor: $r('app.color.gy_white'),
        descriptionColor: $r('app.color.gy_lgy'),
        onCoverClick: () => this.openDetail(item),
        onTitleClick: () => this.openDetail(item),
        coverOverlay: () => {
          this.NovelActions(item)
        },
        meta: () => {
          this.NovelAuthor(item)
        }
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(8)
    .backgroundColor($r('app.color.white_bbk'))
    .borderRadius(6)
    .margin({ top: 6, bottom: 6 })
  }

  /** 系统 bindMenu 的自定义内容：保留官方 40% 宽、分隔线与选中高亮 */
  @Builder
  SortMenu() {
    Column() {
      ForEach(NOVEL_SORT_ITEMS.slice(0, 4), (item: NovelSortItem) => {
        this.SortMenuItem(item)
      }, (item: NovelSortItem) => `date_${item.t}`)

      Divider()
        .color($r('app.color.gy_og_30'))
        .margin({ top: 2, bottom: 2 })

      ForEach(NOVEL_SORT_ITEMS.slice(4, 8), (item: NovelSortItem) => {
        this.SortMenuItem(item)
      }, (item: NovelSortItem) => `order_${item.o}`)
    }
    .width(140)
    .padding({ top: 4, bottom: 4 })
  }

  @Builder
  SortMenuItem(item: NovelSortItem) {
    Text(item.title)
      .fontSize(14)
      .fontColor(this.isSortSelected(item)
        ? $r('app.color.og') : $r('app.color.fg'))
      .width('100%')
      .padding({
        left: 14,
        right: 14,
        top: 10,
        bottom: 10
      })
      .onClick(() => {
        if (item.t.length > 0) {
          this.sortDate = item.t;
        } else {
          this.sortOrder = item.o;
        }
        this.resetList(true);
      })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        Row() {
          Text(this.isSearchMode ? '搜索结果' : '小说')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.fg'))
            .layoutWeight(1)
            .margin({ left: 8 })

          Button() {
            Row({ space: 4 }) {
              Text($r('app.string.cat_sort_sort_by'))
                .fontSize(14)
                .fontColor($r('app.color.gy'))
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(18)
                .fontColor([$r('app.color.og')])
            }
          }
          // 官方 bg-[#ddd] dark:bg-nbk
          .backgroundColor($r('app.color.btn_gray'))
          .borderRadius(4)
          .height(34)
          .padding({ left: 10, right: 10 })
          .bindMenu(this.SortMenu(), {
            placement: Placement.BottomRight
          })
        }
        .width('100%')
        .padding({
          left: 12,
          right: 12,
          top: 8,
          bottom: 4
        })
        .backgroundColor($r('app.color.default_bg'))

        Row() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(24)
            .fontColor(['#AAAAAA']) // 官方 text-[#aaa]

          TextInput({ text: this.query, placeholder: $r('app.string.search_search_keyword') })
            .layoutWeight(1)
            .fontSize(15)
            .fontColor($r('app.color.fg'))
            .backgroundColor(Color.Transparent)
            .padding({ left: 8, right: 8 })
            .onChange((value: string) => {
              this.query = value;
            })
            .onSubmit(() => {
              this.searchNovel(this.query);
            })

          if (this.query.length > 0) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(18)
              .fontColor(['#AAAAAA']) // 官方 text-[#aaa]
              .onClick(() => this.resetList())
          }
        }
        .width('100%')
        .height(42)
        .margin({ top: 8, left: 8, right: 8 })
        .padding({ left: 8, right: 8 })
        .backgroundColor($r('app.color.white_nbk'))
        .borderRadius(6)

        Column() {
          Row() {
            Text($r('app.string.novel_show'))
              .fontSize(13)
              .fontColor($r('app.color.gy_white'))
            Text(' 1 到 ')
              .fontSize(13)
              .fontColor($r('app.color.gy_white'))
            Text(`${this.total}`)
              .fontSize(13)
              .fontColor($r('app.color.gy_og'))
            Text(' 中的 ')
              .fontSize(13)
              .fontColor($r('app.color.gy_white'))
            Text(`${this.total}`)
              .fontSize(13)
              .fontColor($r('app.color.gy_og'))
            Text($r('app.string.novel_novel'))
              .fontSize(13)
              .fontColor($r('app.color.gy_white'))
              .margin({ left: 4 })
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.white_nbk'))
          .borderRadius(6)
        }
        .width('100%')
        .padding({
          left: 8,
          right: 8,
          top: 8,
          bottom: 8
        })

        Refresh({ refreshing: $$this.isRefreshing }) {
          Scroll(this.mainScroller) {
            Column() {
              if (this.books.length > 0) {
                PagedGridList({
                  itemCount: this.books.length,
                  dataVersion: this.dataVersion,
                  useOwnScroll: false,
                  scrollMode: true,
                  columnsTemplate: '1fr 1fr',
                  columnsGap: 8,
                  rowsGap: 8,
                  contentLeft: 8,
                  contentRight: 8,
                  contentTop: 0,
                  contentBottom: this.bottomSafeHeight + 100,
                  itemBuilder: (index: number) => {
                    this.NovelCard(this.books[index])
                  },
                  keyBuilder: (index: number) => `novel_${this.books[index].id}`
                })
              } else if (!this.isLoading) {
                Column() {
                  Text($r('app.string.search_no_data_found'))
                    .fontSize(14)
                    .fontColor($r('app.color.gy'))
                }
                .width('100%')
                .height('50%')
                .justifyContent(FlexAlign.Center)
              }
            }
            .width('100%')
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .onDidScroll(() => {
            this.showBackTop = this.mainScroller.currentOffset().yOffset > 500;
          })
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
          this.mainScroller.scrollTo({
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

  async aboutToAppear(): Promise<void> {
    this.cache = await CacheManager.getInstance();
    this.likedIds = this.readIdsPref(NOVEL_LIKE_PREF);
    this.markedIds = this.readIdsPref(NOVEL_MARK_PREF);
    await this.loadList();
  }

  private novelImage(item: Novel): string {
    let raw: string = item.image ?? '';
    if (raw.length === 0) {
      return '';
    }
    if (/^https?:\/\//i.test(raw)) {
      return raw;
    }
    let host: string = this.api.getImageHost();
    return host.length > 0 ? `${host}${raw.startsWith('/') ? '' : '/'}${raw}` : raw;
  }

  private isSortSelected(item: NovelSortItem): boolean {
    return item.t.length > 0 ? this.sortDate === item.t : this.sortOrder === item.o;
  }

  /** 按官方语言键名取本地资源文案（toast 只接受 string） */
  private resText(name: string): string {
    try {
      return getContext(this).resourceManager.getStringByNameSync(name);
    } catch (err) {
      return '';
    }
  }

  private readIdsPref(key: string): Set<string> {
    let raw: string = this.cache?.getStringPref(key, '[]') ?? '[]';
    try {
      let arr = JSON.parse(raw) as string[];
      return new Set<string>(Array.isArray(arr) ? arr : []);
    } catch (err) {
      return new Set<string>();
    }
  }

  private saveIdsPref(key: string, ids: Set<string>): void {
    this.cache?.putStringPref(key, JSON.stringify(Array.from(ids)));
  }

  private toggleLocal(kind: 'like' | 'mark', id: string): void {
    let ids: Set<string> = kind === 'like' ? this.likedIds : this.markedIds;
    let next: Set<string> = new Set<string>(ids);
    if (kind === 'mark' && next.has(id)) {
      next.delete(id);
    } else {
      next.add(id);
    }
    if (kind === 'like') {
      this.likedIds = next;
      this.saveIdsPref(NOVEL_LIKE_PREF, next);
    } else {
      this.markedIds = next;
      this.saveIdsPref(NOVEL_MARK_PREF, next);
    }
  }

  /**
   * 唯一取数入口：页面只给资源与策略，网络/落库/内存缓存全由 DataRepository 负责。
   * force=false 走 LoadIfMissing（命中内存快照即复用，不重新请求）；
   * force=true 走 RefreshBlocking（强制联网，先写 novel 表再读表展示）。
   */
  private async loadList(showLoading: boolean = true, force: boolean = true): Promise<void> {
    if (showLoading) {
      this.isLoading = true;
    }
    try {
      let resource: DataResource = this.isSearchMode
        ? DataResource.novelSearch(this.query)
        : DataResource.novelList(this.sortOrder, this.sortDate);
      let policy: DataPolicy = force ? DataPolicy.RefreshBlocking : DataPolicy.LoadIfMissing;
      let page: NovelPage | null = await DataRepository.getInstance()
        .get<NovelPage>(resource, policy);
      if (page !== null) {
        this.books = page.list;
        this.total = page.total;
        this.dataVersion++;
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '小说列表加载失败');
    } finally {
      this.isLoading = false;
      this.isRefreshing = false;
    }
  }

  /** 下拉刷新：保留当前列表重新拉取，不叠全屏加载层 */
  private async pullRefresh(): Promise<void> {
    if (this.isPulling) {
      return;
    }
    this.isPulling = true;
    this.isRefreshing = true;
    await this.loadList(false, true);
    this.isPulling = false;
  }

  /**
   * 官方 re()：恢复默认列表并清空筛选。
   * 清除搜索时不强刷（复用仓库内存快照）；切换排序时 force=true 重新拉取。
   */
  private async resetList(force: boolean = false): Promise<void> {
    this.isSearchMode = false;
    this.query = '';
    this.filter = '';
    await this.loadList(false, force);
  }

  /** 官方 ce()：搜索模式并保留 ?filter= 参数 */
  private async searchNovel(keyword: string): Promise<void> {
    let kw: string = keyword.trim();
    if (kw.length === 0) {
      await this.resetList();
      return;
    }
    this.query = kw;
    this.isSearchMode = true;
    await this.loadList();
  }

  private async onLike(item: Novel): Promise<void> {
    let id: string = String(item.id);
    if (this.likedIds.has(id)) {
      ErrorCenter.toast(this.resText('snack_already_rated'));
      return;
    }
    this.toggleLocal('like', id);
    try {
      let resp = await this.api.novelAddLike({ 'id': id });
      let data = resp.data as Object as NovelActionData;
      let msg: string = data?.msg ?? resp.message ?? '';
      if (msg.length > 0) {
        ErrorCenter.toast(msg);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '评价失败');
    }
  }

  private async onMark(item: Novel): Promise<void> {
    let id: string = String(item.id);
    if (!this.loggedIn) {
      // 官方未登录点收藏：提示请先登录并打开登录弹窗；本端登录弹窗即 LoginPage
      ErrorCenter.toast(this.resText('login_please_login'));
      navPush('LoginPage');
      return;
    }
    // 官方点收藏立即切换本地标记，同时并行拉收藏夹列表
    this.toggleLocal('mark', id);
    let folderTask: Promise<void> = this.loadNovelFolders();
    try {
      let resp = await this.api.novelAddFavorites({ 'nid': id });
      await folderTask;
      let data = resp.data as Object as NovelActionData;
      if (data?.status === 'ok') {
        let type: string = data.type ?? '';
        if (type === 'remove') {
          this.pendingMarkAid = '';
        } else {
          // add / edit / move：打开收藏夹选择弹窗
          this.pendingMarkAid = id;
          this.openFolderDialog();
        }
      }
      let msg: string = data?.msg ?? resp.message ?? '';
      if (msg.length > 0) {
        ErrorCenter.toast(msg);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '收藏失败');
    }
  }

  /** 官方 de()：拉取 /novel_favorites?page=1&folder_id=&o= 的 folder_list 供弹窗选择 */
  private async loadNovelFolders(): Promise<void> {
    try {
      let resp = await this.api.novelFavoritesList({ 'page': '1', 'folder_id': '', 'o': '' });
      if (resp.code === 200) {
        let data = resp.data as Object as NovelFavoritesData;
        this.folderList = data?.folder_list ?? [];
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '收藏夹加载失败');
    }
  }

  private openFolderDialog(): void {
    this.folderDialogController = new CustomDialogController({
      builder: FolderSelectDialog({
        folders: this.folderList,
        onConfirm: (folderId: string, folderName: string): void => {
          this.handleFolderConfirm(folderId, folderName);
        }
      }),
      // 官方点击遮罩不关闭，仅右上角关闭或确认
      autoCancel: false,
      alignment: DialogAlignment.Center,
      customStyle: false
    });
    this.folderDialogController.open();
  }

  /** 官方 handleEditFolder('move')：未选文件夹则提示已添加收藏；否则调 novel_favorites_folder */
  private async handleFolderConfirm(folderId: string, folderName: string): Promise<void> {
    let aid: string = this.pendingMarkAid;
    this.pendingMarkAid = '';
    if (folderName.length === 0) {
      ErrorCenter.toast(this.resText('comic_added_to_favorites_success'));
      return;
    }
    try {
      let resp = await this.api.editNovelFavoritesList({
        'type': 'move',
        'folder_id': folderId,
        'folder_name': folderName,
        'nid': aid
      });
      let data = resp.data as Object as NovelActionData;
      let status: string = data?.status ?? '';
      let msg: string = data?.msg ?? '';
      if (status.length > 0 && msg.length > 0) {
        ErrorCenter.toast(msg);
      }
    } catch (err) {
      ErrorCenter.reportSilent(err, '移动收藏夹失败');
    }
  }

  /** 官方卡片跳转 /novels/detail?nid=&filter= */
  private openDetail(item: Novel): void {
    navPush('NovelDetailPage', {
      nid: `${item.id}`,
      filter: this.filter
    } as NovelDetailParams);
  }

  /** 消费详情页的标签/作者筛选请求，消费后复位 */
  private onTabFilterRequest(): void {
    let tick: number = AppStorage.get<number>('novelsTabFilterTick') ?? 0;
    if (tick <= 0) {
      return;
    }
    AppStorage.setOrCreate('novelsTabFilterTick', 0);
    let keyword: string = AppStorage.get<string>('novelsTabFilter') ?? '';
    AppStorage.setOrCreate('novelsTabFilter', '');
    if (keyword.length > 0) {
      this.searchNovel(keyword);
    }
  }
}
