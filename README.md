# DSH 桌面悬浮球（@dingniuniu/dsh-desktop-ball）

[![NPM](https://img.shields.io/npm/v/@dingniuniu/dsh-desktop-ball)](https://www.npmjs.com/package/@dingniuniu/dsh-desktop-ball)
[![Downloads](https://img.shields.io/npm/dm/@dingniuniu/dsh-desktop-ball)](https://www.npmjs.com/package/@dingniuniu/dsh-desktop-ball)
[![Github](https://img.shields.io/github/stars/DingLiPlus/dsh-desktop-ball?style=flat)](https://github.com/DingLiPlus/dsh-desktop-ball)
[![License](https://img.shields.io/github/license/DingLiPlus/dsh-desktop-ball)](LICENSE)

在 Windows 桌面上显示一枚始终置顶的 iOS 液态玻璃悬浮球，实时聚合 DSH 顶层会话的运行状态；从 **0.2.0** 起，它还是可操作的提醒浮窗：悬停先看，单击固定，点一条会话就切回 DSH 对应对话。

![深色主题提醒浮窗：等待回答、已完成与运行中会话](docs/images/reminder-dark.png)

浅色桌面上的冰瓷玻璃主题：

![浅色主题提醒浮窗：等待、已完成、执行工具与思考中](docs/images/reminder-light.png)

> 截图为独立驱动浮窗时采集的界面示意，会话标题为测试数据。

## 悬浮球状态

| 球体状态 | 含义 |
| --- | --- |
| 空闲（烟蓝灰） | 没有顶层会话在运行 |
| 思考中（钴蓝 + 慢转虚线环） | 有会话在等模型输出 |
| 执行工具（钴蓝 + 青绿快转环） | 有会话正在执行工具调用 |
| 子代理工作中（靛蓝环） | 有子代理/workflow 在跑，归入父会话 |
| 等待你处理（琥珀脉冲环） | 有会话在等权限确认、提问回答或其他挂起 |
| 出错（酒红玻璃 + 红环 + 轻抖） | 会话报错，保持到该会话下一次运行开始 |

全局球体优先级：**等待你处理 > 出错 > 运行中 > 空闲**。子代理不单独增加会话数。

## 交互

### 球与提醒浮窗

- **悬停预览**：指针停在球上约 250 ms 后，球面从半透明切换为不透明的精致玻璃，旁边展开只读预览；离开球和浮窗约 200 ms 后收起。预览窗口鼠标穿透，不会拦截底层应用的点击。
- **单击固定**：避开系统双击判定时间后固定列表，变为可交互窗口并获得键盘焦点；移开指针后外壳回到配置的不透明度，文字保持清晰。再次单击悬浮球或按 `Esc` 收起。
- **双击唤回**：不展开列表，直接恢复并置前 DSH 窗口（包括被隐藏到托盘/桌面的主窗口），保持当前会话不变。
- **拖动**：按住球拖动超过阈值才移动，松手保存位置；重启或重新加载后恢复，越界会夹回可见屏幕。
- **右键菜单**：`暂停提醒 / 恢复提醒`（仅本次运行，暂停期间新提醒不补弹）、`重置位置`、`本次运行中隐藏`。
- **自动提醒**：新提醒出现时，若提醒浮窗已开启、未暂停、桌面未锁定且 DSH 不在前台，会自动展开。默认 **10 秒**后收起；可在 5 / 10 / 20 / 30 秒或“不自动收起”之间选择。指针停在球或浮窗上、键盘焦点在列表内、菜单展开、正在打开会话、滚动列表时暂停计时；超时收起不等于已处理，提醒仍在列表中。
- **锁屏保护**：检测到工作站锁定时收起并隐藏浮窗，也不会自动弹出；解锁后重建首次快照基线，不补弹锁屏期间的提醒。

### 浮窗里显示什么

浮窗宽约 352 DIP、圆角 28 DIP，按浮窗所在区域的明暗自动选择**夜蓝深色**或**冰瓷浅色**主题。结构从上到下：

1. 状态点和实时标题（等待你处理 / 有任务出错 / 正在运行 / 任务完成 / 空闲），下面一行通用活动描述和相对时间。
2. 两个大数字：**运行中**的会话数、**提醒**数（提醒行数，不把四类状态简单相加）。
3. 细分隔线。
4. 会话行：提醒行在前（等待、出错、已完成），运行中行在后；每组内较新的活动优先。每行显示状态胶囊、单行省略标题、状态标签、相对时间和打开箭头。最多显示 6 行，超出可滚动或用键盘聚焦；只读预览最多 4 行。错误原文、提示词、工具参数和模型回答从不进入面板。
5. 指纹式提示：点击打开、滚轮查看其余 N 项，或正在打开/打开失败的兜底说明。

计数与提醒规则：

- **运行中**：状态为运行且当前没有提醒的顶层会话。
- **等待**：`approval/request`（等待确认）、`user-questions/request`（等待回答）或通用挂起；子代理发起的等待归到父会话。请求结束后解除。
- **出错**：观察到 `agent/error` 或失败原因的 `turn/end`；保持到该会话下一次运行开始。
- **已完成**：只有显式成功原因的 `turn/end` 才生成“已完成”提醒；取消、中断、达到 token 上限等不算完成。下一次运行开始会清掉旧完成状态，打开该会话并收到成功回执只清除“已完成”未读，不清等待或出错。
- 仅跟踪插件运行期间观察到的活跃顶层会话；不会把 DSH 的全部历史会话读成待办。

### 点击一条会话

单击固定后的某一行（或键盘聚焦后按 `Enter` / `Space`）：

1. 浮窗把 `{requestId, sessionId}` 经自己的 stdin/stdout 私有管道交给 Host；只接受当前仍在列表里的会话，同一会话同时只允许一个在途请求。
2. Host 通过已有、需要 DSH 鉴权的同源路由把 `activate` 命令交给 Client 半边；Client 调用 DSH 自带的 `uiWorkspace.openSession(sessionId)` 切换并显示那条对话，不写入提示词、不重发消息、不新建会话。
3. Client 回传回执；成功后浮窗收起并恢复/置前 DSH。Host 等待超过 3.5 秒、Client 报错或目标不可用，浮窗保留并显示打开失败，可重试。

## 工作原理

```text
DSH Host 进程
  └─ @dingniuniu/dsh-desktop-ball / host.js
       ├─ status.js 纯函数聚合器：状态、标题元数据、完成/错误/等待提醒
       ├─ 订阅 Cordis 事件 + ctx.agents.list() 初始化
       ├─ bridge.js：在已有 DSH webServer 上注册需鉴权的内部路由
       │    GET  /__dsh/desktop-ball/commands   （最长挂起 15 秒）
       │    POST /__dsh/desktop-ball/ack
       ├─ 私有 stdin JSON 行（config / state，含本机会话标题与提醒行）
       │    → PowerShell 5.1 + WPF overlay.ps1
       └─ 私有 stdout JSON 行（ready / hidden / duplicate / activate-session）
DSH Web/Desktop Renderer
  └─ client.js（plugin Client 半边）
       ├─ 插件详情页配置表单（plugins.row.config）
       └─ 同源、带凭据的长轮询 → uiWorkspace.openSession(sessionId) → 回执
```

- **只有一个进程内的 WPF 浮窗**：透明无边框置顶层，不抢焦点、不进 Alt-Tab；命名互斥量 `Local\DshDesktopBallOverlay` 保证单实例。浮窗崩溃时 Host 在 60 秒内最多重启 3 次。禁用/卸载插件或退出 DSH 时关闭 stdin，浮窗自行退出。
- **玻璃视觉**：球体是带 alpha 的径向渐变，叠加左上柔光、高光点、两段弧光、内缘微光、底部焦散和高光描边；球心是透明背景的蓝色鲸鱼渐变矢量标志，无白色底板。提醒浮窗沿用同一套壳层/阅读层、细描边、柔光状态珠和悬停胶囊；可读性优先，文字层保持不透明。
- **不透明度**：`opacity` 同时控制球体和浮窗外壳；静置时阅读层比外壳更实，保证文字可读；悬停、键盘操作或菜单操作时外壳与阅读层都变为不透明。
- **隐私边界**：会话 ID、标题和相对时间等面板数据只存在于 Host 内存、私有 JSON 管道和 WPF 进程内存；不写会话日志、状态文件、诊断日志或网络。Host/浮窗日志只有生命周期、通用状态与错误类别。跨进程桥只传 `sessionId`、随机 `requestId` 和结果，不传标题、提示词、命令、回答或错误正文。路由复用 DSH 原有鉴权，不新开端口、不需要新凭据。
- **本机文件**：`~/.dsh/desktop-ball/state.json` 只保存球的位置与尺寸；`overlay.log`、`host.log` 只含通用诊断信息。渲染进程只轮询本机 DSH 已有地址。

## 配置

在 **插件 → 已安装 → DSH 桌面悬浮球 → 配置**（详情页）里修改，点保存后立即生效，无需重载插件，也不丢当前状态。

| 字段 | 控件 | 默认值 | 说明 |
| --- | --- | --- | --- |
| 悬浮球直径 `size` | 滑杆 48–96（步进 1） | 50 DIP | 球体大小 |
| 不透明度 `opacity` | 滑杆 30%–100%（步进 5%） | 60% | 同步控制球体与提醒浮窗外壳；文字层始终不透明 |
| 悬停气泡 `showBubble` | 开关 | 开 | 是否在悬停约 250 ms 后显示预览；关闭后仍可单击固定、双击唤回与右键 |
| 提醒浮窗 `reminderEnabled` | 开关 | 开 | DSH 不在前台时是否自动展开新提醒；关闭后仍可手动预览、固定与打开会话 |
| 等待确认 / 回答 `notifyWaiting` | 开关 | 开 | 是否把等待类状态计入提醒并自动浮出 |
| 任务出错 `notifyError` | 开关 | 开 | 是否把出错计入提醒并自动浮出 |
| 任务完成 `notifyCompleted` | 开关 | 开 | 是否在成功完成一轮时提醒并自动浮出 |
| 自动收起 `reminderDuration` | 下拉 | 10 秒 | 可选 5 / 10 / 20 / 30 秒；`0` 表示永不自动收起 |

这些字段全部是 volatile 配置：Host 导出 schemastery 兼容的 `Config`（每个描述符节点都带 `toJSON()`）；保存时 Host 收到 `loader/volatile-update` 后把新配置与当前快照推给正在运行的浮窗。也可用 YAML 配置：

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

GitHub Release 是唯一发布入口。创建与 `package.json` 版本一致且带 `v` 前缀的标签后，[Actions 工作流](.github/workflows/release.yml) 自动测试并同步 npm；正式版发到 `latest`，预发布版发到 `next`。完整步骤、令牌权限与轮换见 [RELEASING.md](RELEASING.md)。

## 项目文件

```text
host.js                 Host 插件：事件接入、volatile 配置、激活编排、浮窗生命周期
status.js               纯函数状态机与面板行/提醒构建（不写盘、不联网）
bridge.js               同源鉴权长轮询命令队列与回执路由
client.js               Client 半边：插件详情页配置表单 + 会话打开轮询
overlay.ps1             PowerShell + WPF 玻璃球与提醒浮窗（保持 ASCII）
ui/zh.json              浮窗中文文案与状态标签
logo.svg, icon.svg      透明蓝鲸矢量标志与插件图标
locale/zh.json, en.json 插件管理元数据
docs/images/            README 与详情页用真实界面截图
cordis.patch.yml        默认配置
test/status.test.mjs    状态机、提醒过滤/排序、隐私边界单测
test/bridge.test.mjs    路由、长轮询、回执校验、越界载荷、清理单测
tools/                  手动驱动、截图与指针测试辅助（不进入 npm 包）
```

## 测试与验证

- `npm test`：**25 项全部通过**（19 项状态/面板模型 + 6 项桥接队列/路由/回执）。覆盖显式成功 reason 才完成、失败 reason、等待种类、volatile/旧快照兼容、提醒类型过滤与排序、鉴权路由注册/释放、长轮询唤醒、连接关闭、405/400/413、回执字段归一与载荷上限。
- **真实 DSH Desktop 0.3.0-rc.2**：Host 启用后日志 `plugin mounted`、`session bridge registered`、`overlay ready`；真实运行中会话的标题与“思考中 / 执行工具”状态实时显示。点击真实浮窗里的运行中会话行，Host 记录 `activation acknowledged by client`，浮窗收起并置前 DSH，前台窗口标题从另一个会话切换为当前「DSH悬浮球插件开发、发布与版本规划」会话；全程没有发送消息或修改会话。
- **真实唤回**：在 DSH 主窗口被隐藏（`IsWindowVisible=false`）时双击悬浮球，修复后实测恢复到前台，进程标题正确；修复点是主窗口枚举不能只接受可见窗口，须恢复隐藏窗口。
- **独立驱动浮窗**：核对夜蓝/冰瓷双主题、等待/错误/完成/运行中的颜色与数字、鼠标悬停只读预览与离开收起、单击固定/再点收起、悬停胶囊与键盘焦点样式、打开中/失败兜底、9 行溢出仅显示 6 行与长中英标题省略、深色与浅色背景采样。
- 已知验证边界：没有在真实会话里制造系统锁屏、权限确认/提问或模型报错来人工点按；这些分支由纯函数单测、驱动界面和代码路径覆盖。鼠标滚轮滚动与右键暂停菜单未做全自动真机断言；仅从此前已运行过的旧版更新了本机 profile 后验证，尚未在所有多显示器/混合 DPI 组合测试。

## 已知限制

- 仅支持 Windows（依赖系统自带 Windows PowerShell 5.1 + WPF）；其他平台 Host 记录警告并静默。
- “出错”保持到该会话下一次运行开始或 DSH 重启；锁屏之外的会议、共享屏幕、全屏演示不会被自动识别，需要时可右键暂停提醒或关闭自动提醒总开关。
- 只有插件运行时观察到的事件才进入列表和提醒；不会补扫插件启动前的历史完成或错误。
- 浮窗中文文案与 Host 状态词当前为简体中文（`ui/zh.json` 与 `status.js` 标签）；客户端配置页提供中文/英文。
- 提醒主题按展开前浮窗背后区域的平均亮度二选一；壁纸或窗口内容在浮窗保持打开时剧烈变化，不会实时重新采样。

## 开源许可

本项目采用 [MIT License](LICENSE) 开源，欢迎提交 Issue 与 Pull Request。
