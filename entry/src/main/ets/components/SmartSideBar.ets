/**
 * 通用侧边胶囊：可自由拖动，松手自动吸附最近屏幕边（左 / 右 / 底）。
 *
 * 排列完全由组件内部处理：
 * - 左 / 右停靠：竖排，格子之间横线分隔；
 * - 底部停靠：横排，格子之间竖线分隔；
 * - 使用方只提供每格数据（文案 / 图标 / 禁用态）与点击回调，不关心方向。
 *
 * 位置与停靠边写入 PersistentStorage，重新进入 / 重启后恢复。
 *
 * 可用 topInset / bottomInset 将胶囊纵向限制在页面上下栏之间的空白区；
 * allowDockBottom = false 时只允许左右两侧吸附（阅读页等场景）。
 *
 * 用法（父页面）：
 *   SmartSideBar({
 *     items: [
 *       { label: '上一页', enabled: true },
 *       { label: '设置', icon: $r('sys.symbol.gearshape') },
 *       { label: '下一页', enabled: false }
 *     ],
 *     onItemClick: (index: number) => { ... },
 *     defaultDock: 1,
 *     storageKey: 'searchSideBar'
 *   })
 */

import { curves, display } from '@kit.ArkUI';
import { HAIRLINE_BORDER } from '../utils/UiEffects';

/** 停靠边：0 左，1 右，2 底 */
const DOCK_LEFT: number = 0;
const DOCK_RIGHT: number = 1;
const DOCK_BOTTOM: number = 2;

const SNAP_DURATION_MS: number = 320;
/** 吸附弹簧：响应时间（越小越快） */
const SNAP_RESPONSE: number = 0.5;
/** 吸附弹簧：阻尼比（越小回弹越明显，默认 0.825） */
const SNAP_DAMPING: number = 0.6;
const EDGE_GAP: number = 12;
const UNSAVED_OFFSET: number = -99999;

/** 胶囊里一格的数据 */
export interface SideBarItemData {
  label: string;
  /** 可选副标题，显示在文案下方（如"共 8502 部"） */
  subLabel?: string;
  /** 可选系统图标；不传则只显示文字 */
  icon?: Resource;
  /** 不传视为可用 */
  enabled?: boolean;
}

@Component
export struct SmartSideBar {
  /** 每一格的数据，排列方向由组件按停靠边决定 */
  @Prop items: SideBarItemData[] = [];
  /** 点击第 index 格 */
  onItemClick: (index: number) => void = () => {
  };
  /** 每格宽高（vp）；autoWidth / autoHeight 为 true 时由内容撑开，数值仅作下限 */
  itemWidth: number = 56;
  itemHeight: number = 46;
  autoWidth: boolean = false;
  autoHeight: boolean = false;
  /** 胶囊背景色 */
  capsuleColor: ResourceColor = $r('app.color.overlay_bg');
  /** 胶囊圆角 */
  capsuleRadius: number = 30;
  /** 胶囊描边 */
  capsuleBorder: BorderOptions = HAIRLINE_BORDER;
  /** 文字 / 图标 / 禁用态颜色 */
  itemLabelColor: ResourceColor = $r('app.color.text_secondary');
  itemIconColor: ResourceColor = $r('app.color.text_primary');
  itemDisabledColor: ResourceColor = $r('app.color.text_disabled');
  /** 首次进入时的停靠边：0 左、1 右、2 底 */
  defaultDock: number = DOCK_RIGHT;
  /** 位置持久化 key 前缀，多个胶囊需要各自不同 */
  storageKey: string = 'smartSideBar';
  /** 是否允许停靠底边；阅读器等只允许左右吸附的页面置 false */
  allowDockBottom: boolean = true;
  /** 挂载时是否按当前握姿决定停靠边；随工具栏反复挂载的侧栏（阅读页）置 true */
  followGripOnMount: boolean = false;
  /** 顶部不可占用高度（vp，安全区 + 顶栏）：胶囊不得进入该线以上的区域 */
  @Prop @Watch('onBoundsChanged') topInset: number = 0;
  /** 底部不可占用高度（vp，安全区 + 底栏）：胶囊不得进入该线以下的区域 */
  @Prop @Watch('onBoundsChanged') bottomInset: number = 0;
  /** 智感握姿落位（Index 全局策略层写入）：2=左手，0=右手/未握持 */
  @StorageProp('gripBtnPos') @Watch('onGripChanged') gripBtnPos: number = 0;

