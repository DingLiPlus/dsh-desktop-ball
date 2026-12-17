# 发布新版本

GitHub Release 是发布的唯一入口。发布一个 Release 后，[release.yml](.github/workflows/release.yml) 会自动运行测试并把同一版本发布到 npm。

## 发布步骤

1. 确认在 `main` 分支且工作区干净，先更新 [package.json](package.json) 的 `version` 并提交。例如发布 `0.2.0`：

   ```sh
   npm version patch --no-git-tag-version   # 0.1.0 → 0.1.1；minor/major 同理
   git add package.json
   git commit -m "chore: release v0.1.1"
   git push origin main
   ```

2. 创建与 `package.json` 版本一致的 Release。标签必须带 `v` 前缀并指向已推送的提交。**每次发版都必须在 Release 正文中写更新日志**（面向用户的新增 / 改进 / 修复，不用 `--generate-notes` 代替），把内容写入临时文件后用 `--notes-file` 提交：

   ```sh
   gh release create v0.1.1 --repo DingLiPlus/dsh-desktop-ball --target main --title "v0.1.1" --notes-file release-notes.md
   ```

3. 等待 **Actions → Publish release to npm** 完成。工作流会：
   - 检出 Release 标签对应的代码；
   - 校验标签与 `package.json` 版本完全一致，不一致就失败，不会误发别的版本；
   - 运行 `npm test`；
   - 若 npm 已有同版本则跳过上传并成功退出（幂等，可用于补跑）；否则执行 `npm publish --access public --provenance`；
   - 轮询确认该版本已可从 npm 官方源读取。

   - 正式版（`v1.2.3`）发布到 npm 的 `latest`；
   - 预发布版（`v1.2.3-beta.1`）发布到 npm 的 `next`。

4. 历史 Release 或瞬时故障后，可在 Actions 页面手动运行 **Publish release to npm**，输入已存在的标签（如 `v0.1.1`）补发。若该版本已经在 npm 上，手动运行同样是安全成功的跳过。

## 认证配置

工作流通过仓库 Actions Secret **`NPM_TOKEN`** 登录 npm 官方源（`https://registry.npmjs.org`），不会把令牌写入仓库或日志。令牌属于 npm 账号 `dingniuniu`，需要：

- 对 `@dingniuniu` 包具备读写/发布权限（Granular Access Token：All packages 或包含该作用域的 Read and write）；
- 开启 **Bypass two-factor authentication (2FA)**，供无人值守的 GitHub Actions 使用；
- 令牌到期前在 npm 网站轮换，并同步更新 GitHub Secret：

  ```sh
  gh secret set NPM_TOKEN --repo DingLiPlus/dsh-desktop-ball
  ```

`--provenance` 使用 GitHub Actions 的 OIDC 身份生成来源证明，因此工作流声明了 `id-token: write`。发布前不需要也不应该在仓库里保存 npm Token。

## 更新日志要求

- 每个 Release 的正文就是该版本的更新日志，必须覆盖相对上一版本的**新增、改进、修复**三类变化；没有某类就写“无”。
- 用用户的语言（本项目为简体中文）描述可感知的变化，不照搬 commit 信息；破坏性变更或设置项迁移要单独加粗说明。
- `--generate-notes` 只能作为草稿参考，不能作为最终日志；发布前检查 Release 页面的正文已经完整。

## 版本约束

- GitHub Release 标签、`package.json` 的 `version`、npm 上实际发布的版本必须相同；工作流不会在 CI 中偷偷改写版本号。
- npm 同一版本不可覆盖。需要重新发布时请提升版本号；若只是给已发布的版本补 GitHub Release，工作流会检测到 npm 已有该版本并跳过上传。
- 首次发布或 npm 新包后台处理时，版本可能需要几分钟才可读取；工作流的最后一步会等待并核验。
