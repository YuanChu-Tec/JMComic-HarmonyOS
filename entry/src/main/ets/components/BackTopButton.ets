/**
 * 官方各页通用回顶按钮（模块 77397）：
 * w-14 h-14 rounded-full fixed bottom-[10rem] right-3 bg-og text-white z-50
 * （官方 CSS :root font-size:.8rem → 1rem≈12.8px，即 45×45 / bottom 128 / right 10，
 *  与首页 5169 的浮层按钮同尺寸），
 * 滚动超过 500 显示，点击平滑回顶。
 *
 * 首页 5169 的浮层按钮是另一套实现（尺寸/底色/位置/成组切换不同），留在 HomeView 不接入本组件。
 * 显示与否由页面按自己的滚动容器计算后传入 visible；点击回顶由页面用自己的 Scroller 执行。
 * 智感握姿：左手握持（gripBtnPos=2）时换到左下，换边动画由 Index 的 animateTo 驱动。
 */
@Component
export struct BackTopButton {
  @Prop visible: boolean = false;
  /** 智感握姿落位（Index 全局策略层写入）：2=左手 → 左下；0=右手/未握持 → 右下 */
  @StorageProp('gripBtnPos') gripBtnPos: number = 0;
  onTap: () => void = () => {
  };

  build() {
    if (this.visible) {
      Column() {
        Image($r('app.media.float_expand_less'))
          .width(24)
          .height(24)
      }
      .width(45)
      .height(45)
      .borderRadius(23)
      .backgroundColor($r('app.color.og'))
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .position(this.buttonPosition())
      .zIndex(50)
      .onClick(() => {
        this.onTap();
      })
    }
  }

  private buttonPosition(): Edges {
    if (this.gripBtnPos === 2) {
      return { left: 10, bottom: 128 } as Edges;
    }
    return { right: 10, bottom: 128 } as Edges;
  }
}