  /** 当前停靠边 */
  @State private dock: number = DOCK_RIGHT;
  /** 胶囊中心坐标（vp） */
  @State private centerX: number = 0;
  @State private centerY: number = 0;
  /** 内容实际尺寸 */
  @State private layoutWidth: number = 60;
  @State private layoutHeight: number = 180;
  /** 位置是否已初始化 */
  @State private ready: boolean = false;

  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private fingerStartX: number = 0;
  private fingerStartY: number = 0;
  private savedDock: number = DOCK_RIGHT;
  private savedOffset: number = UNSAVED_OFFSET;
  private screenWidth: number =
    display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
  private screenHeight: number =
    display.getDefaultDisplaySync().height / display.getDefaultDisplaySync().densityPixels;

  aboutToAppear(): void {
    PersistentStorage.persistProp(`${this.storageKey}Dock`, this.defaultDock);
    PersistentStorage.persistProp(`${this.storageKey}Offset`, UNSAVED_OFFSET);
    this.savedDock = AppStorage.get<number>(`${this.storageKey}Dock`) ?? this.defaultDock;
    this.savedOffset = AppStorage.get<number>(`${this.storageKey}Offset`) ?? UNSAVED_OFFSET;
  }

  /** 旋转后的视觉宽高：底部停靠时与布局宽高互换 */
  private visualWidth(): number {
    return this.dock === DOCK_BOTTOM ? this.layoutHeight : this.layoutWidth;
  }

  private visualHeight(): number {
    return this.dock === DOCK_BOTTOM ? this.layoutWidth : this.layoutHeight;
  }

  /** 可用区上边界对应的胶囊中心最小 y（顶栏下沿 + 间距） */
  private minCenterY(h: number): number {
    return this.topInset + EDGE_GAP + h / 2;
  }

  /** 可用区下边界对应的胶囊中心最大 y（底栏上沿 - 间距）；区间过窄时退化为下边界 */
  private maxCenterY(h: number): number {
    let bottom = this.screenHeight - this.bottomInset - EDGE_GAP - h / 2;
    return Math.max(this.minCenterY(h), bottom);
  }

  /** 顶 / 底栏高度变化（显隐、安全区或尺寸变化）：把胶囊收回可用区，不改变停靠边 */
  private onBoundsChanged(): void {
    if (!this.ready) {
      return;
    }
    let h = this.visualHeight();
    let y = Math.max(this.minCenterY(h), Math.min(this.maxCenterY(h), this.centerY));
    if (y === this.centerY) {
      return;
    }
    this.centerY = y;
    this.persist();
  }

  /** 测量到尺寸后，按保存值或默认右下落位 */
  private initPosition(): void {
    if (this.ready || this.layoutWidth <= 0 || this.layoutHeight <= 0) {
      return;
    }
    let hasSaved = this.savedOffset !== UNSAVED_OFFSET;
    // 没有保存位置时按握姿决定初次落位：左手停左，右手/未握持停默认边
    let initDock = hasSaved ? this.savedDock : this.defaultDock;
    if (!hasSaved && this.defaultDock !== DOCK_BOTTOM) {
      initDock = this.gripBtnPos === 2 ? DOCK_LEFT : this.defaultDock;
    }
    // 只允许左右吸附时：历史/默认的底部停靠退回默认边
    if (!this.allowDockBottom && initDock === DOCK_BOTTOM) {
      initDock = this.defaultDock === DOCK_BOTTOM ? DOCK_RIGHT : this.defaultDock;
    }
    // 反复挂载的侧栏（随工具栏显隐）：每次出现都对齐当前握姿侧，
    // 否则已保存的停靠边会盖住握姿，手动拖拽只在本次挂载内生效
    if (this.followGripOnMount) {
      initDock = this.gripBtnPos === 2 ? DOCK_LEFT : DOCK_RIGHT;
    }
    this.dock = initDock;
    let w = this.visualWidth();
    let h = this.visualHeight();
    let x = this.screenWidth - EDGE_GAP - w / 2;
    let y = this.screenHeight - EDGE_GAP - h / 2;
    if (this.dock === DOCK_LEFT) {
      x = EDGE_GAP + w / 2;
      y = hasSaved ? this.savedOffset : y;
    } else if (this.dock === DOCK_RIGHT) {
      x = this.screenWidth - EDGE_GAP - w / 2;
      y = hasSaved ? this.savedOffset : y;
    } else {
      x = hasSaved ? this.savedOffset : this.screenWidth / 2;
      y = this.screenHeight - EDGE_GAP - h / 2;
      x = Math.max(w / 2 + EDGE_GAP, Math.min(this.screenWidth - w / 2 - EDGE_GAP, x));
    }
    this.centerX = x;
    this.centerY = Math.max(this.minCenterY(h), Math.min(this.maxCenterY(h), y));
    this.ready = true;
    if (!hasSaved) {
      this.persist();
    }
  }

