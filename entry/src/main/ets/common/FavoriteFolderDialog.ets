import { curves } from '@kit.ArkUI';
import { ApiService } from '../network/ApiService';
import { CacheManager } from './CacheManager';
import { FavoriteFolderItem } from '../models/dto/ApiDto';
import { FavoriteFolderType } from '../models/Album';
import { HAIRLINE_BORDER } from './UiEffects';

/**
 * 归一化服务端返回的收藏夹列表：
 * - 统一 FID/name 为去除首尾空白的字符串
 * - 过滤空项及 FID === '0'（避免与内置「默认收藏夹」重复）
 * - 按 FID 去重
 */
export function normalizeFavoriteFolders(raw?: FavoriteFolderItem[]): FavoriteFolderItem[] {
  if (!raw || raw.length === 0) return [];
  let seen = new Set<string>();
  let result: FavoriteFolderItem[] = [];
  for (let item of raw) {
    let fid = String(item.FID ?? '').trim();
    let name = String(item.name ?? '').trim();
    if (!fid || fid === '0' || !name || seen.has(fid)) {
      continue;
    }
    seen.add(fid);
    result.push({ FID: fid, name: name } as FavoriteFolderItem);
  }
  return result;
}

/**
 * 获取当前账号最新的收藏夹清单：
 * 优先请求云端 /favorite?page=1&folder_id=0 并回写本地缓存；
 * 网络异常或非 200 时回退读取本地缓存。
 */
export async function loadLatestFavoriteFolders(
  apiService: ApiService,
  cache: CacheManager
): Promise<FavoriteFolderItem[]> {
  let username = apiService.getUserSession().username;
  try {
    let resp = await apiService.getFavorites(1, '0');
    if (resp.code === 200 && resp.data) {
      let folders = normalizeFavoriteFolders(resp.data.folder_list);
      if (username) {
        cache.saveFavoriteFolders(username, folders);
      }
      return folders;
    }
  } catch (err) {
    console.warn('[FavoriteFolderDialog] loadLatestFavoriteFolders failed:', JSON.stringify(err));
  }
  return username ? normalizeFavoriteFolders(cache.loadFavoriteFolders(username)) : [];
}

/**
 * 收藏夹选择弹窗（Alert 居中卡片风格，两侧留白，内含 Select 下拉选择与原地新建文件夹）
 *
 * 注意：NavDestination 子页严禁在成员初始化器中 new CustomDialogController，
 * 必须在点击事件回调中动态创建并调用 .open()。
 */
@CustomDialog
export struct FavoriteFolderDialog {
  controller?: CustomDialogController;
  folders: FavoriteFolderItem[] = [];
  mode: 'collect' | 'move' = 'collect';
  alreadyFavorited: boolean = false;
  onConfirm: (folderId: string, folderName: string) => void = () => {
  };
  onRemoveFavorite?: () => void;
  onFoldersChanged?: (folders: FavoriteFolderItem[]) => void;

  @State selectedIndex: number = 0;
  @State optionLabels: string[] = ['默认收藏夹'];
  @State showCreateInput: boolean = false;
  @State newFolderName: string = '';
  @State creatingFolder: boolean = false;
  private optionFids: string[] = ['0'];

  aboutToAppear(): void {
    this.rebuildOptions(normalizeFavoriteFolders(this.folders), '0');
  }

  private rebuildOptions(normalized: FavoriteFolderItem[], selectFid: string): void {
    let fids: string[] = ['0'];
    let labels: string[] = ['默认收藏夹'];
    for (let f of normalized) {
      fids.push(f.FID);
      labels.push(f.name);
    }
    this.optionFids = fids;
    this.optionLabels = labels;
    let idx = fids.indexOf(selectFid);
    this.selectedIndex = idx >= 0 ? idx : 0;
  }

  private currentLabel(): string {
    return this.optionLabels[this.selectedIndex] ?? '默认收藏夹';
  }

