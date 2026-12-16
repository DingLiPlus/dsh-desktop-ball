# DSH 桌面悬浮球插件设计

- 日期：2026-12-16
- 状态：已与用户逐段确认，进入实现
- 目标运行时：DSH 0.3.0-rc.2（Desktop profile，Windows）
- 包名：`@dingniuniu/dsh-desktop-ball`

## 1. 目标与范围

在 Windows 系统桌面上显示一个始终置顶的悬浮球，实时反映 DSH 的**全局聚合运行状态**。

已确认的范围：

- 定位：状态指示灯，不是快捷入口或桌宠。
- 状态粒度：全局聚合；优先级 **等待你处理 > 出错 > 运行中 > 空闲**。
- 运行中细分“思考中 / 执行工具 / 子代理工作中”，仅在气泡明细里体现。
- 交互：悬停显示淡色气泡；可拖动并记住位置；右键菜单提供“重置位置”“本次运行中隐藏”。
- 外观：DSH 蓝调状态球，约 64px，深蓝→青蓝渐变球体 + 光晕 + 弧环动效。
- 平台：仅本机 Windows 自用，不跨平台、不发布 market。

非目标（YAGNI）：点击展开会话列表、点击唤回 DSH 主窗口、皮肤系统、托盘集成、配置页面、跨平台。

## 2. 总体架构与数据流

```
DSH Host 进程 (Electron Node 模式)
  └─ Host 插件 @dingniuniu/dsh-desktop-ball (host.js)
       ├─ 事件订阅：agent/status、tools/execute、approval/request、
       │           user-questions/request、agent/error、turn/end、agent/disposed
       ├─ status.js：纯函数聚合器 → 全局快照 JSON
       └─ spawn powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File overlay.ps1
             ├─ stdin  ←  {"type":"state", ...快照}         （Host → 悬浮窗）
             └─ stdout →  {"type":"ready"} 等少量控制消息   （悬浮窗 → Host）
```

要点：

- **Host 是唯一状态源**。每次事件后重新计算聚合快照；同一快照不重复发送（去重）。
- **通信走 stdin/stdout JSON 行**，不开端口、不需要鉴权，不落盘会话数据。
- **悬浮窗是无状态哑终端**：重启后收到最新快照即可恢复显示；不缓存历史。
- **生命周期**：插件加载时拉起悬浮窗并持续监督；插件卸载（Cordis dispose）时结束子进程；DSH 退出 → 管道 EOF → 窗口自行退出。窗口异常退出时 Host 重启它（60 秒内最多 3 次，超限停止并写日志）。
- `overlay.ps1` 的 stdout 只发协议行，诊断信息写到 `~/.dsh/desktop-ball/overlay.log`。
- 悬浮窗用命名互斥量做单实例，插件重载时不出现两颗球。
- 位置、大小由悬浮窗自己保存到 `~/.dsh/desktop-ball/state.json`。

### 2.1 事件映射

| 事件 | 处理 |
| --- | --- |
| `agent/status` | `running`：开始/继续运行，清除该会话的 error；`idle`：收敛为 idle，清空临时计数 |
| `tools/execute` | 环绕透传：进入时该会话工具计数 +1、记录最近工具，退出（含异常）时 −1 |
| `approval/request`、`user-questions/request` | 环绕透传：等待计数 +1 / −1 → 会话进入 waiting |
| `agent/error` | 标记该会话 error（错误文本不进入界面，仅记通用“出错”） |
| `turn/end` | 回合结束：清空该会话临时计数 |
| `agent/created` / `agent/disposed` | 动态增删会话条目 |

初始化：`ctx.agents.list()` 中已有 agent 纳入统计。环绕监听必须 `return next()` 透传，不得改变 DSH 行为。

子代理运行归入父会话，不单独计入会话数；实现时以运行时能否区分父子为准，无法区分则全部计入并在 README 说明。

### 2.2 全局快照

```json
{
  "type": "state",
  "state": "waiting",
  "running": 2,
  "waiting": 1,
  "error": 0,
  "detail": "等待你确认",
  "activity": "执行工具 · 3 秒前",
  "ts": 1765000000000
}
```

- `state` 取所有会话中优先级最高者：`waiting(3) > error(2) > running(1) > idle(0)`。
- `running`：处于 running 且非 waiting、非 error 的会话数（展示口径）。
- `detail`：当前最高态的通用描述：“等待你处理 / 出错 / 思考中 / 执行工具 / 空闲”。
- `activity`：最近一次通用活动（工具名只保留工具名，不含参数或命令文本）与相对时间。
- **隐私**：不发送会话标题、提示词、命令参数、错误消息原文。Host 侧只把通用状态与计数放入快照。

## 3. 视觉与交互

### 3.1 窗体

- WPF 无边框透明窗：`AllowsTransparency=True`、`WindowStyle=None`、`Background=Transparent`、`Topmost=True`、`ShowInTaskbar=False`、`ShowActivated=False`、`ResizeMode=NoResize`。
- 通过 `WS_EX_TOOLWINDOW` 扩展样式确保不进 Alt-Tab；悬浮/拖动均不抢焦点。
- 启动时 Per-Monitor DPI 感知（P/Invoke `SetProcessDpiAwarenessContext` 或清单支持），多显示器不同缩放下不模糊。
- 默认球径 64px，可配 48–96；窗口尺寸自适应（球 + 光晕留白，气泡展开时动态扩大/调整）。

