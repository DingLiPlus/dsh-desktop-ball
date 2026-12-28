# 发布新版本

发布由 [release-please](https://github.com/googleapis/release-please) 准备版本号与 CHANGELOG，[release.yml](.github/workflows/release.yml) 负责打 tag、创建 GitHub Release，并优先通过 **npm Trusted Publishing（GitHub OIDC）** 发布到 npm；OIDC 失败时回退到仓库 Secret `NPM_TOKEN`。

## 发布步骤

1. 以 [Conventional Commits](https://www.conventionalcommits.org/) 提交到 `main`（`feat:` / `fix:` / `perf:` / `refactor:` 等）。push 后 `release.yml` 的 release-please job 会自动创建或更新一个 **Release PR**：
   - 按提交计算下一个 SemVer 版本并更新 `package.json`；
   - 把本版本条目写进 `CHANGELOG.md`（`feat` → 新增，`fix` → 修复，`perf` / `refactor` → 改进；`docs` / `test` / `chore` / `ci` 不列出）；
   - 当前 0.x 阶段，`feat` 与破坏性变更都只升次版本号（`bump-minor-pre-major: true`）。

2. **审核 Release PR（发布审批点）**：
   - 核对版本号是否是要发布的版本；
   - 把 `CHANGELOG.md` 中本版本的一节润色成面向用户的更新日志：覆盖相对上一版本的新增、改进、修复三类变化（没有就写“无”），用简体中文描述可感知的变化，不照搬 commit 信息；破坏性变更或设置项迁移要单独加粗说明；
   - 直接编辑 Release PR 分支上的 `CHANGELOG.md` 并推送，PR 会自动更新。

3. **合并 Release PR 即批准发布**。同一次 workflow 运行中，release-please 会：
   - 打上 `vX.Y.Z` 标签（指向包含版本提交的 `main`）；
   - 创建并发布 GitHub Release，正文取自 `CHANGELOG.md` 该版本条目（即你在 Release PR 中审核过的内容）。

   随后 `publish` job 自动：
   - 检出该标签；
   - 校验标签与 `package.json.version` 完全一致，不一致就失败，不会误发别的版本；
   - 运行 `npm test`；
   - 若 npm 已有同版本则跳过上传并成功退出（幂等）；
   - 否则执行 `npm publish --access public --tag latest|next`（Trusted Publishing 自动附带 provenance）；
   - 轮询确认该版本已可从 npm 官方源读取。
   - 正式版（`v1.2.3`）发布到 npm 的 `latest`；预发布版（`v1.2.3-beta.1`）发布到 `next`。

4. 备选路径：
   - **手动创建并发布 GitHub Release**：仍可用 `gh release create vX.Y.Z --target main --title "vX.Y.Z" --notes-file release-notes.md`（标签与 `package.json` 版本一致）。`release` 事件会触发 `publish` job，适用于补发或完全手写发布日志。
   - **补发已有标签**：在 Actions 页面手动运行 **Release and publish to npm** 并输入已存在的标签（如 `v0.3.0`）。若 npm 已有该版本，同样安全成功跳过。

## 一次性配置：npm Trusted Publishing

0. **先给 npm 账号开启 2FA（`auth-and-writes`）**：未开启时 `npm trust` 与网页配置都会被 registry 拒绝，返回 `403 {"message":"Please enable 2fa for your account"}`（2026-12-24 对账号 `dingniuniu` 实测 `tfa: false`）。在 npmjs.com → Account → Two-Factor Authentication 用验证器 App 或安全密钥开启，级别选 `auth-and-writes`；也可在交互终端运行 `npm profile enable-2fa auth-and-writes --registry https://registry.npmjs.org`。开启后 `npm trust` 会要求 OTP 或浏览器确认，必须在真实交互终端运行（无 TTY 的脚本里 `otplease` 无法弹提示，只会报 403）。

1. 在 npmjs.com → 包 `@dingniuniu/dsh-desktop-ball` → Settings → **Trusted Publisher** → GitHub Actions：
   - Organization or user：`DingLiPlus`
   - Repository：`dsh-desktop-ball`
   - Workflow filename：`release.yml`
   - Environment name：留空
   - Allowed actions：除默认的 `npm stage publish` 外，勾选允许直接 **`npm publish`**（2026-09-03 后新建的连接默认不包含直接发布）。

   也可在已登录 npm 的终端运行：

   ```sh
   npm trust github @dingniuniu/dsh-desktop-ball --repo DingLiPlus/dsh-desktop-ball --file release.yml --allow-publish --registry https://registry.npmjs.org
   ```

2. 需要 npm CLI ≥ 11.5.1、Node ≥ 22.14.0。workflow 会检查 npm 版本，过低时自动 `npm install -g npm@latest`。
3. 验证 OIDC 发布成功后，可删除仓库的 `NPM_TOKEN` secret，并在 npm 上作废旧令牌——workflow 只在 OIDC 失败时回退读取它。
4. 仓库 Settings → Actions → General → Workflow permissions 需允许 GitHub Actions 创建 Pull Request（`can_approve_pull_request_reviews=true`），否则 release-please 无法创建 Release PR。

## 更新日志要求（不变）

- 每个 Release 的正文就是该版本的更新日志，必须覆盖相对上一版本的**新增、改进、修复**三类变化；没有某类就写“无”。
- 用用户的语言（本项目为简体中文）描述可感知的变化，不照搬 commit 信息；破坏性变更或设置项迁移要单独加粗说明。
- 在合并 Release PR 前检查 `CHANGELOG.md`：release-please 先生成的是 commit 风格的初稿，**只能在润色后合并**，不能把未经审核的自动生成内容直接当作发布日志。
- 手动发布时 `--generate-notes` 只能作为草稿参考，不能作为最终日志。

## 版本约束

- GitHub Release 标签、`package.json` 的 `version`、npm 上实际发布的版本必须相同；publish job 不会改写版本号。
- `.release-please-manifest.json` 记录上一已发布版本（当前 `0.3.0`）；发版后由 release-please 自动更新，不要手工改 `package.json` 版本绕过它。
- npm 同一版本不可覆盖；需要重新发布时提升版本号。若只是补 GitHub Release，publish job 会检测到 npm 已有该版本并跳过上传。
- 首次发布或 npm 新包后台处理时，版本可能需要几分钟才可读取；workflow 最后一步会等待并核验。
