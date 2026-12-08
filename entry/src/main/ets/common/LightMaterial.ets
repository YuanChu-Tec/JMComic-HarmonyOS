/**
 * 沉浸光感材质共享件（API 26 uiMaterial.ImmersiveMaterial + 光感交互反馈）。
 *
 * ⚠️ 本文件刻意不被任何页面/组件 import（零引用）：
 * - `@ohos.arkui.uiMaterial` 模块自 API 26 起存在；本项目 compatibleSdkVersion 为
 *   6.1.1(24)，静态 import 链会把该模块加载带进低版本设备，模块缺失有启动风险。
 * - 官方约束材质仅在 Navigation/NavDestination 标题栏或底部 TabBar 生效；
 *   自绘顶栏（本项目全部页面）属内容区，挂载无效果（Material inactive: out of scope）。
 *
 * 后续把顶栏迁移到 Navigation 标题栏、且 compatibleSdkVersion 升到 26 后，
 * 将本文件加入 import 链并用 `.systemMaterial(getLightMaterial())` 挂载即可。
 */

import { uiMaterial } from '@kit.ArkUI';
import { DeviceUtils } from 'common';

let cachedMaterial: uiMaterial.ImmersiveMaterial | undefined | null = null;

/**
 * 沉浸光感材质单例。
 * 模拟器 / 低版本运行时 / 不支持设备返回 undefined，调用方回退纯色底。
 */
export function getLightMaterial(): uiMaterial.ImmersiveMaterial | undefined {
  if (cachedMaterial !== null) {
    return cachedMaterial;
  }
  cachedMaterial = createLightMaterial();
  return cachedMaterial;
}

function createLightMaterial(): uiMaterial.ImmersiveMaterial | undefined {
  if (DeviceUtils.isEmulator()) {
    return undefined;
  }
  try {
    // 低版本运行时无此模块/接口，typeof 探测 + try/catch 双保险
    if (typeof uiMaterial.isImmersiveMaterialSupported === 'function' && !uiMaterial.isImmersiveMaterialSupported()) {
      return undefined;
    }
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.REGULAR,
      lightEffect: { color: Color.White }
    });
  } catch (e) {
    console.warn('[LightMaterial] immersive material unsupported:', JSON.stringify(e));
    return undefined;
  }
}
