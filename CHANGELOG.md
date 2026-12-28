# Changelog

## [0.5.0](https://github.com/DingLiPlus/dsh-desktop-ball/compare/v0.4.0...v0.5.0) (2026-12-28)


### 新增

* 0.2.0 可操作玻璃提醒浮窗与点击直达会话 ([63dfee9](https://github.com/DingLiPlus/dsh-desktop-ball/commit/63dfee9f0254ad31ca143d4584bd85cdd46aad00))
* DSH 桌面悬浮球插件（Host 聚合 + WPF 透明悬浮窗） ([93c17be](https://github.com/DingLiPlus/dsh-desktop-ball/commit/93c17be80b5aaacfc5d6f1af8908bb51544de992))
* 悬浮球升级为 iOS 液态玻璃质感外观 ([6126bc1](https://github.com/DingLiPlus/dsh-desktop-ball/commit/6126bc11e1db8ced0a2c55d73f914151da0135b0))
* 悬浮球可吸附屏幕边缘收成液态玻璃细条 ([1b9ab56](https://github.com/DingLiPlus/dsh-desktop-ball/commit/1b9ab56938fbd129b9035c0056c801b49f6f24a3))
* 悬浮球右上角显示通知数徽标 ([0303bbb](https://github.com/DingLiPlus/dsh-desktop-ball/commit/0303bbb59aeb8ba86f496f3c026b521ebbe3f51e))
* 液态玻璃视觉打磨并让新提醒始终自动弹出浮窗 ([cf84e8d](https://github.com/DingLiPlus/dsh-desktop-ball/commit/cf84e8d1dd9818d290d9098d47986805579c7967))
* 设置自动保存并精简插件介绍与文档 ([4f25e84](https://github.com/DingLiPlus/dsh-desktop-ball/commit/4f25e845d4f18c87d0a95027d677fe6c221f2da6))
* 适配 DSH 0.4 插件设置页 ([6d18aaf](https://github.com/DingLiPlus/dsh-desktop-ball/commit/6d18aafd27b8587c91e5b4c468b4e321ba283d49))
* 通知浮窗直接交互、清零与图标按钮 ([0183fb5](https://github.com/DingLiPlus/dsh-desktop-ball/commit/0183fb529b1c342fe528c89e95968ca29942fc86))
* 通知等待操作倒计时与三类提示音 ([14aafaa](https://github.com/DingLiPlus/dsh-desktop-ball/commit/14aafaa2215266ac27cdbbe153c59f574825c776))
* 默认 50 DIP / 60% 不透明度，球心显示蓝色 DeepSeek 鲸鱼 logo ([197f02b](https://github.com/DingLiPlus/dsh-desktop-ball/commit/197f02b1da8f5e50fd43398e7247a88ce5224322))


### 修复

* 修复元信息与配置 schema，新增详情页可视化配置 ([60aab16](https://github.com/DingLiPlus/dsh-desktop-ball/commit/60aab1648642f4e6a95ae895d51d05af9bb9d54b))
* 修复悬停气泡闪动并让悬浮球悬停时变为不透明 ([70fd8b4](https://github.com/DingLiPlus/dsh-desktop-ball/commit/70fd8b4142759d97c24f07621afda8506e087528))
* 修复提醒计时、嵌套子代理与跨屏定位问题 ([be75448](https://github.com/DingLiPlus/dsh-desktop-ball/commit/be75448e75f04f8ec21a686d4b42f0551522de41))
* 显式声明插件图标路径，恢复列表与详情页图标 ([a48ec0a](https://github.com/DingLiPlus/dsh-desktop-ball/commit/a48ec0a95df081a648322aac63f4c366efcf51b4))
* 清零通知后解除旧错误的红色状态 ([8283543](https://github.com/DingLiPlus/dsh-desktop-ball/commit/8283543bc46a07810c063a69d097aa816524ba44))
* 激活已在前台的 DSH 时不再隐藏窗口 ([33201f7](https://github.com/DingLiPlus/dsh-desktop-ball/commit/33201f730ba9a2f147ac01001b8f73b122bedea7))
* 点击浮窗中的出错任务后清除该会话的错误通知 ([47c78bb](https://github.com/DingLiPlus/dsh-desktop-ball/commit/47c78bb5f56d500940c5b03685d1e3e213c3210c))
* 确认与提问弹窗期间正确显示等待态 ([ba1bd58](https://github.com/DingLiPlus/dsh-desktop-ball/commit/ba1bd5864ae4b3546ed879c0c4a23a43ca5f414e))


### 改进

* 整理项目目录并更新 README 配图 ([98311af](https://github.com/DingLiPlus/dsh-desktop-ball/commit/98311af02c87f3054f164e4c87c9bd6c8e04efe1))

## [0.4.0](https://github.com/DingLiPlus/dsh-desktop-ball/compare/v0.3.0...v0.4.0) (2026-12-28)


### 新增

* 适配 DSH 0.4：打开「DSH 桌面悬浮球」的插件详情页，即可在「设置」标签直接调整悬浮球外观、贴边、通知、提示音等选项，修改仍会自动保存并立即生效。

### 改进

* 无

### 修复

* 修复在 DSH 0.4.0-rc.1 上被判定为不兼容、无法启用的问题；同时继续支持 DSH 0.3.x。

**设置入口迁移**：DSH 0.4 的设置位于插件详情页的「设置」标签，不再需要点击组件行右侧的 ›；旧版 DSH 仍保留原入口。已有个人配置不受影响。
