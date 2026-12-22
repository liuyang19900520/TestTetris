# 00 · 交给其他 AI 的当前程序说明

本文描述 **2026-12-18** 仓库里已经能运行的程序。01 到 05 仍是规则和验收规格。两者冲突时：规则表、计分、踢墙和模型结构以 contracts 与 02、03 为准；手动按键以本文和 [decisions.md](decisions.md) 为准；是否做过以 [STATUS.md](../STATUS.md) 为准。

评审或修改时不要把仓库当成空设计重做。不要改固定种子、降低评测门槛、替换成脚本演出，或删掉失败测试来宣称通过。不要把 Team ID、证书、描述文件、API 私钥、绝对路径或真实用户数据写进 Git。

## 从首页查看离线 AI

主游戏画面左下角的「AI 成长中心」可在开局前直接打开，不需要先暂停或结束一局。里面可查看并切换「自动玩时学习」，查看训练指标，进入「从零培养」或「同题对战」。所有用户使用同一入口，不需要账号或网络。

## 程序是什么

星格（Starwell）是竖屏、离线、简体中文的 iPhone 落块游戏。棋盘 9×16。下落块是七种经典四格块：I 长条、O 方块、T 丁字、J 左钩、L 右钩、S 右阶、Z 左阶。自动玩默认在手机上继续真实 TD 学习。内置权重只读，损坏时回到这份权重。没有联网上传。

玩家可以手动玩、让本地价值网络自动玩，或用「心想事成」把当前块换成规则允许的另一块。没有登录、联网对局或应用内购买。

## 现在的手动键

| 键 | 行为 |
|---|---|
| 左 / 右 | 移一格。按住 180 ms 后每 65 ms 重复 |
| 下 | 降一格。按住每 45 ms 重复 |
| 上 | 顺时针转 90°，一次触摸只转一次 |
| A | 与上相同，顺时针转一次 |
| B | 快速下降：落到当前姿态的最底并锁定，不连发 |
| 自动玩 | 从当前局面规划，再按交还手动 |
| 心想事成 | 本回合换一次当前块 |
| START | 暂停、继续，或结束后开新局 |

逆时针没有单独的键。连续顺转可以回到原姿态。自动规划内部仍会使用左、右、顺转、逆转和硬降。界面自动化 ID 没有改名：`pad.drop` 现在是旋转，`turn.ccw` 现在是快速下降。改 ID 时要同时改 `iOS/StarwellUITests/FlowUITests.swift` 和 [04](04-delivery.md)。

## 代码地图

| 路径 | 职责 |
|---|---|
| `contracts/rules-v1.json` | 规则权威。摘要 `7c832da54ab21c1721cebf1b6e6058fe694358477c20d05eef0141edf172a599` |
| `contracts/cases-v1.json` | 固定测试向量 |
| `Sources/StarCore/` | 棋盘、旋转、计分、随机、时钟、回放、按键方向。`rules-v1.json` 是契约的副本，测试按字节比较 |
| `Sources/StarAI/` | 29 维特征、993 参数网络、落点搜索、超时竞赛 |
| `Sources/StarLearning/` | 手机和命令行共用的 TD、Adam、考试、对战和从零培养 |
| `Sources/StarTrain/` | 命令行训练、导出、评测。入口 `swift run -c release StarTrain`。`learn-smoke` 跑从零短训 |
| `iOS/Starwell/` | SwiftUI 掌机。`GameStore.swift` 写棋盘，`LearningBridge.swift` 管训练，`GrowthCenterView.swift` 是成长中心、从零培养和同题对战 |
| `iOS/Starwell.xcodeproj` | 可直接打开的工程，共享 scheme `Starwell`。工程里不写 Team ID |
| `iOS/copy-model.sh` | 把 `Models/value-v1.json` 和 `Models/manifest.json` 拷进 App |
| `Models/value-v1.json` | 当前合格权重 |
| `Models/manifest.json` | 模型身份和评测摘要 |
| `reports/evaluation.md` | 留出评测的文字记录 |
| `ci/check.py` | 契约和发布证据 |
| `ci/ios.sh` | 包测试、模拟器 |
| `ci/distribute.sh` | 在 GitHub 的 macOS 上签名、编译并上传 |
| `.github/workflows/ios.yml` | 每次 push 只跑 Ubuntu 检查。模拟器要手动运行 |
| `.github/workflows/testflight.yml` | push 到 `main`、`feature/starwell-ios` 或 `feature/testflight-auto` 后上传，不跑测试 |
| `design/console.html`、`design/portrait.png` | 外观样稿，不是可玩的游戏 |

纯 Swift 包只依赖 Foundation。iOS 界面可以使用系统框架。不要把 UIKit 依赖加进 `StarCore`、`StarAI`、`StarLearning` 或 `StarTrain`。

## 持续学习现在怎么做

