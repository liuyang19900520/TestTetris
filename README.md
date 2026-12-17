# 星格 · Starwell

一款用来学习强化学习的 iPhone 离线落块消除游戏。首版只回答两个问题：给定一个块，怎样放更好？如果还能选择块形，应该要哪一块？

**当前交付：** 规则内核、训练器和 iPhone 掌机可以在本机运行。自动玩与心想事成已接通。正式价值网络以 `Models/value-v1.json` 为准；文件不存在或未达门槛时，界面使用标明的规则助手，不把启发式称作已训练模型。复现命令见 [STATUS.md](STATUS.md)。仓库地址沿用 TestTetris，产品名称、图形与声音独立设计。

## 给 Grok Build 的启动指令

> 请直接在本仓库实现 Starwell。先读 AGENTS.md 和下方五份文档，按依赖顺序持续实施到可以运行、测试和离线自动玩。请实际训练并打包小型价值网络，生成可复核的基线对比，验证「心想事成」确实选择并换块。使用默认选项，不需要我逐阶段确认。不要只给方案、伪代码、演示动画或假模型。某个平台缺失时完成可执行部分并明确列出未验收项。使用开发分支并提交，保留复现命令和测试记录。无需外部服务、账号、密钥或付费算力。

## 掌机外观

[可点击样稿源码](design/console.html) · 下载后在浏览器打开，演示按键和状态切换。

![星格手机掌机样稿](design/portrait.png)

## 阅读顺序

| 文件 | 落地问题 |
|---|---|
| [01 · 产品与交互](docs/01-product.md) | 首次打开、单手操作、AI 接管、换块、离线和中断恢复 |
| [02 · 规则与工程](docs/02-engine.md) | 块形坐标、随机流、时钟、合法路径、持久化和模块边界 |
| [03 · 端侧智能与训练](docs/03-learning.md) | 如何给落点打分、学习未来回报、评估选块、导出并核验权重 |
| [04 · 实施与验收](docs/04-delivery.md) | 工具链、里程碑、自动命令、固定测试、证据与失败处理 |
| [05 · iOS CI/CD](docs/05-operations.md) | 自动检查、模拟器、模型发布门槛和可选 TestFlight |
| [规则数据](contracts/rules-v1.json) · [测试向量](contracts/cases-v1.json) | 直接读取的版本化输入，防止训练和手机两套规则漂移 |

## 实验主线

先让随机策略、手写启发式和训练后的策略在完全相同的序列上玩。比较每局消行数、失败原因和决策耗时。再固定一组局面，单独检验换块能否提高结果。两个实验分开，避免把特殊能力误算为模型进步。

首版用纯 Swift 共享游戏内核与小网络，训练在开发机或构建环境完成一次。发布包含权重，手机只做推理。首次启动没有模型下载、训练等待或联网验证。系统签名和真机安装仍按 Apple 的开发流程处理。

## 参考材料

- [Sutton 与 Barto，Reinforcement Learning 第 6 章](https://www.andrew.cmu.edu/course/10-703/textbook/BartoSutton.pdf#page=159) 介绍时序差分与动作后状态。本项目的特征、参数和阈值均为首版实验设定。
- [SwiftUI Canvas](https://developer.apple.com/documentation/swiftui/canvas) 和 [ScenePhase](https://developer.apple.com/documentation/swiftui/scenephase) 用于画布与生命周期。
- [Apple 测试指南](https://developer.apple.com/documentation/xcode/running-tests-and-interpreting-results) 用于模拟器与设备验收。
