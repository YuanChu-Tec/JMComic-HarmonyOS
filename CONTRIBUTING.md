# 贡献指南（CONTRIBUTING）

感谢愿意参与 JMComic-HarmonyOS 的开发者。本仓库仍在快速演进，**方向一致的 small PR 比大规模改动更容易被接受**
。动手前请先读完这份指南，所有 PR 都必须绑定一个已讨论通过的 Issue，并在其中说明来意。

## 一、我大概率会接受的修改

### 最优先：UI 重新设计

欢迎对界面做视觉、布局与交互层面的重新设计，尤其是下列**已稳定、基本不会再演进**的页面——这些页面的 UI
可以安全重做，不需要担心与后续功能演进冲突：

| 页面    | 源码                                                                                              |
|-------|-------------------------------------------------------------------------------------------------|
| 首页    | `entry/src/main/ets/pages/HomeView.ets`                                                         |
| 分类页   | `entry/src/main/ets/pages/CategoryView.ets`                                                     |
| 漫画详情页 | `entry/src/main/ets/pages/AlbumDetailPage.ets`                                                  |
| 小说列表页 | `entry/src/main/ets/pages/NovelsView.ets`                                                       |
| 小说详情页 | `entry/src/main/ets/pages/NovelDetailPage.ets`                                                  |
| 小说阅读页 | `entry/src/main/ets/pages/NovelReaderPage.ets`                                                  |
| 评论页   | `entry/src/main/ets/pages/AlbumCommentPage.ets`、`entry/src/main/ets/components/CommentItem.ets` |
| 搜索页   | `entry/src/main/ets/pages/SearchPage.ets`                                                       |
| 防失联页  | `entry/src/main/ets/pages/AboutPage.ets`                                                        |

上述页面相关组件（`entry/src/main/ets/components/`）、颜色/字符串资源（`entry/src/main/resources/base/element/`
）的配套调整，只要服务于同一份 UI 设计，同样欢迎。

### 也接受：其它功能与其它页面的改动

功能增强、Bug 修复以及其它页面（含 UI）的改动同样接受，但**着重说明来意**：为什么要改、解决什么问题、与官方客户端行为的对位关系是什么。请先开
Issue 讨论并获得确认，再写 PR。

### 需要谨慎设计的区域

以下页面仍在演进，架构与数据链路会继续变动，**不接受直接按个人审美重做 UI 或顺手重构**；如确有必要，先在 Issue 里对齐设计方向：

- 漫画阅读页 `ImageViewerPage.ets`
- 个人中心 `ProfileView.ets`
- 讨论区 `ForumView.ets`
- 游戏 / 小电影 `GamesPage.ets`、`MoviesPage.ets`
- 分区更多 `SectionMorePage.ets`、登录 / 账号 / 设置 / 下载等次级页
- 网络、存储、加解密与导航等基础层（`network/`、`storage/`、`common/`、`repository/`、`services/`）

### 明确不接受

- 未经 Issue 讨论的大规模重构、架构替换、目录重排
- 未讨论的新功能、凭空扩展的字段/接口/空壳封装
- 第三方依赖的大版本升级、新依赖引入（除非 Issue 中已确认必要性）
- 与 Issue 无关的格式清理、批量重命名、顺手改动
- 没有绑定 Issue、或没有说明来意的 PR

## 二、讨论优先原则

**先开 Issue，再写代码。**

1. 用 Bug report / Feature request 模板提 Issue，写清问题背景、目标页面/模块与验收标准。
2. UI 重新设计请附设计稿、截图或明确的官方对位说明；涉及仍演进页面的改动必须等维护者确认方向。
3. 维护者在 Issue 中确认可接受后，再提交关联该 Issue 的 PR。未讨论或方向不匹配的 PR 会被直接关闭，避免双方白费功夫。

## 三、PR 可接受标准

- **单一聚焦**：一个 PR 只解决一个 Issue、只做一件事；不夹带无关改动。
- **绑定 Issue**：PR 正文必须写明 `关联 Issue: #<编号>`，并有一段「来意」说明。
- **遵循项目约束**：遵守 `README.md`「开发指引」中的 ArkTS 严格语法约束（显式类型、无 `any`/`unknown`、无解构赋值、`@Builder`
  不链式绑定事件等），新页面须按 `router_map.json` + `NavHelper` 规范注册与跳转。
- **验证通过**：本地通过 DevEco 编译或 CodeLinter 检查，附关键验证说明；仓库启用 CI 时须通过 CI。
- **Commit 规范**：使用 Conventional Commits，例如 `feat(home): ...`、`fix(comment): ...`、`style(ui): ...`、`docs: ...`。
- **影响范围透明**：涉及公共接口、路由参数、数据结构或破坏性变更时，必须在 PR 中显式标注。

## 四、标签与「可直接上手」的任务

维护者用以下标签区分任务，贡献者可按标签自行挑选；标签含义与申请方式：

| 标签                          | 含义              | 典型任务                               |
|-----------------------------|-----------------|------------------------------------|
| `good first issue`          | 低风险、小范围、适合首次贡献  | 上述稳定页的局部 UI 调整、文案/资源修正、简单 Bug、测试补充 |
| `help wanted`               | 维护者希望有人接手、但尚未排期 | 明确范围的 UI 重设计、已知问题修复                |
| `contributions welcome`     | 开放接收符合本指南的贡献    | 已确认方向的改进项                          |
| `bug` / `enhancement` + 模块名 | 与领域标签叠加，标明可接受范围 | 如 `enhancement` + `ui/home`        |

`good first issue` 的判定标准：**预期工作量少于 1 天、失败影响低且改动孤立、验收标准和预期效果写清楚**。如果你认为某个 Issue
符合该标准，可在 Issue 中留言申请打标。

## 五、提问与社区交流

使用咨询不适合开 Issue，请前往 Discussions 或 README「反馈」中列出的 Telegram / QQ 群。Issue 区只保留可行动的 Bug 与改动提案；空白
Issue 会自动关闭。
