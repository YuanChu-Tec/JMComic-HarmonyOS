import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { ThemeSetting } from '../components/ThemeSetting';
import { CacheManager } from '../services/CacheManager';
import { ComicLibrary } from '../services/ComicLibrary';
import { navPop } from '../common/NavHelper';
import { HAIRLINE_BORDER } from '../utils/UiEffects';
import { AppDatabase } from '../storage/AppDatabase';
import { MemoryCache } from '../services/MemoryCache';
import { ErrorCenter } from '../common/ErrorCenter';

/**
 * 设置页面（常用置顶，高级沉底；选择类设置统一左文右 Select 右对齐）
 *
 * - 显示：黑白模式
 * - 收藏与搜索：收藏方式、下载时自动收藏、搜索每页显示作品数
 * - 阅读：阅读页码清除、已读记录清除
 * - 存储与缓存：清理临时缓存、图片仓库占用、阅读缓存保留、已导出内容保留
 * - 高级 · 内容刷新：漫画字段、封面、章节图片重建间隔
 */
@Component
struct SettingsPage {
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  /** 服务端下发文本与界面语言：TW 繁体 / CN 简体 */
  @StorageProp('lang') appLang: string = CacheManager.DEFAULT_LANG;
  /** 缓存目录体积文案（异步计算后回填） */
  @State cacheText: string = '计算中…';
  /** 用户设置统一由 CacheManager 落 RDB，这里只绑定同名 AppStorage 镜像 */
  @StorageProp('pref_favorite_select_folder') favoriteSelectFolder: boolean = false;
  @StorageProp('pref_auto_favorite_on_download') autoFavoriteOnDownload: boolean = false;
  /** 全局列表浏览模式：false 翻页，true 滑动 */
  @StorageProp('pref_list_scroll_mode') listScrollMode: boolean = false;
  /** 图片仓库保留策略（0 表示不自动清理） */
  @StorageProp('pref_read_cache_days') readCacheDays: number = 7;
  /** 已导出内容保留：由「导出后立即删除」与「保留天数」两个镜像共同决定 */
  @StorageProp('auto_delete_after_export') autoDeleteAfterExport: boolean = false;
  @StorageProp('pref_exported_days') exportedDays: number = 0;
  /** 刷新内容 3 项的重建间隔（分钟，-1 表示每次都重建，0 表示不自动重建） */
  @StorageProp('pref_content_refresh_minutes_content_field') contentFieldMinutes: number = CacheManager.IMMEDIATE_REFRESH_MINUTES;
  @StorageProp('pref_content_refresh_minutes_content_cover') contentCoverMinutes: number = CacheManager.DEFAULT_CONTENT_TTL_MINUTES;
  @StorageProp('pref_content_refresh_minutes_content_image') contentImageMinutes: number = CacheManager.DEFAULT_CONTENT_TTL_MINUTES;
  /** 统一图片仓库体积（异步计算后回填） */
  @State librarySizeText: string = '计算中…';

  private readonly readCacheOptions: number[] = [0, 3, 7, 30];
  private readonly exportedDeleteNow: number = -1;
  private readonly exportedOptions: number[] = [0, 7, 30, -1];
  private cache: CacheManager | null = null;
  private refreshTargetKind: string = CacheManager.CONTENT_FIELD;
  private refreshDialog: CustomDialogController | null = null;

  async aboutToAppear(): Promise<void> {
    AppStorage.setOrCreate('topBarDark', false);
    this.cache = await CacheManager.getInstance();
    this.refreshCacheSize();
    this.refreshLibrarySize();
  }

  aboutToDisappear(): void {
    AppStorage.setOrCreate('topBarDark', true);
  }

  onBack(): void {
    navPop();
  }

  @Builder
  SectionTitle(title: string) {
    Text(title)
      .fontSize(12)
      .fontColor($r('app.color.lgy'))
      .width('100%')
      .padding({ left: 4, top: 12, bottom: 2 })
  }