  private showToast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2000 });
  }

  private async onCreateFolder(): Promise<void> {
    if (this.creatingFolder) return;
    let name = this.newFolderName.trim();
    if (!name) {
      this.showToast('请输入文件夹名称');
      return;
    }
    if (name === '默认收藏夹' || this.optionLabels.indexOf(name) >= 0) {
      this.showToast('该文件夹名称已存在');
      return;
    }
    this.creatingFolder = true;
    try {
      let apiService = ApiService.getInstance();
      let res = await apiService.manageFavoriteFolder(FavoriteFolderType.ADD, '', name);
      if (res.status && res.status !== 'ok') {
        this.showToast(res.msg || '创建文件夹失败');
        return;
      }
      let cache = await CacheManager.getInstance();
      let latest = await loadLatestFavoriteFolders(apiService, cache);
      let created = latest.find((f: FavoriteFolderItem) => f.name === name);
      this.rebuildOptions(latest, created ? created.FID : '0');
      this.onFoldersChanged?.(latest);
      this.newFolderName = '';
      this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
        this.showCreateInput = false;
      });
      this.showToast('已创建收藏夹');
    } catch (err) {
      console.warn('[FavoriteFolderDialog] create folder error:', JSON.stringify(err));
      this.showToast('创建文件夹失败，请重试');
    } finally {
      this.creatingFolder = false;
    }
  }

  private dialogTitle(): string {
    if (this.mode === 'move') return '移动到收藏夹';
    return this.alreadyFavorited ? '管理收藏夹' : '选择收藏夹';
  }

  private dialogDesc(): string {
    if (this.mode === 'move') return '选择要将选中漫画移动到的目标收藏夹';
    return this.alreadyFavorited ? '可将漫画移动到其他收藏夹，或取消收藏' : '选择要将当前漫画收藏到的文件夹';
  }

  build() {
    Column() {
      Text(this.dialogTitle())
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .width('100%')

      Text(this.dialogDesc())
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .margin({ top: 6 })

      Select(this.optionLabels.map((label: string): SelectOption => {
        return { value: label } as SelectOption;
      }))
        .selected(this.selectedIndex)
        .value(this.currentLabel())
        .width('100%')
        .height(42)
        .borderRadius(10)
        .backgroundColor($r('app.color.bg_secondary'))
        .margin({ top: 14 })
        .fontColor($r('app.color.text_primary'))
        .selectedOptionFontColor($r('app.color.brand'))
        .optionFontColor($r('app.color.text_primary'))
        .onSelect((index: number) => {
          this.selectedIndex = index;
        })

      // 原地新建文件夹入口 / 展开输入区
      if (!this.showCreateInput) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(14)
            .fontColor([$r('app.color.brand')])
          Text('新建文件夹')
            .fontSize(13)
            .fontColor($r('app.color.brand'))
        }
        .padding({ top: 10, bottom: 2 })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseOut }))
        .onClick(() => {
          this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
            this.showCreateInput = true;
          });
        })
      } else {
        Column({ space: 8 }) {
          TextInput({ text: this.newFolderName, placeholder: '输入新文件夹名称（最多20字）' })
            .maxLength(20)
            .fontSize(14)
            .height(38)
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(8)
            .onChange((val: string) => {
              this.newFolderName = val;
            })

          Row({ space: 8 }) {
            Button('取消')
              .layoutWeight(1)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .backgroundColor($r('app.color.bg_card'))
              .onClick(() => {
                this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
                  this.showCreateInput = false;
                });
                this.newFolderName = '';
              })

            Button(this.creatingFolder ? '创建中...' : '创建')
              .layoutWeight(1)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.text_on_accent'))
              .backgroundColor($r('app.color.brand'))
              .enabled(!this.creatingFolder)
              .onClick(() => this.onCreateFolder())
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor($r('app.color.bg_secondary'))
        .borderRadius(10)
        .margin({ top: 10 })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 }))
          .animation({ duration: 250, curve: Curve.EaseOut }))
      }

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .fontSize(15)
          .fontColor($r('app.color.text_secondary'))
          .backgroundColor($r('app.color.bg_secondary'))
          .onClick(() => this.controller?.close())

        Button(this.mode === 'collect' && this.alreadyFavorited ? '移动到此夹' : '确定')
          .layoutWeight(1)
          .height(40)
          .fontSize(15)
          .fontColor($r('app.color.text_on_accent'))
          .backgroundColor($r('app.color.brand'))
          .onClick(() => {
            let fid = this.optionFids[this.selectedIndex] ?? '0';
            let label = this.currentLabel();
            this.controller?.close();
            this.onConfirm(fid, label);
          })
      }
      .width('100%')
      .margin({ top: 16 })

      if (this.mode === 'collect' && this.alreadyFavorited) {
        Button('取消收藏')
          .width('100%')
          .height(38)
          .fontSize(14)
          .fontColor('#FF5A5F')
          .backgroundColor($r('app.color.brand_bg'))
          .margin({ top: 10 })
          .onClick(() => {
            this.controller?.close();
            this.onRemoveFavorite?.();
          })
      }
    }
    .width('84%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(20)
    .border(HAIRLINE_BORDER)
    .alignItems(HorizontalAlign.Start)
  }
}

