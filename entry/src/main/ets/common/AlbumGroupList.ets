/**
 * 按页分组的懒加载列表单元。
 *
 * 一个 PageGroup = 一个 UI 页；组内按列切成行，交给 LazyForEach 懒加载，
 * 既保留"一页一组"的分组结构，又不会一次性创建整页卡片。
 */

import { AlbumViewModel } from '../models/Album';

/** 按页分组：一组 = 一个 UI 页的卡片，渲染时不显示组头 */
export interface PageGroup {
  page: number;
  albums: AlbumViewModel[];
  /** 该页的行数据源；跟随数据，不跟随组件实例 */
  source: AlbumRowDataSource;
}

/**
 * 行数据源：一页的卡片按列切行后交给 LazyForEach。
 *
 * 由页面按「数据身份」（关键词 + 筛选 + 页码）持有，而不是由组件实例持有：
 * 组件被复用或重建都不影响数据，数据更新也只需 setAlbums 一次。
 */
export class AlbumRowDataSource implements IDataSource {
  private rows: AlbumViewModel[][] = [];
  private listeners: DataChangeListener[] = [];

  /** 按列数把一页切成行并通知刷新 */
  setAlbums(albums: AlbumViewModel[], columnCount: number): void {
    let cols = Math.max(1, columnCount);
    let rows: AlbumViewModel[][] = [];
    for (let i = 0; i < albums.length; i += cols) {
      let row: AlbumViewModel[] = [];
      for (let j = i; j < i + cols && j < albums.length; j++) {
        row.push(albums[j]);
      }
      rows.push(row);
    }
    this.rows = rows;
    for (let listener of this.listeners) {
      listener.onDataReloaded();
    }
  }

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): AlbumViewModel[] {
    return this.rows[index];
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

/** 单张漫画卡片 */
@Component
export struct AlbumCardView {
  album: AlbumViewModel = new AlbumViewModel();
  /** 传参回调：父组件可以传稳定引用，避免每次 build 新建闭包 */
  onTap: (album: AlbumViewModel) => void = () => {
  };

  build() {
    Column() {
      Image(this.album.coverUrl)
        .width('100%')
        .aspectRatio(0.72)
        .objectFit(ImageFit.Cover)
        .borderRadius({ topLeft: 8, topRight: 8 })
        .backgroundColor($r('app.color.bg_secondary'))

      Column() {
        Text(this.album.name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .lineHeight(18)
          .constraintSize({ minHeight: 36 })
          .align(Alignment.Top)

        Row() {
          Text(this.album.author)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.album.totalViews && this.album.totalViews !== '0') {
            Text(`${this.album.totalViews} 次`)
              .fontSize(10)
              .fontColor($r('app.color.text_disabled'))
          }
        }
        .width('100%')
        .margin({ top: 4 })
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 6, bottom: 8 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(8)
    .shadow({
      radius: 4,
      color: $r('app.color.scrim'),
      offsetX: 0,
      offsetY: 2
    })
    .onClick(() => this.onTap(this.album))
  }
}

/**
 * 一页卡片：ListItemGroup 内按行懒加载，组头不渲染。
 *
 * 纯展示：行数据由外部传入的 source 提供，组件自己不持有任何列表状态。
 * 这样组件被复用（同一 page 不同关键词）时不会拿着旧数据。
 */
@Component
export struct AlbumGroupView {
  page: number = 1;
  /** 由页面按数据身份持有并维护 */
  source: AlbumRowDataSource = new AlbumRowDataSource();
  cardWidth: string = '47%';
  onAlbumClick: (album: AlbumViewModel) => void = () => {
  };

  build() {
    ListItemGroup() {
      LazyForEach(this.source, (row: AlbumViewModel[]) => {
        ListItem() {
          Row({ space: 10 }) {
            ForEach(row, (album: AlbumViewModel) => {
              Column() {
                AlbumCardView({
                  album: album,
                  onTap: this.onAlbumClick
                })
              }
              .width(this.cardWidth)
              .margin({ bottom: 10 })
            }, (album: AlbumViewModel) => `${album.id}`)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .padding({ left: 12, right: 12 })
      }, (row: AlbumViewModel[]) => `${this.page}_${row[0].id}`)
    }
  }
}
