# 05 · iOS CI、签名和交付手册

[CI 历史](https://github.com/liuyang19900520/TestTetris/actions/workflows/ios.yml) · [TestFlight 入口](https://github.com/liuyang19900520/TestTetris/actions/workflows/testflight.yml)

## 已配好的入口

| 事件 | 执行路径 | 失败行为 |
|---|---|---|
| push、指向 main 的 PR | Ubuntu 检查引用、固定随机与规则向量、脚本语法 | 不占用 macOS 机器，也不访问 Apple |
| 只有文档和设计 | 输出 SPEC ONLY 和 Xcode 版本 | 只证明契约与工具链，不能写 App 构建成功 |
| 根目录出现 Package.swift | swift test、Release 训练冒烟和输出检查 | 缺可执行产品或测试即修复，不为绕过检查更名 |
| iOS 工程出现 | 共享 Starwell scheme 跑 Debug 测试，Release 无签名模拟器构建并打包 | 没有通过的测试、跳过测试或打包权重不一致即失败 |
| TestFlight 手动 verify | 在选定提交上执行完整发布证据、模拟器与测试 | 没有真实模型或 App 时应当失败，不访问 Apple |
| push 到 `main`、`feature/starwell-ios` 或 `feature/testflight-auto` | 签名、编译并上传 TestFlight，不跑测试 | 不上传 fork 的 pull request。不提交 App Store 审核。模拟器测试只在手动运行 iOS CI 时执行 |

日常 CI 仅有 contents:read，不对外部 PR 暴露签名密钥。不要改成 pull_request_target 执行外来代码。GitHub 托管的 macOS 机器按运行时可用镜像选择 iPhone，不固定 UDID。模拟器 ZIP 和 xcresult 保留 7 天，模拟器包不能安装到真机。不要把真实用户局面、凭据或私有截图写进公开仓库的 artifacts。CI 不跑正式长训练。

## 开发者需要遵守的路径

根目录使用 Package.swift，App 工程为 iOS/Starwell.xcodeproj，scheme 名 Starwell，Build 及 Test Action 共享，单元与 UI 测试均选中。Release 产品名 Starwell.app。Debug 可用本地签名，CI 不写开发者团队。Release 信息来自构建设置 MARKETING_VERSION 和 CURRENT_PROJECT_VERSION，图标完整，无调试 entitlement。只包含一个主 App，不添加需第二套描述文件的 extension。

Models/value-v1.json 与 Models/manifest.json 加入 Copy Bundle Resources，置于 .app 根目录。模型不符合资格也需明确 eligible=false，不得删报告掩盖失败。训练完成后提交模型、清单、reports/evaluation.json 和 Markdown，不提交训练断点和临时二进制。校验按文件原始字节的 SHA-256 小写十六进制值。

报告字段与 ci/check.py 对齐。清单必含 sha256 和 eligible。evaluation.json 的 sha256 为同一模型摘要，runs 下 random、heuristic、network 各为 100 条数组，单条至少含 seed、lines、pieces、illegal、fallbacks 整数，另含 03 的评测信息。wish.verified 为独立穷举比对的实际局面数，wish.mismatches 为错误数。愿望对照评测与主动构造的边界用例分列。若重新登记不同留出区间，先在独立提交更新检查器并保留旧报告，禁止为过门槛修改既有测试。

## 一次性 Apple 准备

模拟器完全跳过此节。真机个人调试通过 Xcode 本地选自己的 Team 与唯一 Bundle ID，签名只作用于本机。要走 TestFlight，账户持有人需要具备相应 Apple Developer 资格与权限，在 App Store Connect 建立匹配的 App 记录，生成团队 API Key 和 App Store 分发配置。不要把任何凭据贴在聊天或提交到 Git。

在 GitHub 的 Settings → Environments → testflight 配置以下项目。部署分支允许 `main` 和 `feature/starwell-ios`。公开仓库不要将密钥降级为普通变量。名称大小写必须匹配。签名只写进 App 目标的 Release 配置，不从命令行传给 Swift 包目标。构建号用 UTC 时间 `YYYYMMDDHHMMSS`，避免和已上传的 1、2 重复。上传后描述文件和工程改动会清掉，仓库里不留 Team ID。

| 类型 | 名称 | 内容 |
|---|---|---|
| Variable | TEAM_ID | Apple 开发团队 ID |
| Variable | BUNDLE_ID | 与 App 记录及 profile 一致的唯一标识 |
| Secret | CERT_P12_B64 | Apple Distribution 证书及其私钥的 .p12，Base64 单行 |
| Secret | CERT_PASSWORD | 上述导出密码 |
| Secret | PROFILE_B64 | 匹配证书、团队与 App 的有效 App Store 描述文件，Base64 单行 |
| Secret | ASC_KEY_B64 | 获准上传构建的团队 .p8 私钥，Base64 单行 |
| Secret | ASC_KEY_ID | 对应 Key ID |
| Secret | ASC_ISSUER_ID | 同一团队 API Issuer ID |

可在受信任 Mac 用管道直接写入已经配置好分支限制的环境，不在命令行写入密钥值。命令中的路径均为示意，其他值通过安全输入框设置。

```sh
base64 < /path/to/signing.p12 | tr -d '\n' | gh secret set CERT_P12_B64 --env testflight
base64 < /path/to/app.mobileprovision | tr -d '\n' | gh secret set PROFILE_B64 --env testflight
base64 < /path/to/AuthKey.p8 | tr -d '\n' | gh secret set ASC_KEY_B64 --env testflight
```

## 发布与故障排查

1. 推送到 `main`、`feature/starwell-ios` 或 `feature/testflight-auto` 后，TestFlight 工作流直接签名、编译并上传，不等待模拟器测试。手动入口仍然可以选 verify 或 upload。
2. 仅签名步骤读取环境变量。脚本检查描述文件类型、有效期、团队和应用标识，在临时钥匙串导入证书，只给 App 目标签名，archive 后校验签名与模型，再通过 xcodebuild -exportArchive 的 upload 目的地上传。失败自动清理临时文件和工程里的签名改动。GitHub 托管 runner 销毁后不复用。
3. 以 App Store Connect 处理状态为准。上传成功仅代表提交构建。核对构建号、合规问题、可用状态与测试组配置。不要将页面显示 Processing 记为已发布。出现错误先检查证书、profile、Bundle ID、版本号和 API 权限。重新提交之前核对是否已经收到构建。
4. 出现回归时停止分发问题构建，回到已验证提交或模型并使用新构建号，重新验收。证书或私钥泄露立即撤销、轮换并清查日志。不要上传钥匙串、描述文件、签名归档或完整环境变量。CI 不会自动创建 App 记录、改 Apple 权限或发布商店。

参考 [GitHub 的 Xcode 签名说明](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications)、[macOS 26 镜像](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md)、[Apple 上传构建说明](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)。
