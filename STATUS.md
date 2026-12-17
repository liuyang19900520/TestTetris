# 状态

分支 `feature/starwell-ios`。方块已改为七种经典四格块，规则版本 2，网络输入 29 维。

一句话：可以启动，自动可玩。针对新形状的 300000 步网络还在训练前，学习是否有效尚未用新规则复测。尚未在真机验证，TestFlight 未处理。

## 已通过

- `python3 ci/check.py`：七种四格块、36 次随机抽取、8 个规则样例。
- `swift test`：StarCore、StarAI、StarTrain，21 项。

## 尚未通过

- 按新形状重新训练、导出、holdout 和 `python3 ci/check.py --release`。上一版八种块的权重已作废。
- 真机推理耗时、10 分钟连续运行、30 分钟内存和 TestFlight。

## 下一条命令

```sh
swift run -c release StarTrain train --steps 300000 --output artifacts/train
```
