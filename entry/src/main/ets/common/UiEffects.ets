/**
 * 视觉效果共享件：玻璃发丝描边。
 *
 * 历史包袱说明（API 26 调研结论，2026-12-07）：沉浸光感材质相关代码已整体迁往
 * LightMaterial.ets（零引用保留）。原因：
 * 1. `@ohos.arkui.uiMaterial` 模块自 API 26 起存在，本项目 compatibleSdkVersion
 *    为 6.1.1(24)，本文件被众多页面静态 import，会把模块加载带进低版本设备；
 * 2. 官方约束材质仅在 Navigation/NavDestination 标题栏或底部 TabBar 生效，
 *    本项目全部页面为自绘顶栏（内容区），挂载无效果；
 * 3. `.systemMaterial()` 属性方法在 API 24 运行时不存在，内容区挂载既无效果
 *    又有低版本渲染崩溃风险。
 * 内容区一律用「半透明底 + 发丝描边」玻璃边缘承担可视化边缘职责。
 */

/** 发丝描边：0.5vp 系统分割线色，随深浅色自适应，仅做轮廓提示 */
export const HAIRLINE_BORDER: BorderOptions = {
  width: 0.5,
  color: $r('sys.color.comp_divider')
};
