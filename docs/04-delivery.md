# 04 · 从空仓库到可验证交付

## 无人值守顺序

从 README 的指令开始。默认选最短可复现的本地方案。每个阶段有结果就提交、记录再继续。不要要求用户手建工程、复制权重或先学 Python。Apple 账号与实体设备是最后才需要的外部条件。CI 和发布配置详见 [05](05-operations.md)。

| 顺序 | 必须产生的文件或能力 | 过关条件 |
|---|---|---|
| M0 | 工具链记录、STATUS.md、根 Package.swift、共享规则加载 | swift test 可执行实际测试，保留现有契约预检 |
| M1 | Sources/StarCore、Tests/StarCoreTests、固定种子无头快进 | 8 个样例、36 次抽取、重放和不变量通过 |
| M2 | Sources/StarAI、StarTrain、随机和规则策略 | 所有自动路径能按键逐步重放，愿望不偷抽，smoke 命令可用。M0–M2 一起推送，避免不完整工具在远端运行 |
| M3 | iOS/Starwell.xcodeproj、共享 scheme、App、测试目标、原创图标 | 先跑无模型的手动和规则模式，预览和触控与设计一致 |
| M4 | 真正的 TD 更新、训练、断点与模型打包 | 训练结果和质量判断可复核，端上加载测试能区分网络和降级 |
| M5 | 评测、回放、性能、无障碍与发布准备 | 检查通过或逐项记录具体阻塞。提交状态、截图、报告与下一条复现命令 |

### 实现这些命令

下面列出的 swift run 子命令是待实现的接口。解析失败应非零退出，并打印缺失参数。默认路径以仓库根目录为基准，目录自动创建，smoke 独立目录不覆盖正式产物。

```sh
python3 ci/check.py
swift test
swift run -c release StarTrain smoke --steps 2048 --output artifacts/smoke
swift run -c release StarTrain train --steps 300000 --output artifacts/train
swift run -c release StarTrain train --resume artifacts/train/latest --steps 300000 --output artifacts/train
swift run -c release StarTrain export --checkpoint artifacts/train/best --output Models
swift run -c release StarTrain evaluate --model Models/value-v1.json --output reports
python3 ci/check.py --release
bash ci/ios.sh --require-app
```

首次训练与续训二选一。steps 为目标累计放置数。smoke 必须检查更新次数大于 0、预测随训练改变、无非有限值、随机状态可恢复，并写入 summary.json。evaluate 生成清单及有资格标记，失败允许保存结果但返回非零。补充 scripts/bootstrap.sh 作为单一入口：根据源码与模型哈希跳过有效步骤，自动续跑，生成报告并在 Mac 上启动模拟器，Linux 下精确告知未运行的 iOS 项。不得为修复普通构建而删除用户的系统级缓存或改全局签名配置。

### 固定向量与测试

读取 [cases-v1.json](../contracts/cases-v1.json)。rows 的键为 0–15 行号，未列为空。每例重置全部计数并指定当前、预告，按给出的离散指令执行，无重力。expect 只断言出现的字段。wish 使用恒零价值的测试替身，仍计算真实即时奖励，按 03 的形状顺序破平。零估值只用于确定结果，不得打入生产模型。rngDelta 从给定手牌后开始计数。ci/check.py 使用独立集合表示验证样例，在 Swift 中必须再次跑同一份输入。

| 编号 | 必测情景 | 成功判定 |
|---|---|---|
| R01 | 每种形状连续旋转四次、左右边界与顶端冲突 | 点集、姿态恢复，越界无效，失败不污染状态 |
| R02 | 单、双行，同时压行、有悬空格、贴底硬降、出生失败 | 得分与表一致，保留行相对顺序相同 |
| R03 | 100 个种子各 500 个随机输入，含连按、暂停 | 无重叠、无越界，每次锁定前后格数差等于块大小减 9k，锁定层无满行 |
| R04 | 以 30/60/120 Hz 驱动同一时戳输入及回放 | 锁定点、预告、局终分数逐步一致 |
| A01 | 从人工靠墙、接地、下落途中开启 AI | 每条规划从实际姿态开始，可逐键重放，预览与执行一致 |
| A02 | 正在规划时立刻关闭、暂停、重开、换块、切后台各 50 次 | 过期结果全部丢弃，无重复落块，无无故扣次数 |
| A03 | 无网冷启动，分别测试正式权重、损坏权重、缺失权重 | 能正常开局。正式能观察模型 ID，异常只启用有标识的规则助手 |
| A04 | 快速切换倍率及 20 局连续跑分 | 同种子无手动干预时各倍率结果相同，前台运行才继续，记录有界 |
| W01 | 一个明显缺口、两行缺口和当前已是最佳 | 消行优先、预告不变、愿望次数只增加一次 |
| W02 | 人工低位换块、按两次、换后重启 App、无可出生形状 | 换形回出生点，不能重复，失败可回滚，重启不刷新次数 |
| W03 | 自动中许愿、旧规划在返回后到达 | 只执行新路径，计入愿望类，下一块自动不再许愿 |
| W04 | 全部下一步失败、立即得分与存活冲突 | 存活优先。无解时正常结束，不能无限刷新 |
| T01 | 人工构造一次 TD 转移、失败、截断与断点续训 | 标签与手算一致，终局不接下局，同工具链同配置对齐 |
| T02 | 100 个以上愿望局面，用独立枚举器对照最优元组 | 不只验证返回合法，验证没有更高优先级组合 |
| U01 | 从冷启动按 A、上下左右、自动、愿望、暂停、继续、重开 | 元素可触达且可断言状态，含快点与长按取消 |
| U02 | 375×667、390×844、430×932，浅色与深色、减少动态 | 无裁切、无触摸重叠。以实际可用模拟器加固定尺寸布局测试覆盖 |
| U03 | 冷启动恢复、损坏存档、结束时重复切后台 | 不重复写最佳分，存档隔离，成绩留存 |

自动化 ID 使用 board、hud.score、hud.lines、hud.mode、hud.next、hud.policy、pad.left、pad.right、pad.soft、pad.drop、turn.cw、turn.ccw、action.auto、action.wish、action.start、menu.resume、menu.restart、result.retry。Debug 测试启动参数支持 --seed、--fixture、--reset-save、--model-mode 和 --disable-animations。Release 不响应造局参数。UI 测试读取状态事件而非固定睡眠，输出准备态、手动、自动、愿望、暂停、结束 6 张截图到 xcresult。

### 性能和交付证明

在 Release、固定设备上记录机型/系统/电量状态和工具链。热身 100 次，采集自动 1,000 次、愿望 200 次，输出 p50/p95/max。目标自动 p95 ≤ 20 ms，愿望 ≤ 80 ms，控制反馈 ≤ 1 帧，60 Hz 下连续 10 分钟无主线程推理卡顿，30 分钟后无持续内存增长。模拟器数据单独列示。真机缺失可标待测，不能填写推测值。检查飞行模式下冷启动、锁屏暂停、切后台、低电量和打断音频。

提交的 STATUS.md 必须给出可以复现的命令、Git SHA、实际测试数量、训练总步数、模型摘要、三策略比较、CI 地址、哪些未通过、如何继续。一句话区分「可启动」「自动可玩」「学习有效」「已在真机验证」「TestFlight 已处理」。后两项只能由实际证据确认。
