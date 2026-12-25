/**
 * 通用 pageN 长列表容器。
 *
 * 只负责：
 * - Scroll / Grid 布局
 * - 卡片渲染
 * - 触底加载回调
 * - 翻页按钮
 *
 * 不负责：
 * - 数据读取
 * - 页码维护
 * - 空态 / 加载态 / 错误态 / footer
 *
 * 这些内容都由父组件通过 builder 插槽组合。
 */

class GridIndexDataSource implements IDataSource {
  private count: number = 0;
  private listeners: DataChangeListener[] = [];

  setCount(count: number, shiftExisting: boolean = false): void {
    if (count === this.count) {
      return;
    }
    let oldCount = this.count;
    this.count = count;
    for (let listener of this.listeners) {
      if (count > oldCount) {
        let operations: DataOperation[] = [];
        let add: DataAddOperation = {
          type: DataOperationType.ADD,
          index: oldCount,
          count: count - oldCount
        } as DataAddOperation;
        operations.push(add);
        // 只有头部插入会平移旧槽位；尾部追加只 ADD，避免整张 Grid 重建闪白
        if (shiftExisting) {
          for (let i = 0; i < oldCount; i++) {
            let change: DataChangeOperation = {
              type: DataOperationType.CHANGE,
              index: i
            } as DataChangeOperation;
            operations.push(change);
          }
        }
        listener.onDatasetChange(operations);
      } else {
        this.reload();
      }
    }
  }

  reload(): void {
    let reload: DataReloadOperation = {
      type: DataOperationType.RELOAD
    } as DataReloadOperation;
    for (let listener of this.listeners) {
      listener.onDatasetChange([reload]);
    }
  }

  /** 槽位不变、内容变化时逐项通知，避免整页 RELOAD 重建 */
  changeItems(count: number): void {
    if (count <= 0) {
      return;
    }
    let operations: DataOperation[] = [];
    for (let i = 0; i < count; i++) {
      let change: DataChangeOperation = {
        type: DataOperationType.CHANGE,
        index: i
      } as DataChangeOperation;
      operations.push(change);
    }
    for (let listener of this.listeners) {
      listener.onDatasetChange(operations);
    }
  }

  totalCount(): number {
    return this.count;
  }

  getData(index: number): number {
    return index;
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    let idx = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }
}

interface PageItem {
  page: number;
  ellipsis: boolean;
  key: string;
}

@Component
export struct PagedGridList {
  @Prop itemCount: number = 0;
  /** 父组件内容版本：变化时通知槽位内容更新，key 保持不变 */
  @Prop @Watch('onDataChanged') dataVersion: number = 0;
  @Prop columnsTemplate: string = '1fr 1fr 1fr';
  @Prop columnsGap: number = 8;
  @Prop rowsGap: number = 8;
  @Prop contentLeft: number = 8;
  @Prop contentRight: number = 8;
  @Prop contentTop: number = 8;
  @Prop contentBottom: number = 8;
  @Prop scrollTopPadding: number = 0;
  @Prop scrollBottomPadding: number = 0;
  /** true = 滑动无限加载；false = 翻页模式 */
  @Prop scrollMode: boolean = true;
  /** 列表内容区背景（逐项铺在 GridItem 上，行间露出页面背景） */
  @Prop gridBackgroundColor?: Resource;
  @Prop @Watch('onCurrentPagePropChanged') currentPage: number = 1;
  @Prop totalPages: number = 1;
  /** 数量增长时是否重映射旧槽位：向前插入旧页时 true，尾部追加时 false */
  @Prop shiftOnCountChange: boolean = false;
  /** 父容器触底时递增，由组件内部做单次触发防抖 */
  @Prop @Watch('onLoadMoreTriggerChanged') loadMoreTrigger: number = 0;
  /** 父组件正在加载，加载期间禁止重复触发 */
  @Prop loadMoreLocked: boolean = false;
  /** 嵌入父容器滚动时，父容器告知是否仍在底部 */
  @Prop @Watch('onScrollAtEndChanged') scrollAtEnd: boolean = false;
  /** false = 嵌入父组件已有滚动容器，不创建内部 Scroll */
  @Prop useOwnScroll: boolean = true;