- 自动玩默认学习。一局里出战模型不变。新模型只有通过标准考试后，从下一局开始使用。
- 样本只来自自动玩成功锁定。手动、心想事成、超时回退、回放、考试和对战不进批次。
- 查看 AI 里进入成长中心。曲线的纵轴是固定考试平均消行，横轴是训练放置次数。内置模型的历史曲线读 `Models/manifest.json` 的 `validation`。
- 从零培养有独立档案。前 100000 步显示「规则助手正在教学」。考试时不用示范和探索。
- 同题对战用相同种子。可以暂停、逐块、快进和重播。不写成绩。
- 快速考试种子 `6100000` 起 8 局，标准考试 `6200000` 起 32 局，独立验收 `6300000` 起 100 局。不要改这些区间去和旧评测重叠。
- 2026-12-18 的 2048 步从零短跑没有超过内置模型。数字在 `reports/learning.md`。界面截图在 `reports/screenshots/`。

## 模型和规则，改之前先看

- 模型 ID `value-v1-300000-225000`。训练 300000 步，选用第 225000 步。结构 Dense(29,32) ReLU Dense(32,1)。
- 权重 SHA-256 `0671507a87901794798cf8ad2972f4d1b79a8263b0eec62ff0214a280a27df22`。
- 产生这套权重的源码提交是 `4888141a94564e64380c0a63be6b3009decd95d3`。之后改过的是掌机、按键和交付，不是这套权重的训练代码。
- 留出 100 局平均消行：网络 125.41，规则助手 87.06，随机 0.16，门槛 69.65。愿望穷举 120 局，不一致 0。
- 这些数字来自 Mac 的 Release 命令行，日期记在 `reports/evaluation.md`。不是 iPhone。
- 前 100000 次放置沿启发式动作做真实 TD。不要删掉这段预热，否则早期验证消行会接近 0。
- 改块形、棋盘或特征维数就必须升规则版本并重新训练。旧的八种块权重不能拿回来用。
- 只改按键、文案或界面时，不要重训，也不要改 `contracts/`。

## 已经核实的事

- 本机 `swift test` 41 项通过。其中 Core 13、AI 10、Train 4、Learning 14。
- 模拟器上准备、手动、许愿、自动、暂停后继续、重开曾经通过。
- App Store 记录名是「星格 Starwell」，因为单独的「星格」已被占用。套装 ID `game.starwell.play`。手机上的显示名是「星格」。图标已去掉透明通道。
- 构建 1.0 (1) 曾装到账户持有人的 iPhone 16。构建 1.0 (2) 在 2026-12-17 16:33 上传，当晚 App Store Connect 仍显示「正在处理」。处理完成前，手机上的 TestFlight 不会出现这个更新。
- Apple 来信 ITMS-90725 说交付成功，并提醒从 2027 年 4 月起要使用 iOS 27 SDK。当前机器是 Xcode 26.5。现在重传不会消除这句提醒。

## 还没有核实的事

- iPhone 上的自动 1000 次和愿望 200 次 p50/p95。
- 连续 10 分钟、30 分钟内存、飞行模式冷启动、锁屏、低电量和打断音频。代码会在后台、严重过热和低电量时暂停训练，真机没有测。
- 本机学习是否超过内置模型。2048 步从零短跑没有证明。
- 构建 1.0 (2) 是否已经在手机上可更新。以 App Store Connect 的构建状态为准，不要把「正在处理」写成已安装。

## CI 的实际状态

`ios.yml` 会在每次 push 上运行。此前 GitHub 的 macOS 上，`testPlanRaceUsesBackupWithoutWaitingOutThePrimary` 会到约 0.38 秒，因为阻塞搜索占住协作线程池，超时计时排不上。计算和计时改到独立队列后，同一次运行降到 0.203 秒。两边被放弃的搜索各睡 300 毫秒，所以断言改为小于 250 毫秒，仍然能证明调用方没有等搜索结束。不要删这个测试。GitHub 模拟器上，样本计数和模式文字会比本机晚一拍，测试改成等到结果出现，不改游戏规则。

`testflight.yml` 在本仓库 push 到 `main`、`feature/starwell-ios` 或 `feature/testflight-auto` 后直接签名、编译并上传，不等待模拟器。fork 的 pull request 不会上传。签名密钥在 GitHub 的 `testflight` 环境里，不在仓库里。`ci/distribute.sh` 只给 App 目标写描述文件。已经在 TestFlight 里的 1.0 (1) 和 1.0 (2) 是更早的构建，没有这次的持续学习。

## 建议的评审顺序

1. 读本文、[STATUS.md](../STATUS.md) 和 [decisions.md](decisions.md)。
2. 跑 `python3 ci/check.py --release` 和 `swift test`。
3. 对照 02 看旋转、踢墙、计分和锁定是否仍由 `StarCore` 单独决定。
4. 对照 03 看自动玩和心想事成是否仍用同一网络，愿望是否会多扣次数。
5. 打开 `iOS/Starwell.xcodeproj`，在模拟器里看上、A、B、下是否符合本文的键位。
6. 改完只提交和任务有关的文件，更新 STATUS.md，写明命令、通过项和没测的项。

## 最小复现

在仓库根目录：

```sh
python3 ci/check.py --release
swift test
```

模拟器：用 Xcode 打开 `iOS/Starwell.xcodeproj`，scheme 选 `Starwell`。需要发布证据时再跑 `bash ci/ios.sh`。训练命令见 [04](04-delivery.md)。当前权重已经合格，评审界面或键位时不要重新训练。