### 3.2 五态视觉

同一颗深蓝→青蓝径向渐变球体（`#0B2A5B → #1F6FD1 → #58C8F5` 近似），外圈 1.5px 高光描边与柔和光晕。状态靠色相与动效区分：

| 状态 | 球体/环 | 动效 |
| --- | --- | --- |
| 空闲 idle | 低饱和蓝灰球 + 柔光晕 | 约 6s 周期极慢呼吸（透明度/微缩放） |
| 思考中 running-think | 蓝色球 + 冷色外圈弧环 | 呼吸 + 弧环慢转 |
| 执行工具 running-tool | 青色弧环加亮，球面高光扫过 | 弧环快转 + 扫光 |
| 等待你处理 waiting | 琥珀色外圈（`#FFB020`）加亮 | 1.2s 周期醒目脉冲（缩放/光晕） |
| 出错 error | 红色球体（`#E5484D` 系）+ 红光晕 | 一次轻微抖动后低频呼吸 |

### 3.3 悬停气泡

- 鼠标进入球体（或外圈可见像素）后弹出淡色半透明圆角卡片：白底、细描边、轻阴影、圆角 12px。
- 内容三行：① 状态大字（如“等待你处理”）；② 明细（如“1 个会话等待确认 · 2 个运行中”）；③ 最近活动（如“执行工具 · 3 秒前”）。
- 按球所在位置自动选择向上/向下、向左/向右弹出，不越出屏幕边；鼠标离开即收起（离开气泡或球体判定用延迟 ~150ms 防抖）。
- 平时只显示球，不占位。

### 3.4 拖动、位置与右键菜单

- 左键按住球体拖动，松手写回 `state.json`；启动时读取，夹回当前虚拟屏范围；主屏右下角（距边约 32px）为默认位。
- 右键菜单：**重置位置**、**本次运行中隐藏**。隐藏后本次 DSH 运行不再重启悬浮窗（Host 记录 suppressed），重启 DSH 或插件重载恢复。

## 4. 边界与错误处理

- 所有环绕监听 `try { return await next() } finally { 清理 }`；会话转 `idle` 或 `agent/disposed` 时清空其临时标记。
- 状态防抖：事件风暴时仅合并重算（微任务/短定时），向窗口发送做节流（如 50ms），且快照相同不发送。
- 窗口启动慢：Host 维护 `latestSnapshot`，收到窗口 `ready` 后立即补发最近一次快照。
- PowerShell 不可用或被策略禁止：插件仍加载成功，写明确警告日志（不抛异常拖垮 Host）。
- 悬浮窗崩溃：Host 监督重启（60s/3 次），超过则停止并记日志。
- 窗口 `overlay.log` 记录诊断；不记录任何会话内容。
- `engines.dsh: "^0.3.0-rc.2"`（以运行时确认的版本为下界）。

## 5. 配置

`Config`（zod / schemastery 均可，按 DSH 插件规范）只暴露：

- `size`: 球径，默认 64，范围 48–96。
- `opacity`: 0.3–1，默认 1。
- `showBubble`: 是否启用悬停气泡，默认 true。

其余内部处理；位置/隐藏由悬浮窗状态文件保存。

## 6. 验证计划

1. `node --test`：`status.js` 纯函数聚合器——优先级、多会话、工具/等待环绕与异常清理、错误滞留与清除、去重快照。
2. 协议/界面：`tools/feed-states.mjs` 驱动 `overlay.ps1` 走完五态，用 CUA 截图核对视觉与气泡。
3. 真实 DSH：安装 bundle 后确认 Host 插件已挂载、悬浮窗已出现；真实会话触发运行/工具/等待/错误；CUA 验证悬停、拖动、右键菜单、隐藏；重启 DSH 验证位置恢复；禁用插件验证窗口消失且无残留进程。
4. 观察空闲资源占用与 `overlay.log` 无异常。

## 7. 交付物（工作区 `dsh-desktop-ball/`）

```
dsh-desktop-ball/
  package.json            dsh.bundle / engines.dsh / exports / files
  cordis.patch.yml        insert 一条 Host 插件行
  host.js                 apply(ctx, config)：事件订阅 + 聚合 + 子进程监督
  status.js               纯函数聚合状态机
  overlay.ps1             WPF 悬浮窗（五态、气泡、拖动、菜单、单实例）
  locale/zh.json, en.json meta.title/description/detail
  icon.svg                36x36 原创图标
  docs/DETAIL.md + docs/preview.svg（单图详情）
  docs/plans/2026-12-16-dsh-desktop-ball-design.md
  test/status.test.mjs
  tools/feed-states.mjs
  README.md
```

## 8. 关键决策记录

- 选 PowerShell/WPF 而非 Electron：仅 Windows 自用，零额外运行时；WPF 矢量 + Storyboard 足以实现渐变球体、弧环与脉冲。
- 选 stdin/stdout 而非本地 HTTP/WebSocket：无需端口与鉴权，天然随 DSH 生命周期退出。
- Host-only bundle：没有 Client 页面，不需要在 DSH Web UI 内注册任何槽位。
- 气泡不含会话标题/提示词/命令文本，避免隐私泄漏到其他窗口之上。