  scroller: Scroller = new Scroller();
  @BuilderParam itemBuilder: (index: number) => void = this.EmptyItem;
  @BuilderParam emptyBuilder: () => void = this.EmptySlot;
  @BuilderParam footerBuilder: () => void = this.EmptySlot;
  @State displayPage: number = 1;
  @State jumpInput: string = '';
  @State jumpError: boolean = false;
  private source: GridIndexDataSource = new GridIndexDataSource();
  /** 一次触底只触发一次；离开底部后重新解锁 */
  private loadMoreArmed: boolean = true;

  onScrollOffset: (offset: number) => void = () => {
  };

  onLoadMore: () => void = () => {
  };

  onPageChange: (page: number) => void = () => {
  };

  keyBuilder: (index: number) => string = (index: number) => `${index}`;

  aboutToAppear(): void {
    this.displayPage = Math.max(1, this.currentPage);
    this.source.setCount(this.itemCount, this.shiftOnCountChange);
  }

  @Builder
  EmptySlot() {
  }

  @Builder
  EmptyItem(_index: number) {
  }

  @Builder
  PageNumberItem(item: PageItem) {
    if (item.ellipsis) {
      Text('…')
        .fontSize(14)
        .fontColor($r('app.color.gy'))
        .width(30)
        .height(30)
        .textAlign(TextAlign.Center)
    } else {
      Text(`${item.page}`)
        .fontSize(13)
        .fontColor(item.page === this.displayPage
          ? $r('app.color.on_og') : $r('app.color.fg'))
        .width(30)
        .height(30)
        .borderRadius(15)
        .textAlign(TextAlign.Center)
        .backgroundColor(item.page === this.displayPage
          ? $r('app.color.og') : Color.Transparent)
        .onClick(() => this.goPage(item.page))
    }
  }

