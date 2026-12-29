/**
 * 通用页码导航条（从 PagedGridList 抽出，供网格列表 / 非网格列表共用）。
 * 官方 MUI usePagination 形态：boundaryCount=1、siblingCount=1 + 跳页输入框。
 * 只负责页码展示与交互；翻页后的数据加载由父组件 onPageChange 承接。
 */

interface PageItem {
  page: number;
  ellipsis: boolean;
  key: string;
}

@Component
export struct PageNavigationBar {
  @Prop @Watch('onCurrentPagePropChanged') currentPage: number = 1;
  @Prop totalPages: number = 1;
  /** 加载中：禁用页码与跳页（对齐官方 disabled={loading}） */
  @Prop loading: boolean = false;
  @State displayPage: number = 1;
  @State jumpInput: string = '';
  @State jumpError: boolean = false;

  onPageChange?: (page: number) => void;

  aboutToAppear(): void {
    this.displayPage = Math.max(1, this.currentPage);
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
        .opacity(this.loading ? 0.5 : 1)
        .onClick(() => {
          if (!this.loading) {
            this.goPage(item.page);
          }
        })
    }
  }

  build() {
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
        .opacity(this.loading || this.displayPage <= 1 ? 0.4 : 1)
        .onClick(() => {
          if (!this.loading && this.displayPage > 1) {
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
        .opacity(this.loading || this.displayPage >= Math.max(1, this.totalPages) ? 0.4 : 1)
        .onClick(() => {
          if (!this.loading && this.displayPage < Math.max(1, this.totalPages)) {
            this.goPage(this.displayPage + 1);
          }
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 8 }) {
        TextInput({ text: this.jumpInput, placeholder: $r('app.string.comic_jump_to_page') })
          .type(InputType.Number)
          .width(96)
          .height(32)
          .fontSize(13)
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.page_alt'))
          .borderRadius(6)
          .enabled(!this.jumpDisabled())
          .opacity(this.jumpDisabled() ? 0.5 : 1)
          .onChange((value: string) => {
            this.jumpInput = value;
            this.jumpError = false;
          })
          .onSubmit(() => this.submitJump())

        Button() {
          if (this.loading) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color($r('app.color.on_og'))
          } else {
            Text($r('app.string.comic_go'))
              .fontSize(13)
              .fontColor($r('app.color.on_og'))
          }
        }
        .height(32)
        .width(64)
        .backgroundColor($r('app.color.og'))
        .borderRadius(6)
        .enabled(!this.jumpDisabled())
        .opacity(this.jumpDisabled() ? 0.7 : 1)
        .onClick(() => this.submitJump())
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      if (this.jumpError) {
        Text(this.rangeErrorText())
          .fontSize(12)
          .fontColor('#FF5A5F')
          .width('100%')
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  private onCurrentPagePropChanged(): void {
    this.displayPage = Math.max(1, this.currentPage);
  }

  /** 跳页禁用：官方 loading || pageLimit <= 1（不足一页仍显示页码 1，跳页输入与前往置灰不可点） */
  private jumpDisabled(): boolean {
    return this.loading || Math.max(1, this.totalPages) <= 1;
  }

  /** 对齐官方 comic.page_out_of_range（{{max}} 占位符替换） */
  private rangeErrorText(): string {
    try {
      let raw = getContext(this).resourceManager.getStringByNameSync('comic_page_out_of_range');
      return raw.replace('{{max}}', `${Math.max(1, this.totalPages)}`);
    } catch (err) {
      return `页码超出范围（最多 ${Math.max(1, this.totalPages)} 页）`;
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
    if (this.loading) {
      return;
    }
    let pages = Math.max(1, this.totalPages);
    let target = Math.max(1, Math.min(pages, page));
    this.jumpInput = '';
    this.jumpError = false;
    // 页码只在父组件加载成功后通过 currentPage 回填，避免“只变页码不变内容”
    if (target !== this.displayPage && this.onPageChange !== undefined) {
      this.onPageChange(target);
    }
  }

  private submitJump(): void {
    if (this.jumpDisabled()) {
      return;
    }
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