/**
 * 收藏夹管理弹窗（个人中心「文件夹」按钮触发）：
 * 支持新建、重命名、删除自定义收藏夹。
 */
@CustomDialog
export struct FavoriteFolderManageDialog {
  controller?: CustomDialogController;
  folders: FavoriteFolderItem[] = [];
  onFoldersChanged: (folders: FavoriteFolderItem[]) => void = () => {
  };

  @State folderList: FavoriteFolderItem[] = [];
  @State newName: string = '';
  @State editingFid: string = '';
  @State editingName: string = '';
  @State busy: boolean = false;

  aboutToAppear(): void {
    this.folderList = normalizeFavoriteFolders(this.folders);
  }

  private showToast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2000 });
  }

  private async refreshFromCloud(): Promise<void> {
    let apiService = ApiService.getInstance();
    let cache = await CacheManager.getInstance();
    let latest = await loadLatestFavoriteFolders(apiService, cache);
    this.folderList = latest;
    this.onFoldersChanged(latest);
  }

  private async onAdd(): Promise<void> {
    if (this.busy) return;
    let name = this.newName.trim();
    if (!name) {
      this.showToast('请输入文件夹名称');
      return;
    }
    if (name === '默认收藏夹' || this.folderList.some((f: FavoriteFolderItem) => f.name === name)) {
      this.showToast('该文件夹名称已存在');
      return;
    }
    this.busy = true;
    try {
      let res = await ApiService.getInstance().manageFavoriteFolder(FavoriteFolderType.ADD, '', name);
      if (res.status && res.status !== 'ok') {
        this.showToast(res.msg || '创建失败');
        return;
      }
      this.newName = '';
      await this.refreshFromCloud();
      this.showToast('已新建收藏夹');
    } catch (err) {
      console.warn('[FavoriteFolderManageDialog] add error:', JSON.stringify(err));
      this.showToast('新建失败，请重试');
    } finally {
      this.busy = false;
    }
  }

  private async onSaveRename(fid: string): Promise<void> {
    if (this.busy) return;
    let name = this.editingName.trim();
    if (!name) {
      this.showToast('名称不能为空');
      return;
    }
    this.busy = true;
    try {
      let res = await ApiService.getInstance().manageFavoriteFolder(FavoriteFolderType.EDIT, fid, name);
      if (res.status && res.status !== 'ok') {
        this.showToast(res.msg || '重命名失败');
        return;
      }
      this.editingFid = '';
      this.editingName = '';
      await this.refreshFromCloud();
      this.showToast('已重命名');
    } catch (err) {
      console.warn('[FavoriteFolderManageDialog] rename error:', JSON.stringify(err));
      this.showToast('重命名失败，请重试');
    } finally {
      this.busy = false;
    }
  }

  private async onDelete(folder: FavoriteFolderItem): Promise<void> {
    if (this.busy) return;
    try {
      let dlg = await this.getUIContext().getPromptAction().showDialog({
        title: '删除收藏夹',
        message: `确定删除「${folder.name}」吗？`,
        buttons: [
          { text: '取消', color: '#999999' },
          { text: '删除', color: '#FF5A5F' }
        ]
      });
      if (dlg.index !== 1) return;
    } catch {
      return;
    }
    this.busy = true;
    try {
      let res = await ApiService.getInstance().manageFavoriteFolder(FavoriteFolderType.DELETE, folder.FID);
      if (res.status && res.status !== 'ok') {
        this.showToast(res.msg || '删除失败');
        return;
      }
      await this.refreshFromCloud();
      this.showToast('已删除收藏夹');
    } catch (err) {
      console.warn('[FavoriteFolderManageDialog] delete error:', JSON.stringify(err));
      this.showToast('删除失败，请重试');
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column() {
      Row() {
        Text('管理收藏夹')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)

        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(18)
            .fontColor([$r('app.color.text_secondary')])
        }
        .width(32)
        .height(32)
        .borderRadius(16)
        .onClick(() => this.controller?.close())
      }
      .width('100%')

      Row({ space: 8 }) {
        TextInput({ text: this.newName, placeholder: '新建收藏夹名称...' })
          .maxLength(20)
          .fontSize(14)
          .height(38)
          .layoutWeight(1)
          .backgroundColor($r('app.color.bg_secondary'))
          .borderRadius(8)
          .onChange((v: string) => {
            this.newName = v;
          })

        Button('新建')
          .height(38)
          .fontSize(14)
          .fontColor($r('app.color.text_on_accent'))
          .backgroundColor($r('app.color.brand'))
          .enabled(!this.busy)
          .onClick(() => this.onAdd())
      }
      .width('100%')
      .margin({ top: 14 })

      if (this.folderList.length === 0) {
        Text('暂无自定义收藏夹')
          .fontSize(13)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 24, bottom: 20 })
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.folderList, (folder: FavoriteFolderItem) => {
              if (this.editingFid === folder.FID) {
                Row({ space: 6 }) {
                  TextInput({ text: this.editingName })
                    .maxLength(20)
                    .fontSize(14)
                    .height(36)
                    .layoutWeight(1)
                    .backgroundColor($r('app.color.bg_card'))
                    .borderRadius(8)
                    .onChange((v: string) => {
                      this.editingName = v;
                    })

                  Text('保存')
                    .fontSize(13)
                    .fontColor($r('app.color.brand'))
                    .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                    .onClick(() => this.onSaveRename(folder.FID))

                  Text('取消')
                    .fontSize(13)
                    .fontColor($r('app.color.text_tertiary'))
                    .padding({ left: 4, right: 4, top: 6, bottom: 6 })
                    .onClick(() => {
                      this.editingFid = '';
                      this.editingName = '';
                    })
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor($r('app.color.bg_secondary'))
                .borderRadius(10)
              } else {
                Row() {
                  Text(folder.name)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)

                  Text('重命名')
                    .fontSize(13)
                    .fontColor($r('app.color.brand'))
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.editingFid = folder.FID;
                      this.editingName = folder.name;
                    })

                  Text('删除')
                    .fontSize(13)
                    .fontColor('#FF5A5F')
                    .padding({ left: 8, right: 4, top: 4, bottom: 4 })
                    .onClick(() => this.onDelete(folder))
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .backgroundColor($r('app.color.bg_secondary'))
                .borderRadius(10)
              }
            }, (folder: FavoriteFolderItem) => `${folder.FID}|${folder.name}|${this.editingFid === folder.FID ? 1 : 0}`)
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 260 })
        .scrollBar(BarState.Off)
        .margin({ top: 14 })
      }
    }
    .width('84%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(20)
    .border(HAIRLINE_BORDER)
    .alignItems(HorizontalAlign.Start)
  }
}
