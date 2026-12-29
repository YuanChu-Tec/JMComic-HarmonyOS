import { FavoriteFolderItem } from '../models/dto/ApiDto';
import { HAIRLINE_BORDER } from '../utils/UiEffects';

/**
 * 官方收藏夹选择弹窗（模块 35685，小说页以 type="move" 打开）：
 * 标题「请选择收藏文件夹」+ 文件夹下拉（默认显示「选择文件夹」）+ 确认按钮；
 * 点击遮罩不关闭，仅右上角关闭或确认后关闭。
 */
@CustomDialog
export struct FolderSelectDialog {
  controller?: CustomDialogController;
  folders: FavoriteFolderItem[] = [];
  @State selectedFolderId: string = '';
  @State selectedFolderName: string = '';

  onConfirm: (folderId: string, folderName: string) => void = () => {
  };

  build() {
    Column() {
      Row() {
        Text($r('app.string.member_Select_favorite_folder'))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.fg'))
          .textAlign(TextAlign.Center)
          .layoutWeight(1)

        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(18)
            .fontColor([$r('app.color.gy')])
        }
        .width(28)
        .height(28)
        .onClick(() => this.controller?.close())
      }
      .width('100%')

      // 文件夹下拉：未选时显示 member.select_folder，选中后显示文件夹名
      Row() {
        Text(this.selectedFolderName.length > 0
          ? this.selectedFolderName : $r('app.string.member_select_folder'))
          .fontSize(16)
          .fontColor(this.selectedFolderName.length > 0
            ? $r('app.color.fg') : '#AAAAAA')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(22)
          .fontColor([$r('app.color.og')])
      }
      .width('100%')
      .padding({ top: 14, bottom: 10 })
      .bindMenu(this.folderMenuItems(), {
        placement: Placement.BottomLeft
      })

      Button($r('app.string.member_confirm'))
        .width('80%')
        .height(40)
        .fontSize(15)
        .fontColor($r('app.color.on_og'))
        .backgroundColor($r('app.color.og'))
        .border({ width: 2, color: $r('app.color.og') })
        .borderRadius(6)
        .margin({ top: 18, bottom: 4 })
        .onClick(() => {
          let id: string = this.selectedFolderId;
          let name: string = this.selectedFolderName;
          this.controller?.close();
          this.onConfirm(id, name);
        })
    }
    .width('90%')
    .constraintSize({ maxWidth: 380 })
    .padding(20)
    .backgroundColor($r('app.color.white_bbk'))
    .borderRadius(16)
    .border(HAIRLINE_BORDER)
    .alignItems(HorizontalAlign.Center)
  }

  private folderMenuItems(): MenuElement[] {
    let items: MenuElement[] = [];
    for (let folder of this.folders) {
      let fid: string = folder.FID;
      let name: string = folder.name;
      items.push({
        value: name,
        action: () => {
          this.selectedFolderId = fid;
          this.selectedFolderName = name;
        }
      } as MenuElement);
    }
    return items;
  }
}
