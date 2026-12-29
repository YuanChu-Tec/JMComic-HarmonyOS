import { common, Want } from '@kit.AbilityKit';
import { ErrorCenter } from './ErrorCenter';

/**
 * Navigation 路由辅助：全局经 AppStorage 单例获取 NavPathStack。
 * 依据 docs/Navigation路由规范.md §3「子页获取 NavPathStack 方式2」：
 * 服务层/普通组件（CommentItem、JmAlbumCard 等）不做耦合注入，统一走这里。
 * Index 在 aboutToAppear 中把根容器实例写入 AppStorage('navPathStack')。
 */

/** 取当前 Tab 的导航栈；没有 Tab 栈时回退根栈 */
export function getNavPathStack(): NavPathStack | null {
  return AppStorage.get<NavPathStack>('activeNavPathStack')
    ?? AppStorage.get<NavPathStack>('navPathStack')
    ?? null;
}

/** 切换当前 Tab 的导航栈（Index 在 Tab 切换时写入） */
export function setActiveNavPathStack(stack: NavPathStack | null): void {
  AppStorage.setOrCreate('activeNavPathStack', stack);
}

/** 跳转到指定 NavDestination（router.pushUrl 的替代） */
export function navPush(name: string, param?: Object | null): void {
  let stack = getNavPathStack();
  if (!stack) {
    console.error('[Nav] navPathStack 未初始化，跳转被忽略: ' + name);
    return;
  }
  stack.pushPathByName(name, param ?? null);
}

/** 自替换当前页（router.replaceUrl 的替代），用于同型页面防栈堆叠跳转 */
export function navReplace(name: string, param?: Object | null): void {
  let stack = getNavPathStack();
  if (!stack) {
    console.error('[Nav] navPathStack 未初始化，替换被忽略: ' + name);
    return;
  }
  stack.replacePathByName(name, param ?? null);
}

/** 返回上一页（router.back 的替代）；栈空时等价于无操作 */
export function navPop(): void {
  getNavPathStack()?.pop();
}

/**
 * 官方 sessionStorage.relatedQuery：从详情页点「我推荐这本书」或相关推荐进入另一详情时，
 * 记录来源漫画 ID，供返回时回到来源详情页；到达来源页后清除。
 */
const RELATED_QUERY_KEY: string = 'relatedQuery';

export function setRelatedQuery(albumId: string): void {
  if ((parseInt(albumId) || 0) > 0) {
    AppStorage.setOrCreate(RELATED_QUERY_KEY, albumId);
  }
}

export function getRelatedQuery(): string {
  return AppStorage.get<string>(RELATED_QUERY_KEY) ?? '';
}

export function clearRelatedQuery(): void {
  AppStorage.delete(RELATED_QUERY_KEY);
}

/** 打开官方站内/站外链接（对标官方 <a target="_blank">，鸿蒙侧由系统浏览器承接） */
export function openInBrowser(url: string): void {
  if (url.length === 0) {
    return;
  }
  let want: Want = {
    action: 'ohos.want.action.viewData',
    entities: ['entity.system.browser'],
    uri: url
  };
  (getContext() as common.UIAbilityContext).startAbility(want).catch((err: Error) => {
    ErrorCenter.report(err, '打开链接失败');
  });
}