  private persist(): void {
    AppStorage.setOrCreate(`${this.storageKey}Dock`, this.dock);
    AppStorage.setOrCreate(`${this.storageKey}Offset`,
      this.dock === DOCK_BOTTOM ? this.centerX : this.centerY);
  }

  /** 松手：吸附到最近的一条边 */
  private snapToNearest(): void {
    let dLeft = this.centerX;
    let dRight = this.screenWidth - this.centerX;
    let dBottom = this.screenHeight - this.centerY;
    let dock = DOCK_RIGHT;
    let min = dRight;
    if (dLeft < min) {
      min = dLeft;
      dock = DOCK_LEFT;
    }
    if (this.allowDockBottom && dBottom < min) {
      dock = DOCK_BOTTOM;
    }
    this.snapToDock(dock);
  }

  /** 吸附到指定边：拖动松手与握姿换边共用 */
  private snapToDock(dock: number): void {
    let w = dock === DOCK_BOTTOM ? this.layoutHeight : this.layoutWidth;
    let h = dock === DOCK_BOTTOM ? this.layoutWidth : this.layoutHeight;
    let x = this.centerX;
    let y = this.centerY;
    if (dock === DOCK_LEFT) {
      x = EDGE_GAP + w / 2;
      y = Math.max(this.minCenterY(h), Math.min(this.maxCenterY(h), y));
    } else if (dock === DOCK_RIGHT) {
      x = this.screenWidth - EDGE_GAP - w / 2;
      y = Math.max(this.minCenterY(h), Math.min(this.maxCenterY(h), y));
    } else {
      y = this.screenHeight - EDGE_GAP - h / 2;
      x = Math.max(w / 2 + EDGE_GAP, Math.min(this.screenWidth - w / 2 - EDGE_GAP, x));
    }

    // 吸附回弹：response 越小越快，dampingFraction 越小弹得越明显
    this.getUIContext().animateTo({
      duration: SNAP_DURATION_MS,
      curve: curves.springMotion(SNAP_RESPONSE, SNAP_DAMPING)
    }, () => {
      this.dock = dock;
      this.centerX = x;
      this.centerY = y;
    });
    this.persist();
  }

  /** 智感握姿：左手停左，右手/未握持停右；用户拖到底部时保持不动 */
  private onGripChanged(): void {
    if (!this.ready || this.dock === DOCK_BOTTOM) {
      return;
    }
    let target = this.gripBtnPos === 2 ? DOCK_LEFT : DOCK_RIGHT;
    if (target === this.dock) {
      return;
    }
    this.snapToDock(target);
  }

  /** 拖动中：按窗口坐标位移移动，限制在可用区（顶栏与底栏之间）内 */
  private onDragUpdate(screenDx: number, screenDy: number): void {
    let w = this.visualWidth();
    let h = this.visualHeight();
    let minY = this.topInset + h / 2;
    let maxY = Math.max(minY, this.screenHeight - this.bottomInset - h / 2);
    this.centerX = Math.max(w / 2, Math.min(this.screenWidth - w / 2, this.dragStartX + screenDx));
    this.centerY = Math.max(minY, Math.min(maxY, this.dragStartY + screenDy));
  }

  private itemEnabled(item: SideBarItemData): boolean {
    return item.enabled !== false;
  }

