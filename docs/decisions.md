# 实现取舍

这些选择不改规则表、网络形状或验收门槛。

- 权重里的 `trainingSteps` 记完整训练跑完的放置数，`selectedStep` 记被选中的验证快照。这样可以保留「按验证消行挑选」同时让发布检查要求的 300000 步成立。
- 训练检查点用二进制属性列表，避免 JSON 把 Float32 转成十进制后再读回时走样。
- 搜索结果按锁定格集合排序后再比较。Swift 字典遍历顺序不稳定，不排序会让相同种子走出不同的平局。
- `Sources/StarCore/rules-v1.json` 是 `contracts/rules-v1.json` 的副本。包测试按字节比较，避免符号链接在资源包里失效。
- 应用目标使用 Swift 5 语言模式，包本身仍是 Swift 6。价值读数类型叫 `Readout`，避免和 Observation 框架同名后 `@Observable` 无法展开。
- Bundle ID 使用 `game.starwell.play`，工程不写 Team ID。模拟器构建允许 CI 传入 `CODE_SIGNING_ALLOWED=NO`。
- 音效在运行时合成短正弦波，会话使用 ambient，静音开关可以关掉声音。没有引入现成主机音效。
- 平局的指令序是左、右、顺时针、逆时针。
- 当前块不可许愿时，换块直接拒绝，不增加次数。
- 模型复制是可选的构建脚本。没有 `Models/value-v1.json` 时仍能编译，界面标明规则助手。
- A、B 在窄屏上并排放，保证 375×667 的 44pt 热区不重叠。样稿里的斜向错位只作为外观参考。