  @Builder
  PageNavigation() {
    Column({ space: 8 }) {
      Row({ space: 4 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(16)
            .fontColor([$r('app.color.fg')])
        }
        .width(30)
        .height(30)
        .borderRadius(15)
        .backgroundColor($r('app.color.page_alt'))
        .opacity(this.displayPage > 1 ? 1 : 0.4)
        .onClick(() => {
          if (this.displayPage > 1) {
            this.goPage(this.displayPage - 1);
          }
        })

        ForEach(this.pageItems(), (item: PageItem) => {
          this.PageNumberItem(item)
        }, (item: PageItem) => item.key)

        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(16)
            .fontColor([$r('app.color.fg')])
        }
        .width(30)
        .height(30)
        .borderRadius(15)
        .backgroundColor($r('app.color.page_alt'))
        .opacity(this.displayPage < Math.max(1, this.totalPages) ? 1 : 0.4)
        .onClick(() => {
          if (this.displayPage < Math.max(1, this.totalPages)) {
            this.goPage(this.displayPage + 1);
          }
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 8 }) {
        TextInput({ text: this.jumpInput, placeholder: '跳页' })
          .type(InputType.Number)
          .width(96)
          .height(32)
          .fontSize(13)
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.page_alt'))
          .borderRadius(6)
          .onChange((value: string) => {
            this.jumpInput = value;
            this.jumpError = false;
          })
          .onSubmit(() => this.submitJump())

        Button('前往')
          .fontSize(13)
          .height(32)
          .width(64)
          .backgroundColor($r('app.color.og'))
          .fontColor($r('app.color.on_og'))
          .borderRadius(6)
          .onClick(() => this.submitJump())
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      if (this.jumpError) {
        Text(`请输入 1 - ${Math.max(1, this.totalPages)} 之间的页码`)
          .fontSize(12)
          .fontColor('#FF5A5F')
          .width('100%')
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  @Builder
  GridContent() {
    Column() {
      if (this.itemCount <= 0) {
        this.emptyBuilder()
      } else {
        Grid() {
          LazyForEach(this.source, (index: number) => {
            GridItem() {
              this.itemBuilder(index)
            }
            .backgroundColor(this.gridBackgroundColor ?? Color.Transparent)
          }, (index: number) => this.keyBuilder(index))
        }
        .columnsTemplate(this.columnsTemplate)
        .columnsGap(this.columnsGap)
        .rowsGap(this.rowsGap)
        .width('100%')
        .padding({
          left: this.contentLeft,
          right: this.contentRight,
          top: this.contentTop,
          bottom: this.contentBottom
        })

        this.footerBuilder()

        if (!this.scrollMode && this.totalPages > 1) {
          this.PageNavigation()
        }
      }
    }
    .width('100%')
  }

  build() {
    if (this.useOwnScroll) {
      Scroll(this.scroller) {
        this.GridContent()
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)
      .padding({ top: this.scrollTopPadding, bottom: this.scrollBottomPadding })
      .onReachEnd(() => this.requestLoadMore())
      .onDidScroll(() => {
        if (!this.scroller.isAtEnd()) {
          this.loadMoreArmed = true;
        }
        this.onScrollOffset(this.scroller.currentOffset().yOffset);
      })
    } else {
      this.GridContent()
    }
  }

  private onCurrentPagePropChanged(): void {
    this.displayPage = Math.max(1, this.currentPage);
  }

  private requestLoadMore(): void {
    if (!this.scrollMode || this.loadMoreLocked || !this.loadMoreArmed) {
      return;
    }
    this.loadMoreArmed = false;
    this.onLoadMore();
  }

  private onLoadMoreTriggerChanged(): void {
    this.requestLoadMore();
  }

  private onScrollAtEndChanged(): void {
    if (!this.scrollAtEnd) {
      this.loadMoreArmed = true;
    }
  }

  private onDataChanged(): void {
    if (this.itemCount === this.source.totalCount()) {
      this.source.changeItems(this.itemCount);
    } else {
      this.source.setCount(this.itemCount, this.shiftOnCountChange);
    }
  }

  private addPageItem(items: PageItem[], page: number): void {
    for (let item of items) {
      if (!item.ellipsis && item.page === page) {
        return;
      }
    }
    items.push({ page: page, ellipsis: false, key: `${page}` } as PageItem);
  }

  private addEllipsis(items: PageItem[], key: string): void {
    items.push({ page: 0, ellipsis: true, key: key } as PageItem);
  }

  /** 官方 MUI usePagination：boundaryCount=1，siblingCount=1 */
  private pageItems(): PageItem[] {
    let total = Math.max(1, this.totalPages);
    let current = Math.max(1, Math.min(total, this.displayPage));
    let boundary = 1;
    let sibling = 1;
    let items: PageItem[] = [];

    for (let page = 1; page <= Math.min(boundary, total); page++) {
      this.addPageItem(items, page);
    }

    let start = Math.max(Math.min(current - sibling, total - boundary - 2 * sibling - 1), boundary + 2);
    let end = Math.min(Math.max(current + sibling, boundary + 2 * sibling + 2), total - boundary - 1);

    if (start > boundary + 2) {
      this.addEllipsis(items, 'left');
    } else if (boundary + 1 < total - boundary) {
      this.addPageItem(items, boundary + 1);
    }

    for (let page = start; page <= end; page++) {
      this.addPageItem(items, page);
    }

    if (end < total - boundary - 1) {
      this.addEllipsis(items, 'right');
    } else if (total - boundary > boundary) {
      this.addPageItem(items, total - boundary);
    }

    for (let page = Math.max(total - boundary + 1, boundary + 1); page <= total; page++) {
      this.addPageItem(items, page);
    }

    return items;
  }

  private goPage(page: number): void {
    let pages = Math.max(1, this.totalPages);
    let target = Math.max(1, Math.min(pages, page));
    this.jumpInput = '';
    this.jumpError = false;
    console.info(`[PagedGridList] goPage ${this.displayPage} -> ${target}`);
    // 页码只在父组件加载成功后通过 currentPage 回填，避免“只变页码不变内容”
    if (target !== this.displayPage) {
      this.onPageChange(target);
    }
  }

  private submitJump(): void {
    let pages = Math.max(1, this.totalPages);
    let trimmed = this.jumpInput.trim();
    let value = Number(trimmed);
    if (trimmed.length === 0 || !Number.isInteger(value) || value < 1 || value > pages) {
      this.jumpError = true;
      return;
    }
    this.goPage(value);
  }
}