  // ─── 收藏与搜索 ───

  private setFavoriteSelectFolder(enabled: boolean): void {
    if (this.favoriteSelectFolder === enabled) return;
    this.cache?.setFavoriteSelectFolderEnabled(enabled);
  }

  private setAutoFavoriteOnDownload(enabled: boolean): void {
    if (this.autoFavoriteOnDownload === enabled) return;
    this.cache?.setAutoFavoriteOnDownloadEnabled(enabled);
  }

  build() {
    NavDestination() {
      Column() {
        // ── 顶部栏 ──
        Row() {
          Stack() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(22)
              .fontColor([$r('app.color.fg')])
          }
          .backgroundColor($r('app.color.white_90'))
          .borderRadius(18)
          .border(HAIRLINE_BORDER)
          .width(36)
          .height(36)
          .onClick(() => this.onBack())

          Text('设置')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.fg'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
            .margin({ right: 36 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.topSafeHeight + 6, bottom: 6 })
        .backgroundColor($r('app.color.white_bbk'))

        // ── 内容区（常用置顶，高级沉底，Select 统一右对齐） ──
        Scroll() {
          Column() {
            // ══ 1. 显示 ══
            this.SectionTitle('显示')
            ThemeSetting()
            Row() {
              Text('界面与内容语言')
                .fontSize(15)
                .fontColor($r('app.color.fg'))
                .layoutWeight(1)

              Select([
                { value: '繁體中文' } as SelectOption,
                { value: '简体中文' } as SelectOption
              ])
                .selected(this.appLang === 'CN' ? 1 : 0)
                .value(this.appLang === 'CN' ? '简体中文' : '繁體中文')
                .font({ size: 13 })
                .fontColor($r('app.color.gy'))
                .selectedOptionFontColor($r('app.color.og'))
                .optionFontColor($r('app.color.fg'))
                .onSelect((index: number) => {
                  let v = index === 1 ? 'CN' : 'TW';
                  if (v === this.appLang) {
                    return;
                  }
                  CacheManager.getInstance().then((cache: CacheManager) => {
                    cache.setLang(v);
                    (getContext(this) as common.UIAbilityContext).getApplicationContext()
                      .setLanguage(v === 'CN' ? 'zh-CN' : 'zh-TW');
                  });
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .padding({
              left: 16,
              right: 16,
              top: 12,
              bottom: 12
            })
            .backgroundColor($r('app.color.white_bbk'))
            .borderRadius(12)
            .margin({ top: 8 })

            // ══ 2. 收藏与搜索 ══
            this.SectionTitle('收藏与搜索')
            Column() {
              Row() {
                Column() {
                  Text('收藏方式')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('收藏漫画时直接存入默认夹，或弹窗选择目标夹')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ right: 12 })

                Select([
                  { value: '默认文件夹' } as SelectOption,
                  { value: '弹窗选择夹' } as SelectOption
                ])
                  .selected(this.favoriteSelectFolder ? 1 : 0)
                  .value(this.favoriteSelectFolder ? '弹窗选择夹' : '默认文件夹')
                  .font({ size: 13 })
                  .fontColor($r('app.color.gy'))
                  .selectedOptionFontColor($r('app.color.og'))
                  .optionFontColor($r('app.color.fg'))
                  .onSelect((index: number) => {
                    this.setFavoriteSelectFolder(index === 1);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })

              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })

              Row() {
                Column() {
                  Text('下载时自动收藏')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('点击下载时自动收藏作品，收藏方式跟随上方设置（默认关闭）')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ right: 12 })

                Select([
                  { value: '关闭' } as SelectOption,
                  { value: '开启' } as SelectOption
                ])
                  .selected(this.autoFavoriteOnDownload ? 1 : 0)
                  .value(this.autoFavoriteOnDownload ? '开启' : '关闭')
                  .font({ size: 13 })
                  .fontColor($r('app.color.gy'))
                  .selectedOptionFontColor($r('app.color.og'))
                  .optionFontColor($r('app.color.fg'))
                  .onSelect((index: number) => {
                    this.setAutoFavoriteOnDownload(index === 1);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })

              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })

              Row() {
                Column() {
                  Text('列表浏览模式')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('首页与搜索统一：翻页按页浏览，滑动为连续加载')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ right: 12 })

                Select([
                  { value: '翻页' } as SelectOption,
                  { value: '滑动' } as SelectOption
                ])
                  .selected(this.listScrollMode ? 1 : 0)
                  .value(this.listScrollMode ? '滑动' : '翻页')
                  .font({ size: 13 })
                  .fontColor($r('app.color.gy'))
                  .selectedOptionFontColor($r('app.color.og'))
                  .optionFontColor($r('app.color.fg'))
                  .onSelect((index: number) => {
                    this.setListScrollMode(index === 1);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })
            }
            .width('100%')
            .backgroundColor($r('app.color.white_bbk'))
            .borderRadius(12)
            .margin({ top: 8 })

            // ══ 3. 阅读 ══
            this.SectionTitle('阅读')
            Column() {
              Row() {
                Column() {
                  Text('阅读位置')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('清除所有漫画的上次阅读页码，最后阅读章节与已读标记保留')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text('清除')
                  .fontSize(13)
                  .fontColor('#FF5A5F')
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .onClick(() => this.onClearReadPositions())

              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })

              Row() {
                Column() {
                  Text('已读记录')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('清除所有漫画的已读标记、最后阅读章节与阅读位置')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text('清除')
                  .fontSize(13)
                  .fontColor('#FF5A5F')
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .onClick(() => this.onClearReadHistory())
            }
            .width('100%')
            .backgroundColor($r('app.color.white_bbk'))
            .borderRadius(12)
            .margin({ top: 8 })

            // ══ 4. 存储与缓存 ══
            this.SectionTitle('存储与缓存')
            Column() {
              Row() {
                Column() {
                  Text('清理临时缓存')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('含原始图快照与导出临时包，不影响已解码的漫画图片')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text(this.cacheText)
                  .fontSize(13)
                  .fontColor($r('app.color.lgy'))
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .onClick(() => this.onClearCache())

              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })

              Row() {
                Column() {
                  Text('图片仓库占用')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('阅读 / 下载 / 导出共用这一份图片')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text(this.librarySizeText)
                  .fontSize(13)
                  .fontColor($r('app.color.lgy'))
                  .margin({ right: 12 })

                Text('清空')
                  .fontSize(13)
                  .fontColor('#FF5A5F')
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .onClick(() => this.onClearLibrary())

              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })

              Row() {
                Column() {
                  Text('阅读缓存保留')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('按整部漫画自动清理，阅读记录保留')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ right: 12 })

                Select(this.readCacheOptions.map((days: number): SelectOption => {
                  return { value: this.daysText(days) } as SelectOption;
                }))
                  .selected(this.readCacheIndex())
                  .value(this.daysText(this.readCacheDays))
                  .font({ size: 13 })
                  .fontColor($r('app.color.gy'))
                  .selectedOptionFontColor($r('app.color.og'))
                  .optionFontColor($r('app.color.fg'))
                  .onSelect((index: number) => {
                    this.setReadCacheDays(this.readCacheOptions[index] ?? 7);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })

              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })

              Row() {
                Column() {
                  Text('已导出内容保留')
                    .fontSize(15)
                    .fontColor($r('app.color.fg'))
                  Text('打包导出后的章节图片保留策略')
                    .fontSize(12)
                    .fontColor($r('app.color.lgy'))
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ right: 12 })

                Select(this.exportedOptions.map((days: number): SelectOption => {
                  return { value: this.daysText(days) } as SelectOption;
                }))
                  .selected(this.exportedIndex())
                  .value(this.daysText(this.effectiveExportedDays()))
                  .font({ size: 13 })
                  .fontColor($r('app.color.gy'))
                  .selectedOptionFontColor($r('app.color.og'))
                  .optionFontColor($r('app.color.fg'))
                  .onSelect((index: number) => {
                    this.setExportedDays(this.exportedOptions[index] ?? 0);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })
            }
            .width('100%')
            .backgroundColor($r('app.color.white_bbk'))
            .borderRadius(12)
            .margin({ top: 8 })

            // ══ 5. 高级 · 内容刷新（低频设置沉底）══
            this.SectionTitle('高级 · 内容刷新')
            Column() {
              Column() {
                Text('产物重建间隔')
                  .fontSize(15)
                  .fontColor($r('app.color.fg'))
                Text('页面每次进入都会联网；这里控制每类本地产物最多多久重建一次')
                  .fontSize(12)
                  .fontColor($r('app.color.lgy'))
                  .margin({ top: 4 })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 16, right: 16, top: 14, bottom: 2 })

              ContentSelectRow({
                title: '漫画字段',
                desc: '标题、作者、简介、统计与章节目录',
                minutes: this.cache?.getContentRefreshMinutesOf(CacheManager.CONTENT_FIELD)
                  ?? CacheManager.defaultContentMinutesOf(CacheManager.CONTENT_FIELD),
                onSelectMinutes: (m: number) => this.setContentMinutes(CacheManager.CONTENT_FIELD, m),
                onCustom: () => this.openRefreshMinutesDialog(CacheManager.CONTENT_FIELD)
              })
              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })
              ContentSelectRow({
                title: '封面',
                desc: '服务器换了封面图才重下；未到期沿用本地旧图',
                minutes: this.cache?.getContentRefreshMinutesOf(CacheManager.CONTENT_COVER)
                  ?? CacheManager.defaultContentMinutesOf(CacheManager.CONTENT_COVER),
                onSelectMinutes: (m: number) => this.setContentMinutes(CacheManager.CONTENT_COVER, m),
                onCustom: () => this.openRefreshMinutesDialog(CacheManager.CONTENT_COVER)
              })
              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })
              ContentSelectRow({
                title: '章节图片',
                desc: '作品换图时重新下载页图；会消耗额外流量',
                minutes: this.cache?.getContentRefreshMinutesOf(CacheManager.CONTENT_IMAGE)
                  ?? CacheManager.defaultContentMinutesOf(CacheManager.CONTENT_IMAGE),
                onSelectMinutes: (m: number) => this.setContentMinutes(CacheManager.CONTENT_IMAGE, m),
                onCustom: () => this.openRefreshMinutesDialog(CacheManager.CONTENT_IMAGE)
              })

