# 本机持续学习短跑

日期：2026-12-18。机器：macOS，Xcode 26.5（17F42），Swift 6.3.2。这不是 iPhone 上的耗时或消行成绩。

命令：

```sh
swift run -c release StarTrain learn-smoke --steps 2048 --output artifacts/learn-smoke
```

从随机权重开始，前 100000 步仍由规则助手示范。2048 步之后：

| 项 | 结果 |
|---|---|
| 更新次数 | 31 |
| 有效样本 | 2040 |
| 空盘、预告 I 的预测 | 0.05193108 → 0.07634018 |
| 保存后再训练 32 步 | 与连续训练的权重、步数、探索随机流一致 |
| 2 局快速考试平均消行 | 0.5 |
| 非法路径 | 0 |
| 是否超过内置模型 | 否 |

内置模型留出平均是 125.41 行。这次短跑仍在示范阶段，不能说明本机模型变强，也不能说明超过内置模型。真机上的自动 1000 次耗时、10 分钟和低电量暂停都还没有测。

同一天还跑过：

```sh
python3 ci/check.py --release
swift test
swift run -c release StarTrain smoke --steps 2048 --output artifacts/smoke
bash ci/ios.sh --require-app
```

`check.py --release` 通过，网络留出证据仍是 125.41。`swift test` 41 项通过。smoke 发生 32 次更新。`ci/ios.sh --require-app` 退出码 0，iPhone 17 Pro 模拟器（iOS 26.5）上 13 项测试通过。随后又单独通过了成长中心界面测试和学习桥的样本测试。