  build() {
    Stack() {
      // 固定竖排布局：底部时整体旋转 90° 排成横排；
      // 每格再反向旋回，文字保持正向；分割线不反向，随背景变成竖线
      Column({ space: 4 }) {
        ForEach(this.items, (item: SideBarItemData, index: number) => {
          if (index > 0) {
            Divider()
              .strokeWidth(0.5)
              .width(28)
              .color($r('sys.color.comp_divider'))
              .transition(TransitionEffect.OPACITY.animation({ duration: 200 }))
          }
          SideBarItem({
            label: item.label,
            subLabel: item.subLabel !== undefined ? item.subLabel : '',
            icon: item.icon !== undefined ? item.icon : null,
            isEnabled: this.itemEnabled(item),
            itemWidth: this.itemWidth,
            itemHeight: this.itemHeight,
            autoWidth: this.autoWidth,
            autoHeight: this.autoHeight,
            labelColor: this.itemLabelColor,
            iconColor: this.itemIconColor,
            disabledColor: this.itemDisabledColor,
            onItemClick: () => {
              this.onItemClick(index);
            }
          })
          .rotate({ angle: this.dock === DOCK_BOTTOM ? 90 : 0 })
          .transition(TransitionEffect.OPACITY.animation({ duration: 200 })
            .combine(TransitionEffect.scale({ x: 0.9, y: 0.9 })
              .animation({ duration: 200 })))
        }, (item: SideBarItemData, index: number) =>
          `${index}_${item.label}_${item.subLabel ?? ''}_${item.enabled ?? true}`)
      }
      .constraintSize({
        minWidth: this.autoWidth ? 0 : this.itemWidth + 4
      })
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 4, bottom: 4 })
      .borderRadius(this.capsuleRadius)
      .backgroundBlurStyle(BlurStyle.Thin)
      .backgroundColor(this.capsuleColor)
      .linearGradient({
        angle: 180,
        colors: [['#1FFFFFFF', 0], ['#00FFFFFF', 0.4]]
      })
      .border(this.capsuleBorder)
      .rotate({ angle: this.dock === DOCK_BOTTOM ? -90 : 0 })
      .opacity(this.ready ? 1 : 0)
      // Block 会连子节点一起屏蔽，导致 SideBarItem 的 onClick 收不到；
      // 用 Default 让子项参与命中测试，空白处的点击由下面的空 onClick 吞掉。
      .hitTestBehavior(HitTestMode.Default)
      .onClick(() => {
      })
      .position({ x: this.centerX - this.layoutWidth / 2, y: this.centerY - this.layoutHeight / 2 })
      .onAppear(() => {
        this.initPosition();
      })
      .onAreaChange((oldArea: Area, newArea: Area) => {
        let w = Number(newArea.width);
        let h = Number(newArea.height);
        if (w > 0 && h > 0) {
          this.layoutWidth = w;
          this.layoutHeight = h;
          if (!this.ready) {
            this.initPosition();
          }
        }
      })
      .parallelGesture(
        PanGesture({ direction: PanDirection.All })
          .onActionStart((event: GestureEvent) => {
            this.dragStartX = this.centerX;
            this.dragStartY = this.centerY;
            if (event.fingerList.length > 0) {
              this.fingerStartX = event.fingerList[0].globalX;
              this.fingerStartY = event.fingerList[0].globalY;
            }
          })
          .onActionUpdate((event: GestureEvent) => {
            if (event.fingerList.length > 0) {
              this.onDragUpdate(event.fingerList[0].globalX - this.fingerStartX,
                event.fingerList[0].globalY - this.fingerStartY);
            }
          })
          .onActionEnd(() => {
            this.snapToNearest();
          })
      )
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}

/**
 * 侧边胶囊里的一格：图标可选 + 文案 + 点击回调。
 * 由 SmartSideBar 内部使用，也可单独复用。
 */
@Component
export struct SideBarItem {
  /** @Prop：父组件更新 items 后，文案 / 副标题 / 禁用态要跟着刷新 */
  @Prop label: string = '';
  /** 副标题，显示在文案下方 */
  @Prop subLabel: string = '';
  icon: Resource | null = null;
  /** 避免与 CustomComponent 的 enabled() 属性重名 */
  @Prop isEnabled: boolean = true;
  itemWidth: number = 56;
  itemHeight: number = 46;
  /** 宽高自适应内容；false 时用 itemWidth / itemHeight 固定 */
  autoWidth: boolean = false;
  autoHeight: boolean = false;
  labelColor: ResourceColor = $r('app.color.text_secondary');
  iconColor: ResourceColor = $r('app.color.text_primary');
  disabledColor: ResourceColor = $r('app.color.text_disabled');
  onItemClick: () => void = () => {
  };

  aboutToAppear(): void {
    console.info(`[SideBarItem] label=${this.label}, subLabel=${this.subLabel}`);
  }

  build() {
    Column({ space: 2 }) {
      if (this.icon !== null) {
        SymbolGlyph(this.icon)
          .fontSize(20)
          .fontColor([this.isEnabled ? this.iconColor : this.disabledColor])
      }
      Text(this.label)
        .fontSize(10)
        .maxLines(2)
        .textAlign(TextAlign.Center)
        .fontColor(this.isEnabled ? this.labelColor : this.disabledColor)
      if (this.subLabel.length > 0) {
        Text(this.subLabel)
          .fontSize(8)
          .maxLines(2)
          .textAlign(TextAlign.Center)
          .fontColor(this.isEnabled ? this.labelColor : this.disabledColor)
      }
    }
    // 不直接设宽高：数值作为最小尺寸，auto 时完全由内容撑开
    .constraintSize({
      minWidth: this.autoWidth ? 0 : this.itemWidth,
      minHeight: this.autoHeight ? 0 : this.itemHeight
    })
    .padding(this.autoWidth || this.autoHeight ? { left: 8, right: 8, top: 4, bottom: 4 } : 0)
    .justifyContent(FlexAlign.Center)
    // 禁用态不能用 .enabled(false)：那会让组件退出命中测试，点击直接穿透到下层列表
    .hitTestBehavior(HitTestMode.Block)
    .onClick(() => {
      if (this.isEnabled) {
        this.onItemClick();
      }
    })
  }
}
