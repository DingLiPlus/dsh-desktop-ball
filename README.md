# DSH 桌面悬浮球（@dingniuniu/dsh-desktop-ball）

在 Windows 桌面上显示一个始终置顶的悬浮状态球，实时聚合展示 DSH 顶层会话的运行状态。

![DSH 桌面悬浮球：插件说明页效果图（悬浮玻璃球展示会话状态与悬停气泡）](https://raw.githubusercontent.com/DingLiPlus/dsh-desktop-ball/main/docs/preview.png)

## 显示什么

| 球体状态 | 含义 |
| --- | --- |
| 空闲（低饱和蓝灰） | 没有会话在运行 |
| 思考中（蓝色 + 慢转虚线环） | 有会话在等模型输出 |
| 执行工具（青色 + 快转虚线环） | 有会话正在执行工具调用 |
| 子代理工作中（靛蓝虚线环） | 有子代理/workflow 子代理在跑（计入父会话） |
| 等待你处理（琥珀色脉冲环） | 有会话正在等权限确认或提问回答 |
| 出错（红色球体 + 红色虚线环 + 轻抖一次） | 会话报错，保持到该会话下一次运行开始 |

全局优先级：**等待你处理 > 出错 > 运行中 > 空闲**。气泡只显示状态、各状态计数与通用活动描述；**不显示会话标题、提示词、命令参数或错误原文**。

## 交互

- 鼠标悬停在球上：球体从柔和的半透明玻璃切换为**实心不透明玻璃**（球心高光、弧光与鲸鱼保留；指针滑到气泡上时仍保持实心，离开球与气泡后恢复配置的不透明度），同时在球旁弹出**纯白不透明气泡**（状态、计数明细、最近活动时间）。气泡按固定尺寸显示并垂直居中内容，四类计数换行时卡片位置也不会移动。
- 球心标志：**透明背景的蓝色 DeepSeek 鲸鱼 logo 直接绘在球面上**（无白色底板或徽章）。标志填充冰蓝→天蓝渐变（`#F2FAFF → #C6E2FF → #9CCBFF`），下方带一层深色投影提升可读性；图形取自 DSH 自带的 DeepSeek 鲸鱼矢量路径（`logo.svg`），由 WPF 矢量 `Path` 绘制并随球径等比缩放（直径的 56%）。
- 球体质感（iOS 液态玻璃风，2026-12-16 升级）：半透明液态玻璃球——球体用带 alpha 的径向渐变（中心深、边缘约 60% 透明）呈现通透玻璃感；叠加左上宽幅柔光、锐利高光点、左上与右下的玻璃弧光、内缘微光、底部焦散光、渐变高光描边 Rim 与柔和外发光。空闲为烟蓝灰玻璃；思考/执行工具为钴蓝玻璃（执行工具外环与光晕转青绿）；等待为钴蓝玻璃 + 琥珀光环；出错为酒红宝石玻璃 + 红环。球心保持深色收拢，使透明浅蓝鲸鱼在浅色/深色桌面背景和 60% 不透明度下都清晰可见；五种状态共用同一枚透明鲸鱼。
- 左键按住球拖动：松手即保存位置；下次启动或插件重载后回到原位。若保存位置超出当前虚拟屏，会夹回（主屏右下角兜底）。
- 右键菜单：
  - **重置位置**：回到主屏右下角并保存。
  - **本次运行中隐藏**：只隐藏本次 DSH 运行；重启 DSH 或重新启用本插件后恢复显示。

## 工作原理

```
DSH Host 进程
  └─ @dingniuniu/dsh-desktop-ball (host.js, Host-only)
       ├─ 订阅 Cordis 事件：agent/created|status|error|disposed、
       │  tools/execute、approval/request、user-questions/request、
       │  subagent/start|end、session/event(turn/end)
       ├─ status.js：纯函数聚合器 → 聚合快照（state/tone/detail/计数/activity）
       └─ spawn powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File overlay.ps1
             stdin  ← config / state（JSON 行）
             stdout → ready / hidden / duplicate
```

- 插件加载即启动悬浮窗；插件禁用/卸载/DSH 退出 → 关闭 stdin → 悬浮窗自行退出。
- 悬浮窗异常退出时 Host 自动重启（60 秒内最多 3 次），超限停止并写宿主日志。
- 状态文件：`~/.dsh/desktop-ball/state.json`（位置与尺寸）；诊断日志：`~/.dsh/desktop-ball/overlay.log` 与 `host.log`。
- 单实例：命名互斥量 `Local\DshDesktopBallOverlay`，插件重载时不会出现两颗球。
- 不写会话日志、不开 HTTP 端口、不访问网络、不需要任何凭据。
- 双窗口：悬浮球窗口始终是固定尺寸的小窗，只负责球体；气泡是独立的置顶、不激活、鼠标穿透窗口。悬停只显示/隐藏气泡窗口，不移动、不缩放球窗口；气泡在首次显示前定位完成，显示期间只更新文字，状态快照、计数换行或定时刷新都不会改变它的位置。

## 配置

在 **插件 → 已安装 → DSH 桌面悬浮球 → 配置**（行详情页）里可视化调整，保存后立即应用到桌面悬浮球，无需重载插件：

| 字段 | 控件 | 默认值 | 说明 |
| --- | --- | --- | --- |
| 悬浮球直径 `size` | 滑杆 48–96（步进 1） | 50 DIP | 球体大小 |
| 不透明度 `opacity` | 滑杆 30%–100%（步进 5%） | 60% | 球体不透明度 |
| 悬停气泡 `showBubble` | 开关 | 开 | 关闭后仍可拖动和右键菜单 |

这些字段是 volatile 配置：Host 导出 schemastery 兼容的 `Config`，三个字段均带 `volatile: true`；在详情页保存时，Host 收到 `loader/volatile-update` 后把新的 `{size, opacity, showBubble}` 推给正在运行的悬浮窗，不重启插件也不丢状态。同一组字段也可通过 YAML 写法配置：

```yaml
- id: dsh-desktop-ball
  config:
    size: 50          # 球径 48–96 DIP，默认 50
    opacity: 0.6      # 球体不透明度 0.3–1，默认 0.6（60%）
    showBubble: true  # 是否启用悬停气泡
```

> 注意：profile patch 对同一行会整体替换 `config`；覆盖时请写全想保留的键（缺省会回落默认值）。

## 安装 / 卸载

- npm 安装（推荐）：在 DSH 桌面版自带的命令行环境中执行 `dsh plugin --profile desktop add @dingniuniu/dsh-desktop-ball`。DSH Desktop 的 `dsh` 启动器会调用内置包管理器把插件装入 desktop profile；安装后可在 **插件** 页查看并配置（若刚完成安装，按页面提示重启 DSH 或重新打开窗口）。安装前请先退出正在运行的 DSH Desktop，避免包管理器与当前进程同时改写 profile。
- 本地开发安装：DSH → 插件 → 添加本地插件，选择本目录；或由 `plugin_manager install_bundle` 传入本目录绝对路径。本地目录以链接方式安装，源码修改会直接生效。
- `engines.dsh`：`^0.3.0-rc.2`（按本机运行时 0.3.0-rc.2 声明；升级 DSH 大版本时需复核事件签名并更新该范围）。
- 卸载：`dsh plugin --profile desktop remove @dingniuniu/dsh-desktop-ball`，或在插件管理界面移除后，删除 `~/.dsh/desktop-ball` 下的状态与日志（可选）。

## 发布新版本

每次在 GitHub 发布 Release，[Actions 工作流](.github/workflows/release.yml) 会运行测试并把同一版本自动同步到 npm：正式版发布到 `latest`，预发布版发布到 `next`。标签必须与 `package.json` 版本一致（例如 `v0.1.1` 对应 `0.1.1`）；npm 已有同版本时会幂等跳过，也可在 Actions 页面手动补发历史 Release。完整步骤、令牌权限与轮换说明见 [RELEASING.md](RELEASING.md)。

## 文件

```
host.js                   Host 插件入口（inject: ['agents']）
status.js                 纯函数聚合状态机
overlay.ps1               悬浮窗（ASCII 脚本；UTF-8 中文文案在 ui/zh.json）
ui/zh.json                悬浮窗本地化文案（不放在 locale/ 下：那里只允许以语言 id 命名的插件元数据文件）
logo.svg                  球心透明蓝鲸矢量路径（viewBox 50×50，蓝色渐变 `dsWhaleBlue`）
client.js                 插件详情页的配置表单（注册 plugins.row.config 插槽，纯 JS + React.createElement）
locale/zh.json, en.json   插件管理展示元数据（meta.title/description/detail）
icon.svg                  插件图标
docs/DETAIL.md, DETAIL.zh.md, preview.svg  插件详情图（无文字矢量插图）
docs/preview.png          README 展示用高清效果图（由 preview.svg 渲染，1280×600）
docs/plans/2026-12-16-dsh-desktop-ball-design.md  经确认的设计文档
test/status.test.mjs      聚合状态机单测（node --test）
tools/drive.mjs, shot.ps1, mouse.ps1  手动驱动/截图/输入辅助脚本（仅测试用）
LICENSE                   MIT 开源许可证
.github/workflows/release.yml  发布 Release 时自动同步 npm 的工作流
RELEASING.md              版本发布与 NPM_TOKEN 轮换指南
```

## 测试与验证

- `node --test test/status.test.mjs`：11 个用例，覆盖全局优先级、多会话计数、工具/等待环绕配对与异常清理、错误滞留与清除、子代理归属、活动时间、隐私（快照不含会话标识/消息/工具名）、非法输入。
- 手动驱动 `overlay.ps1`（`tools/drive.mjs` + 物理坐标截图）：五态视觉、气泡内容与位置、悬停进出、拖动保存、重置位置、本次运行隐藏、退出清理，均已截图核对。
- 真实 DSH 0.3.0-rc.2 Desktop：安装后 Host 挂载、悬浮窗 ready；本会话真实“思考中 / 执行工具 / 空闲”状态实时切换；拖动后位置写入并由重载恢复；禁用插件悬浮窗立即退出；右键“本次运行中隐藏”后 Host 不再重启；重新启用恢复显示。
- 插件页元数据（2026-12-16 修复）：`locale/` 只保留语言文件 `en.json`、`zh.json`，悬浮窗文案迁到 `ui/zh.json`；插件列表与详情页确认标题、描述、图标和预览图正常加载，不再报 locale 文件名错误。
- 详情页可视化配置（2026-12-16 实测）：行配置页展示直径 / 不透明度 / 悬停气泡三个控件；改为 81 DIP / 80% / 关气泡并保存后，`host.log` 记录 `config live update size=81 opacity=0.8 showBubble=false`，profile patch 写入对应 override，悬浮球即时变为 171×171 物理像素且悬停不再弹气泡；恢复 64 / 100% / 开后保存，悬浮球回到 150×150、气泡恢复、默认值 override 自动移除。全过程中 Host 未重挂载（无 plugin mounted/dispose）。
- 修复记录：Config 子节点缺少 `toJSON()` 导致设置服务 `schema.toJSON is not a function`，已为每个描述符节点补齐 `toJSON()`；新增 Client 半边 `client.js` 注册 `plugins.row.config` 插槽并在组件内用离线浏览器（Chrome + React 18 UMD）验证了编辑、保存 ops/revision、失败、只读、加载/不可用等状态。
- 2026-12-16 外观调整：默认直径改为 50 DIP、默认不透明度改为 60%；球心改为透明背景的浅蓝渐变鲸鱼 logo（移除白色圆形底），并按宝石玻璃球重设计球体渐变、高光、内描边与各状态配色。重载插件后实测 50 DIP 球在 60% 不透明度下，空闲 / 等待 / 出错 / 执行工具状态均已截图核对：鲸鱼无白色背景、轮廓清晰、与球面颜色协调；配置页与 `Config` 默认值保持 50 / 0.6。
- 2026-12-16 液态玻璃升级：球体改为带 alpha 的 iOS 液态玻璃风格（通透镜面、左上柔光与高光点、玻璃弧光、内缘微光、底部焦散光、高光描边）。重载后真实会话放大截图核对了思考 / 执行工具（钴蓝玻璃 + 青色外环）效果；空闲 / 等待 / 出错三态共用同一玻璃叠层与烟蓝 / 琥珀 / 酒红配色，已在前一轮逐一截图核对过底色与鲸鱼对比度。
- 2026-12-16 悬停修复与不透明反馈：根因是气泡原先嵌在悬浮球同一个 WPF 窗口内，显示时依次改写 `Width / Height / Left / Top` 与 Canvas 子元素坐标，窗口矩形和球体位置出现中间态并参与命中测试；现拆为“固定球窗口 + 独立穿透气泡窗口”。真实桌面实测（2560×1600 / 125%，物理像素）：鼠标进入、在球面持续画圈抖动、滑入气泡停留、离开的全程，球窗口始终 `2398,1388 133×133`，气泡窗口只在显示后保持 `2095,1365 335×178` 且随离开隐藏；`WindowFromPoint` 在气泡中心返回底层 Chrome 窗口，证明气泡不拦截点击。独立驱动核对空闲 / 等待（四类计数换行）/ 出错三态：悬停时球体为不透明纯色变体且文字完整显示；配置 80 DIP / 40% 时气泡跟随到右侧新位置 `572,530` 且球仍不透明，恢复默认后布局复位。拖动到左侧后保存位置并自动把气泡放到球右侧，随后恢复原位置；`npm test` 11 项全部通过。
- 未在真实会话中制造“等待审批/提问”与“模型报错”来人工确认；这两种状态由驱动脚本截图 + 单测覆盖。
- 仅在当前 Windows 11（2560×1600，125% 缩放，单显示器）上验证；多显示器混合 DPI 未实测（位置夹取按 WPF 虚拟屏坐标实现）。

## 已知限制

- 仅 Windows（依赖系统自带的 Windows PowerShell 5.1 + WPF）；其他平台插件会记录警告并保持静默。
- 只统计顶层会话；子代理/workflow 的运行归入父会话，不单独计数。
- “出错”态保持到该会话下一次运行开始（或 DSH 重启），不会自动定时消失。
- 悬停气泡与菜单的中文文案当前固定为 `ui/zh.json`；Host 快照里的状态词也是中文（本机自用范围）。

## 开源许可

本项目采用 [MIT License](LICENSE) 开源，欢迎提交 Issue 与 Pull Request。