              Divider().height(1).color($r('app.color.tgy')).margin({ left: 16 })

              Text('下拉刷新只替换列表成员与顺序，不会重建已有作品的字段与封面；内容项的间隔在下一次联网时生效')
                .fontSize(12)
                .fontColor($r('app.color.lgy'))
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })
            }
            .width('100%')
            .backgroundColor($r('app.color.white_bbk'))
            .borderRadius(12)
            .margin({ top: 8 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.default_bg'))
    }
    .hideTitleBar(true)
    .onShown(() => {
      this.refreshCacheSize();
      this.refreshLibrarySize();
    })
  }

  // ─── 存储与缓存 ───

  private readCacheIndex(): number {
    let idx = this.readCacheOptions.indexOf(this.readCacheDays);
    return idx >= 0 ? idx : 0;
  }

  private setReadCacheDays(days: number): void {
    if (this.readCacheDays === days) return;
    this.cache?.saveReadCacheDays(days);
  }

  /** -1 哨兵（导出后立即删除）由布尔开关表达，其余天数取镜像值 */
  private effectiveExportedDays(): number {
    return this.autoDeleteAfterExport ? this.exportedDeleteNow : this.exportedDays;
  }

  private exportedIndex(): number {
    let idx = this.exportedOptions.indexOf(this.effectiveExportedDays());
    return idx >= 0 ? idx : 0;
  }

  private setExportedDays(days: number): void {
    if (this.effectiveExportedDays() === days) return;
    let deleteNow = days === this.exportedDeleteNow;
    this.cache?.setAutoDeleteAfterExport(deleteNow);
    this.cache?.saveExportedDays(deleteNow ? 0 : days);
  }

  // ─── 高级 · 内容刷新 ───

  private openRefreshMinutesDialog(kind: string): void {
    this.refreshTargetKind = kind;
    this.refreshDialog = new CustomDialogController({
      builder: RefreshMinutesDialog({
        onConfirm: (minutes: number) => this.setContentMinutes(this.refreshTargetKind, minutes)
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.refreshDialog.open();
  }

  private contentMinutes(kind: string): number {
    if (kind === CacheManager.CONTENT_FIELD) return this.contentFieldMinutes;
    if (kind === CacheManager.CONTENT_COVER) return this.contentCoverMinutes;
    return this.contentImageMinutes;
  }

  private setContentMinutes(kind: string, minutes: number): void {
    if (this.contentMinutes(kind) === minutes) return;
    this.cache?.saveContentRefreshMinutesOf(kind, minutes);
  }

  private async refreshLibrarySize(): Promise<void> {
    try {
      let lib = await ComicLibrary.getInstance();
      this.librarySizeText = this.formatSize(await lib.totalSize());
    } catch (e) {
      console.warn('[SettingsPage] calc library size error:', JSON.stringify(e));
      this.librarySizeText = '--';
    }
  }

  private async onClearLibrary(): Promise<void> {
    let ok = await this.confirmDialog('清空图片仓库',
      '将删除全部已缓存/已下载的漫画图片，包括手动下载的内容；下次阅读或下载需重新获取。阅读位置记录不受影响。',
      '清空');
    if (!ok) return;
    try {
      let lib = await ComicLibrary.getInstance();
      let result = await lib.clearAll();
      await this.refreshLibrarySize();
      await this.refreshCacheSize();
      this.getUIContext().getPromptAction().showToast({
        message: `已清空 ${result.removedChapters} 个章节`,
        duration: 2000
      });
    } catch (e) {
      console.error('[SettingsPage] clear library error:', JSON.stringify(e));
      ErrorCenter.toast('清空失败');
    }
  }

  async onClearCache(): Promise<void> {
    let ok = await this.confirmDialog('清理缓存',
      '将清理应用临时文件（含服务器原始图快照、导出压缩临时包），不会删除已解码的漫画图片与下载记录。',
      '清理');
    if (!ok) return;
    try {
      let context = getContext() as common.UIAbilityContext;
      let freed = await this.clearDirChildren(context.cacheDir);
      await AppDatabase.clearAlbumCache();
      await AppDatabase.clearNovelCache();
      // 库里的缓存列已清空，统一内存层同步失效
      MemoryCache.getInstance().clear();
      this.getUIContext().getPromptAction().showToast({
        message: `已清理 ${this.formatSize(freed)}`,
        duration: 2000
      });
      await this.refreshCacheSize();
    } catch (e) {
      console.error('[SettingsPage] clear cache error:', JSON.stringify(e));
      ErrorCenter.toast('清理失败');
    }
  }

  private async onClearReadPositions(): Promise<void> {
    let ok = await this.confirmDialog('清除阅读位置',
      '将清除所有漫画的上次阅读页码；最后阅读的章节与已读标记保留。下次打开漫画会进入上次那一章，从第 1 页开始。',
      '清除');
    if (!ok) return;
    try {
      if (!this.cache) {
        this.cache = await CacheManager.getInstance();
      }
      let removed = this.cache.clearAllReadPositions();
      this.getUIContext().getPromptAction().showToast({
        message: removed > 0 ? `已清除 ${removed} 本漫画的阅读页码` : '没有阅读页码记录',
        duration: 2000
      });
    } catch (e) {
      console.error('[SettingsPage] clear read positions error:', JSON.stringify(e));
      ErrorCenter.toast('清除失败');
    }
  }

  private async onClearReadHistory(): Promise<void> {
    let ok = await this.confirmDialog('清除已读记录',
      '将清除所有漫画的已读标记、最后阅读章节与阅读位置。章节列表不再显示已读，再打开漫画从第一章第 1 页开始。',
      '清除');
    if (!ok) return;
    try {
      if (!this.cache) {
        this.cache = await CacheManager.getInstance();
      }
      let removed = this.cache.clearAllReadHistory();
      this.getUIContext().getPromptAction().showToast({
        message: removed > 0 ? `已清除 ${removed} 本漫画的已读记录` : '没有已读记录',
        duration: 2000
      });
    } catch (e) {
      console.error('[SettingsPage] clear read history error:', JSON.stringify(e));
      ErrorCenter.toast('清除失败');
    }
  }

  private async confirmDialog(title: string, message: string, confirmText: string): Promise<boolean> {
    try {
      let result = await this.getUIContext().getPromptAction().showDialog({
        title: title,
        message: message,
        buttons: [
          { text: '取消', color: '#999999' },
          { text: confirmText, color: '#FF5A5F' }
        ]
      });
      return result.index === 1;
    } catch (err) {
      console.warn('[SettingsPage] dialog dismissed:', JSON.stringify(err));
      return false;
    }
  }

  private async calcDirSize(dirPath: string): Promise<number> {
    let total = 0;
    if (!fileIo.accessSync(dirPath)) {
      return 0;
    }
    let names = await fileIo.listFile(dirPath);
    for (let name of names) {
      let fullPath = `${dirPath}/${name}`;
      let stat = await fileIo.stat(fullPath);
      if (stat.isDirectory()) {
        total += await this.calcDirSize(fullPath);
      } else {
        total += stat.size;
      }
    }
    return total;
  }

  private async clearDirChildren(dirPath: string): Promise<number> {
    let freed = 0;
    if (!fileIo.accessSync(dirPath)) {
      return 0;
    }
    let names = await fileIo.listFile(dirPath);
    for (let name of names) {
      let fullPath = `${dirPath}/${name}`;
      let stat = await fileIo.stat(fullPath);
      if (stat.isDirectory()) {
        freed += await this.calcDirSize(fullPath);
        await fileIo.rmdir(fullPath);
      } else {
        freed += stat.size;
        await fileIo.unlink(fullPath);
      }
    }
    return freed;
  }

  private async refreshCacheSize(): Promise<void> {
    try {
      let context = getContext() as common.UIAbilityContext;
      this.cacheText = this.formatSize(await this.calcDirSize(context.cacheDir));
    } catch (e) {
      console.warn('[SettingsPage] calc cache size error:', JSON.stringify(e));
      this.cacheText = '--';
    }
  }

  private formatSize(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    if (bytes < 1024 * 1024 * 1024) {
      return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
    }
    return `${(bytes / 1024 / 1024 / 1024).toFixed(2)} GB`;
  }

  private daysText(days: number): string {
    if (days === this.exportedDeleteNow) return '立即删除';
    return days === 0 ? '不自动清理' : `${days} 天`;
  }

  private setListScrollMode(enabled: boolean): void {
    if (this.listScrollMode === enabled) {
      return;
    }
    this.cache?.setListScrollMode(enabled);
  }
}

/**
 * 「高级 · 内容刷新」行组件：左文右 Select 右对齐，选「自定义…」直弹输入弹窗
 */
@Component
struct ContentSelectRow {
  title: string = '';
  desc: string = '';
  @Prop minutes: number = CacheManager.DEFAULT_CONTENT_TTL_MINUTES;
  onSelectMinutes: (minutes: number) => void = () => {
  };
  onCustom: () => void = () => {
  };

  private readonly presetValues: number[] =
    [CacheManager.IMMEDIATE_REFRESH_MINUTES, 30, 60, 120, 360, 720, 1440, 0];
  private readonly optionLabels: string[] =
    ['立即刷新', '30 分钟', '1 小时', '2 小时', '6 小时', '12 小时', '24 小时', '不自动', '自定义…'];

  private selectedIndex(): number {
    let idx = this.presetValues.indexOf(this.minutes);
    return idx >= 0 ? idx : this.optionLabels.length - 1;
  }

  private displayText(): string {
    if (this.minutes === CacheManager.IMMEDIATE_REFRESH_MINUTES) {
      return '立即刷新';
    }
    if (this.minutes <= 0) {
      return '不自动';
    }
    return this.minutes % 60 === 0 ? `${this.minutes / 60} 小时` : `${this.minutes} 分钟`;
  }

  build() {
    Row() {
      Column() {
        Text(this.title)
          .fontSize(15)
          .fontColor($r('app.color.fg'))
        Text(this.desc)
          .fontSize(12)
          .fontColor($r('app.color.lgy'))
          .margin({ top: 4 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ right: 12 })

      Select(this.optionLabels.map((label: string): SelectOption => {
        return { value: label } as SelectOption;
      }))
        .selected(this.selectedIndex())
        .value(this.displayText())
        .font({ size: 13 })
        .fontColor($r('app.color.gy'))
        .selectedOptionFontColor($r('app.color.og'))
        .optionFontColor($r('app.color.fg'))
        .onSelect((index: number) => {
          if (index === this.optionLabels.length - 1) {
            this.onCustom();
          } else {
            this.onSelectMinutes(this.presetValues[index]);
          }
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
  }
}

/**
 * 自定义内容项重建间隔（分钟）
 */
@CustomDialog
struct RefreshMinutesDialog {
  controller?: CustomDialogController;
  onConfirm: (minutes: number) => void = () => {
  };
  @State input: string = '';

  aboutToAppear(): void {
    this.input = '';
  }

  private confirm(): void {
    let minutes = parseInt(this.input);
    if (Number.isNaN(minutes) || minutes < 1 || minutes > 1440) {
      this.getUIContext().getPromptAction().showToast({
        message: '请输入 1–1440 之间的分钟数',
        duration: 2000
      });
      return;
    }
    this.controller?.close();
    this.onConfirm(minutes);
  }

  build() {
    Column() {
      Text('自定义刷新间隔')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.fg'))
        .width('100%')

      Text('输入 1–1440 分钟（1 小时 = 60 分钟）；本地数据超过该时长后，进入页面会自动联网刷新')
        .fontSize(12)
        .fontColor($r('app.color.lgy'))
        .width('100%')
        .margin({ top: 6 })

      TextInput({ text: this.input, placeholder: '分钟数，例如 45' })
        .type(InputType.Number)
        .fontSize(15)
        .height(44)
        .backgroundColor($r('app.color.page_alt'))
        .borderRadius(10)
        .margin({ top: 14 })
        .onChange((value: string) => {
          this.input = value;
        })
        .onSubmit(() => this.confirm())

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .fontSize(15)
          .fontColor($r('app.color.gy'))
          .backgroundColor($r('app.color.page_alt'))
          .onClick(() => this.controller?.close())

        Button('确定')
          .layoutWeight(1)
          .height(40)
          .fontSize(15)
          .fontColor($r('app.color.on_og'))
          .backgroundColor($r('app.color.og'))
          .onClick(() => this.confirm())
      }
      .width('100%')
      .margin({ top: 16 })
    }
    .width('84%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .backgroundColor($r('app.color.white_bbk'))
    .borderRadius(20)
    .border(HAIRLINE_BORDER)
    .alignItems(HorizontalAlign.Start)
  }
}

/**
 * 系统路由表入口（router_map.json 的 buildFunction），函数名须与配置完全一致
 */
@Builder
export function SettingsPageBuilder() {
  SettingsPage();
}
