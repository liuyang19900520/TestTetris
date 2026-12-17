# 状态

分支 `feature/starwell-ios`。本文件描述该分支上已经跑过的检查。模型数字在训练导出后更新。

一句话：可以启动，自动可玩（当前是标明的规则助手），学习是否有效要等 300000 步评测，尚未在真机验证，TestFlight 未处理。

## 环境

本机是 macOS，Xcode 26，Swift 6.3。模拟器使用当时可用的 iPhone 17。真机型号、系统、电量和 10 分钟 / 30 分钟采样没有测量。

## 已通过

- `python3 ci/check.py`：链接、36 次随机抽取、8 个规则样例。
- `swift test`：StarCore、StarAI、StarTrain。
- `swift run -c release StarTrain smoke --steps 2048 --output artifacts/smoke`：更新次数大于 0，预测改变，数值有限，续训状态一致。
- `xcodebuild test`：StarwellTests 与 StarwellUITests 在 iPhone 17 模拟器通过，包含准备、手动、自动、愿望、暂停、结束六张截图。损坏权重和缺失权重都显示「规则助手」。

## 尚未通过

- 300000 步 TD 训练、holdout 对比、愿望独立枚举和 `python3 ci/check.py --release`。
- 真机推理耗时、10 分钟连续运行、30 分钟内存、飞行模式与 TestFlight。这些不能用模拟器数字代替。

## 下一条命令

```sh
swift run -c release StarTrain train --steps 300000 --output artifacts/train
```

训练完成后再导出、评测并复制进 App。单一入口是 `bash scripts/bootstrap.sh`。
