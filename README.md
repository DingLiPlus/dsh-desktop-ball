# DSH 桌面悬浮球（@dingniuniu/dsh-desktop-ball）

[![NPM](https://img.shields.io/npm/v/@dingniuniu/dsh-desktop-ball)](https://www.npmjs.com/package/@dingniuniu/dsh-desktop-ball)
[![Downloads](https://img.shields.io/npm/dm/@dingniuniu/dsh-desktop-ball)](https://www.npmjs.com/package/@dingniuniu/dsh-desktop-ball)
[![Github](https://img.shields.io/github/stars/DingLiPlus/dsh-desktop-ball?style=flat)](https://github.com/DingLiPlus/dsh-desktop-ball)
[![License](https://img.shields.io/github/license/DingLiPlus/dsh-desktop-ball)](LICENSE)

在 Windows 桌面上显示一枚始终置顶的 iOS 液态玻璃悬浮球，实时聚合 DSH 顶层会话的运行状态；从 **0.2.0** 起，它还是可操作的**通知浮窗**：悬停或单击即可查看并直接操作，不必先固定；图钉图标切换固定，垃圾桶图标一键清零通知，点一条会话就切回 DSH 对应对话。

![深色通知浮窗：蓝底白图钉的已固定状态，以及垃圾桶清零图标](docs/images/reminder-dark.png)

浅色桌面上的冰瓷玻璃主题：

![浅色通知浮窗：通知、运行中任务、图钉与垃圾桶图标](docs/images/reminder-light.png)

> 截图为独立驱动浮窗时采集的界面示意，会话标题为测试数据。界面更新尚未发布到 npm 仓库，详见 [发布新版本](#发布新版本)。

## 悬浮球状态

| 球体状态 | 含义 |
| --- | --- |
| 空闲（烟蓝灰） | 没有顶层会话在运行 |
| 思考中（钴蓝 + 慢转虚线环） | 有会话在等模型输出 |
| 执行工具（钴蓝 + 青绿快转环） | 有会话正在执行工具调用 |
| 子代理工作中（靛蓝环） | 有子代理/workflow 在跑，归入父会话 |
| 等待你处理（琥珀脉冲环） | 有会话在等权限确认、提问回答或其他挂起 |
| 出错（酒红玻璃 + 红环 + 轻抖） | 会话报错，保持到该会话下一次运行开始 |

全局球体优先级：**等待你处理 > 出错 > 运行中 > 空闲**。子代理不单独增加会话数。一键清零只收起通知，不会取消、结束或修改底层会话。

## 交互

### 球与通知浮窗

- **悬停即用**：指针停在球上约 250 ms 后展示浮窗；不用固定也能直接悬停行、滚动、点会话行、点清零图标或图钉。离开球和浮窗约 200 ms 后收起。
- **单击打开**：避开系统双击判定时间后打开并固定列表；直接单击关闭已固定的浮窗；按 `Esc` 也可收起。
- **图钉图标**：右上角描边图钉表示未固定。点击后变为**蓝底白图钉**，移开指针也保持展开；再点蓝色图钉取消固定，恢复打开前的模式，若原来是自动通知则继续剩余倒计时。
- **垃圾桶图标（一键清零）**：通知数大于 0 时显示在“通知”计数右侧。点击一次清除全部等待、出错、已完成通知并收起该图标；列表只保留运行中的任务，标题、副文案和计数同步更新。不结束任务；之后新的等待或失败仍会再次通知。
- **双击唤回**：不展开列表，直接恢复并置前 DSH 窗口（包括被隐藏到托盘/桌面的主窗口），保持当前会话不变。
- **拖动**：按住球拖动超过阈值才移动，松手保存位置；重启或重新加载后恢复，越界会夹回可见屏幕。
- **右键菜单**：`暂停通知 / 继续通知`（仅本次运行，暂停期间新通知不补弹）、`重置位置`、`本次运行中隐藏`。
- **自动通知**：新通知出现时，若通知浮窗已开启、未暂停、桌面未锁定且 DSH 不在前台，会自动展开，并在底部显示关闭倒计时。默认 **10 秒**后收起；可在 5 / 10 / 20 / 30 秒或“不自动收起”之间选择。指针停在球或浮窗上、键盘焦点在列表内、菜单展开、正在打开会话、滚动列表时暂停计时并显示剩余秒数；超时只收起，不视为已处理，通知仍在列表中。
- **锁屏保护**：检测到工作站锁定时收起并隐藏浮窗，也不会自动弹出；解锁后重建首次快照基线，不补弹锁屏期间的通知。

### 浮窗里显示什么

浮窗宽约 352 DIP、圆角 28 DIP，按浮窗所在区域的明暗自动选择**夜蓝深色**或**冰瓷浅色**主题。结构从上到下：

1. 状态点、实时标题（等待你处理 / 有任务出错 / 正在运行 / 任务完成 / 空闲）和右侧图钉按钮；下方一行通用活动文案与相对时间，取自当前可见列表中最近的活动。清零后不会残留已清除的“等待”副文案。
2. 两个大数字：**运行中**的会话数、**通知**数；有通知时“通知”右侧显示垃圾桶清零图标。
3. 细分隔线。
4. 会话行：通知行在前（等待、出错、已完成），运行中行在后；每组内较新的活动优先。每行显示状态胶囊、单行省略标题、状态标签、相对时间和打开箭头。最多显示 **6 行**，超出可滚动或用键盘聚焦。错误原文、提示词、工具参数和模型回答从不进入面板。
5. 底部提示：点击会话打开、图钉说明、滚轮查看其余项；自动通知时显示“将在 N 秒后收起”或“计时已暂停 · 剩余 N 秒”；正在打开或失败时显示对应兜底说明。

图标使用 Windows 自带的 `Segoe MDL2 Assets`：图钉 `U+E840`、垃圾桶 `U+E74D`，均为纯图标按钮，带中文悬停提示和无障碍名称。**文字按钮已移除**；状态不靠文字堆叠，固定态以蓝底高亮区分。

计数与通知规则：

- **运行中**：状态为运行且当前没有通知的顶层会话。
- **等待**：`approval/request`（等待确认）、`user-questions/request`（等待回答）或通用挂起；子代理发起的等待归到父会话。请求结束后解除。
- **出错**：观察到 `agent/error` 或失败原因的 `turn/end`；保持到该会话下一次运行开始。
- **已完成**：只有显式成功原因的 `turn/end` 才生成“已完成”通知；取消、中断、达到 token 上限等不算完成。下一次运行开始会清掉旧完成状态，打开该会话并收到成功回执只清除“已完成”未读，不清等待或出错。
- **清零**：保留底层状态，只屏蔽当前这批通知。全部清零后只显示运行中行；之后出现新的等待/失败（包括同一会话新一轮请求或失败）会重新通知。多等待请求中，新等待到来会重新提示，旧的结束不会误清掉新通知。
- 仅跟踪插件运行期间观察到的活跃顶层会话；不会把 DSH 的全部历史会话读成待办。

### 点击一条会话

点击任意未固定或已固定浮窗里的会话行（或键盘聚焦后按 `Enter` / `Space`）：

1. 浮窗把 `{requestId, sessionId}` 经自己的 stdin/stdout 私有管道交给 Host；只接受当前仍在列表里的会话，同一会话同时只允许一个在途请求。
2. Host 通过已有、需要 DSH 鉴权的同源路由把 `activate` 命令交给 Client 半边；Client 调用 DSH 自带的 `uiWorkspace.openSession(sessionId)` 切换并显示那条对话，不写入提示词、不重发消息、不新建会话。
3. Client 回传回执；成功后浮窗收起并恢复/置前 DSH。Host 等待超过 3.5 秒、Client 报错或目标不可用，浮窗保留并显示打开失败，可重试。

## 工作原理

```text
DSH Host 进程
  └─ @dingniuniu/dsh-desktop-ball / host.js
       ├─ status.js 纯函数聚合器：状态、标题元数据、完成/错误/等待通知、清零静音
       ├─ 订阅 Cordis 事件 + ctx.agents.list() 初始化
       ├─ bridge.js：在已有 DSH webServer 上注册需鉴权的内部路由
       │    GET  /__dsh/desktop-ball/commands   （最长挂起 15 秒）
       │    POST /__dsh/desktop-ball/ack
       ├─ 私有 stdin JSON 行（config / state，含本机会话标题与可见行）
       │    → PowerShell 5.1 + WPF overlay.ps1
       └─ 私有 stdout JSON 行（ready / hidden / duplicate / activate-session / clear-notifications）
DSH Web/Desktop Renderer
  └─ client.js（plugin Client 半边）
       ├─ 插件详情页配置表单（plugins.row.config）
       └─ 同源、带凭据的长轮询 → uiWorkspace.openSession(sessionId) → 回执
```

- **只有一个进程内的 WPF 浮窗**：透明无边框置顶层，不抢焦点、不进 Alt-Tab；命名互斥量 `Local\DshDesktopBallOverlay` 保证单实例。浮窗崩溃时 Host 在 60 秒内最多重启 3 次。禁用/卸载插件或退出 DSH 时关闭 stdin，浮窗自行退出。
- **玻璃视觉**：球体是带 alpha 的径向渐变，叠加左上柔光、高光点、两段弧光、内缘微光、底部焦散和高光描边；球心是透明背景的蓝色鲸鱼渐变矢量标志，无白色底板。通知浮窗沿用同一套壳层/阅读层、细描边、柔光状态珠和悬停胶囊。
- **整卡透明度同步**：`opacity` 同时作用于悬浮球和**整张通知浮窗**（外壳、文字和行）。静置时保持配置值；指针移到球或浮窗上、键盘或菜单交互时恢复实心，所以低不透明度下也能移入看清。WPF 做不到真实背景模糊/折射，液态玻璃为视觉近似。
- **隐私边界**：会话 ID、标题和相对时间等面板数据只存在于 Host 内存、私有 JSON 管道和 WPF 进程内存；不写会话日志、状态文件、诊断日志或网络。Host/浮窗日志只有生命周期、通用状态与错误类别。跨进程桥只传 `sessionId`、随机 `requestId` 和结果，不传标题、提示词、命令、回答或错误正文。清零命令也只是一条无载荷的 `clear-notifications`。路由复用 DSH 原有鉴权，不新开端口、不需要新凭据。
- **本机文件**：`~/.dsh/desktop-ball/state.json` 只保存球的位置与尺寸；`overlay.log`、`host.log` 只含通用诊断信息。渲染进程只轮询本机 DSH 已有地址。

## 配置

在 **插件 → 已安装 → DSH 桌面悬浮球 → 配置**（详情页）里修改，点保存后立即生效，无需重载插件，也不丢当前状态。

| 字段 | 控件 | 默认值 | 说明 |
| --- | --- | --- | --- |
| 悬浮球直径 `size` | 滑杆 48–96（步进 1） | 50 DIP | 球体大小 |
| 不透明度 `opacity` | 滑杆 30%–100%（步进 5%） | 60% | 同步控制球体与整张通知浮窗；指针移入后恢复实心 |
| 悬停气泡 `showBubble` | 开关 | 开 | 是否在悬停约 250 ms 后显示浮窗；关闭后仍可单击打开、双击唤回与右键 |
| 通知浮窗 `reminderEnabled` | 开关 | 开 | DSH 不在前台时是否自动展开新通知；关闭后仍可悬停或单击查看、点击图钉固定与打开会话 |
| 等待确认 / 回答 `notifyWaiting` | 开关 | 开 | 是否把等待类状态计入通知并自动浮出 |
| 任务出错 `notifyError` | 开关 | 开 | 是否把出错计入通知并自动浮出 |
| 任务完成 `notifyCompleted` | 开关 | 开 | 是否在成功完成一轮时发出通知并自动浮出 |
| 自动收起 `reminderDuration` | 下拉 | 10 秒 | 可选 5 / 10 / 20 / 30 秒；`0` 表示永不自动收起 |

这些字段全部是 volatile 配置：Host 导出 schemastery 兼容的 `Config`（每个描述符节点都带 `toJSON()`）；保存时 Host 收到 `loader/volatile-update` 后把新配置与当前快照推给正在运行的浮窗。配置字段名 `reminderEnabled` 等保持不变以兼容既有配置，界面统一称“通知”。也可用 YAML 配置：

```yaml
- id: dsh-desktop-ball
  config:
    size: 50
    opacity: 0.6
    showBubble: true
    reminderEnabled: true
    notifyWaiting: true
    notifyError: true
    notifyCompleted: true
    reminderDuration: 10   # 5 / 10 / 20 / 30 秒；0 = 不自动收起
```

> profile patch 对同一行整体替换 `config`；覆盖时请写全想保留的键（缺省会回落默认值）。

## 安装 / 卸载

- npm 安装（推荐）：在 DSH 桌面版自带的命令行环境执行 `dsh plugin --profile desktop add @dingniuniu/dsh-desktop-ball`，安装后到 **插件** 页启用并配置。安装前建议退出正在运行的 DSH Desktop，避免包管理器与当前进程同时改写 profile。
- 本地开发：DSH → 插件 → 添加本地插件选择本目录，或 `plugin_manager install_bundle` 传入本目录绝对路径；本地目录以链接方式安装时源码修改直接生效。
- `engines.dsh: ^0.3.0-rc.2`，按本机 DSH Desktop 0.3.0-rc.2 的 Cordis 事件、webServer 与 Client 服务实现；升级 DSH 大版本前应复核契约。
- 卸载：`dsh plugin --profile desktop remove @dingniuniu/dsh-desktop-ball`，或在插件管理界面移除；可选删除 `~/.dsh/desktop-ball` 下的位置与日志。

## 发布新版本

GitHub Release 是唯一发布入口。**发布前必须得到维护者明确批准；未经批准不得提升版本号、打标签、推送发布提交或执行发布。** 创建与 `package.json` 版本一致且带 `v` 前缀的标签后，[Actions 工作流](.github/workflows/release.yml) 自动测试并同步 npm；正式版发到 `latest`，预发布版发到 `next`。完整步骤、令牌权限与轮换见 [RELEASING.md](RELEASING.md)。

## 项目文件

```text
host.js                 Host 插件：事件接入、volatile 配置、清零处理、激活编排、浮窗生命周期
status.js               纯函数状态机与面板行/通知构建（不写盘、不联网）
bridge.js               同源鉴权长轮询命令队列与回执路由
client.js               Client 半边：插件详情页配置表单 + 会话打开轮询
overlay.ps1             PowerShell + WPF 玻璃球与通知浮窗（保持 ASCII）
ui/zh.json              浮窗中文文案、倒计时与图标提示
logo.svg, icon.svg      透明蓝鲸矢量标志与插件图标
locale/zh.json, en.json 插件管理元数据
docs/images/            README 与详情页用真实界面截图
cordis.patch.yml        默认配置
test/status.test.mjs    状态机、通知过滤/排序/清零、隐私边界单测
test/bridge.test.mjs    路由、长轮询、回执校验、越界载荷、清理单测
tools/                  手动驱动、截图与指针测试辅助（不进入 npm 包）
```

## 测试与验证

- `npm test`：**30 项全部通过**（21 项状态/面板模型 + 3 项 Host 等待事件监听 + 6 项桥接队列/路由/回执）。覆盖显式成功 reason 才完成、失败 reason、等待种类、volatile/旧快照兼容、通知类型过滤与排序、清零后仅保留运行中且底层状态不变、新等待/失败重新通知、被应答方认领的 waterfall 仍能观测到等待并在结束后清除、鉴权路由注册/释放、长轮询唤醒、连接关闭、405/400/413、回执字段归一与载荷上限。
- **真实 DSH Desktop 0.3.0-rc.2**：Host 启用后日志 `plugin mounted`、`session bridge registered`、`overlay ready`；真实运行中会话的标题与“思考中 / 执行工具”状态实时显示。点击真实浮窗里的运行中会话行，Host 记录 `activation acknowledged by client`，浮窗收起并置前 DSH，前台窗口标题切换到目标会话；双击唤回已被真机验证可从隐藏主窗口恢复。全程没有发送消息或修改会话。
- **独立驱动浮窗**：核对夜蓝/冰瓷双主题、各状态颜色与数字、整卡 60% 半透明与指针移入实心、自动通知底部倒计时、悬停球/浮窗暂停并恢复计时、自动通知与悬停预览都无需固定即可点击、描边图钉→蓝底白图钉固定→再点恢复自动模式且剩余倒计时继续、垃圾桶清零后仅剩运行中行且标题/副文案/计数同步、`0 通知` 时清零图标隐藏、行悬停胶囊与溢出滚动等。WPF 日志验证：`panel shown mode=auto` → `hover enter` → `pin control: pin panel` → `pin control: unpin panel -> auto` → `clear notifications requested` → `auto panel timed out`。
- **前台点击回归**：真实 DSH 已在前台且当前打开的正是目标会话时，分别点击真实浮窗的悬停预览行和单击固定后的当前会话行，Host 均收到 `activation acknowledged by client`，浮窗收起后 DSH 保持前台、可见、未最小化，最大化状态不变。原因是此前 `ActivateWindow` 无条件对已可见的最大化 Electron 主窗调用 `ShowWindow(SW_SHOW)`，会让它从桌面隐藏；现在已在前台且可见、未最小化时直接返回，只有最小化或隐藏时才 `SW_RESTORE` 恢复。
- **真实提问等待态**：在真实 DSH 会话中发出 `ask_user_question` 确认弹窗，浮窗日志先 `tone -> tool`（外层工具仍在执行），随即 `tone -> waiting` 并保持到用户回答；期间悬停预览列出等待回答通知，回答后恢复为工具收尾/思考中。此前 `approval/request`、`user-questions/request` 的监听追加在 DSH 内置 Client 转发器之后，而该 waterfall 被转发器认领后不会调用 `next()`，导致监听器永不执行、球停留在“执行工具”；现在两个只读透传监听均以 `{ global: true, prepend: true }` 注册在自己的作用域外层。
- 已知验证边界：真实 DSH 会话没有人工制造系统锁屏、模型报错或独立权限确认框来点按；这些分支由纯函数单测、独立驱动界面和代码路径覆盖。右键暂停菜单、锁屏与打开失败提示沿用旧版验证；独立驱动的清零点按不能替代真实 Host 的底层注入测试，但真实 Host 的 `clearReminders` 规则有单测覆盖。尚未在所有多显示器/混合 DPI 组合测试。

## 已知限制

- 仅支持 Windows（依赖系统自带 Windows PowerShell 5.1 + WPF）；其他平台 Host 记录警告并静默。
- “出错”保持到该会话下一次运行开始或 DSH 重启；锁屏之外的会议、共享屏幕、全屏演示不会被自动识别，需要时可右键暂停通知或关闭自动通知总开关。
- 只有插件运行时观察到的事件才进入列表和通知；不会补扫插件启动前的历史完成或错误。
- 浮窗中文文案与 Host 状态词当前为简体中文（`ui/zh.json` 与 `status.js` 标签）；客户端配置页提供中文/英文。
- 通知主题按展开前浮窗背后区域的平均亮度二选一；壁纸或窗口内容在浮窗保持打开时剧烈变化，不会实时重新采样。
- WPF 只能近似液态玻璃的高光、焦散与透明层，不做真实背景模糊/折射；极低不透明度下整卡更透，这是与球体同步的结果。

## 开源许可

本项目采用 [MIT License](LICENSE) 开源，欢迎提交 Issue 与 Pull Request。
