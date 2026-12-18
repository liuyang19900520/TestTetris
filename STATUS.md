# 状态

分支 `feature/starwell-ios`，规则版本 2。下落块是七种经典四格块：I 长条、O 方块、T 丁字、J 左钩、L 右钩、S 右阶、Z 左阶。

一句话：可以启动，自动可玩。自动玩默认继续真实 TD 学习，内置模型仍是只读回退。本机短跑还没有证明超过内置模型。真机耗时未测。

## 模型

`Models/value-v1.json`，`value-v1-300000-225000`。训练 300000 步，选中第 225000 步，结构 29-32-1。源码提交 `4888141a94564e64380c0a63be6b3009decd95d3`。留出 100 局：价值网络平均 125.41 行，规则助手 87.06 行，随机 0.16 行，门槛 69.65。愿望穷举 120 局、不一致 0。`python3 ci/check.py --release` 已通过。

决策耗时来自同一台 Mac 的 Release 命令行，不是 iPhone：网络单步 p95 1.113 ms。真机 p50/p95、10 分钟和 30 分钟内存没有测量。

2026-12-18 的从零短跑：`swift run -c release StarTrain learn-smoke --steps 2048 --output artifacts/learn-smoke`。31 次更新，预测从 0.05193108 变为 0.07634018，2 局快速考试平均 0.5 行。没有超过内置模型。记录在 `reports/learning.md`。

## 已通过

- 契约检查、`swift test` 41 项。其中 Core 13、AI 10、Train 4、Learning 14。
- 模拟器单元测试与界面测试。准备、手动、许愿、自动、暂停后继续自动、重开、成长中心、从零培养和同题对战都通过。`bash ci/ios.sh --require-app` 退出码 0，iPhone 17 Pro 模拟器 iOS 26.5 上 13 项通过。
- Release 模拟器构建成功。`StarTrain smoke --steps 2048` 发生 32 次更新。
- 自动玩样本、权重改变预测、权重改变合法落点、关闭学习后权重不变、保存续训一致、退步不替换最佳、通过标准考试后下一局出战、同种子一致、愿望回放考试不进批次，都有自动测试。
- 商店图标已去掉透明通道。App Store 名称「星格」已被占用，记录名是「星格 Starwell」，套装 ID `game.starwell.play`。构建 1.0 (1) 曾装到账户持有人的 iPhone 16（iOS 27.2.1）。构建 1.0 (2) 于 2026-12-17 上传后仍在处理。这次没有再上传 TestFlight。
- 上方键和 A 都顺时针转一次。B 快速下降并锁定。下键仍逐格软降。

## 尚未通过

- 真机推理耗时、连续 10 分钟、30 分钟内存、飞行模式、锁屏、低电量和打断音频。
- 本机学习模型相对初始版本的长期进步，以及是否超过内置模型。短跑没有证明这两件事。
- 真机上的后台、过热和低电量暂停。代码会暂停，设备上未测。

## 下一条命令

```sh
python3 ci/check.py --release
swift test
swift run -c release StarTrain learn-smoke --steps 2048 --output artifacts/learn-smoke
```

推送到 `main` 或 `feature/starwell-ios` 且 iOS CI 成功后，会自动签名上传 TestFlight。真机耗时仍待测。持续学习这一版正在另行上传，处理完成前 TestFlight 里还是旧构建。
