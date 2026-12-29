import { PageNavigationBar } from './PageNavigationBar';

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

  /**
   * 整批替换数据源：LazyForEach 的 RELOAD 通知本身不带数量，
   * 重载时框架会重新调用 totalCount() 与 getData()，所以替换必须同时切 count 并发 RELOAD。
   */
  replaceAll(count: number): void {
    this.count = count;
    this.reload();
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
  @Prop currentPage: number = 1;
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
  private source: GridIndexDataSource = new GridIndexDataSource();
  /** 一次触底只触发一次；离开底部后重新解锁 */
  private loadMoreArmed: boolean = true;
  /** 上一次整批数据的首项 key：数量相同但整批换数据时用于区分 CHANGE 与 RELOAD */
  private lastFirstKey: string = '';

  onScrollOffset: (offset: number) => void = () => {
  };

  onLoadMore: () => void = () => {
  };

  onPageChange: (page: number) => void = () => {
  };

  keyBuilder: (index: number) => string = (index: number) => `${index}`;

  aboutToAppear(): void {
    this.source.setCount(this.itemCount, this.shiftOnCountChange);
    this.lastFirstKey = this.itemCount > 0 ? this.keyBuilder(0) : '';
  }

  @Builder
  EmptySlot() {
  }

  @Builder
  EmptyItem(_index: number) {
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

        if (!this.scrollMode) {
          // 官方翻页模式：不足一页仍显示分页器（仅页码 1，跳页组件禁用置灰）
          PageNavigationBar({
            currentPage: this.currentPage,
            totalPages: this.totalPages,
            loading: this.loadMoreLocked,
            onPageChange: (page: number): void => {
              if (this.onPageChange !== undefined) {
                this.onPageChange(page);
              }
            }
          })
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
    let countChanged: boolean = this.itemCount !== this.source.totalCount();
    let firstKey: string = this.itemCount > 0 ? this.keyBuilder(0) : '';
    // 首项 key 变化 = 整批换了数据（筛选 / 搜索 / 刷新）：整批替换数据源，不能按尾部追加只 ADD
    if (!this.shiftOnCountChange && firstKey !== this.lastFirstKey) {
      this.lastFirstKey = firstKey;
      this.source.replaceAll(this.itemCount);
    } else if (countChanged) {
      this.source.setCount(this.itemCount, this.shiftOnCountChange);
      this.lastFirstKey = firstKey;
    } else {
      this.source.changeItems(this.itemCount);
    }
  }

}
