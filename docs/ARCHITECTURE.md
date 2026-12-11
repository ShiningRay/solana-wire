# Solana::Wire 架构方案

**状态**：定稿（M0 基线随本文档建立）
**gem**：`solana-wire`（Ruby >= 4.0，MIT）
**来源**：代码与测试资产抽取自 exchequer 生产实现；模式先例为 eth-native。

## 1. 定位与动机

Ruby Solana 生态薄：`solana_rpc_ruby`、`solana-studio`、`solana-ruby-web3js`
等候选全部 tx-centric（RPC 包装 + 出账签名），**没有任何 gem 提供块扫描解析层**
（getBlock 全量结果 → 转账/事件结构，含 Token-2022、skipped slot、版本化交易分类）。
exchequer 在生产中自研了这一层（`lib/client/solana.rb` 1065 行 + protocol 层 + 真主网
黄金 fixture 84K），踩过并修复过真实主网坑。caishenye 又重复实现了一个最小
Solana transport（Net::HTTP + base58 地址规则）。

`solana-wire` 把纯逻辑层抽成公共 gem：

1. 解析层填补 Ruby 生态空白，对外发布有独立价值；
2. exchequer 与 caishenye 共用一套，消除重复建设；
3. 纯逻辑层独立成库后可用 fixture 黄金集严格回归，与宿主框架解耦演进。

## 2. 非目标

- 不做钱包、UI、密钥管理/托管（SigningKey 仅内存态包装，不落盘）。
- 不做 Anchor IDL 全家桶、不做程序客户端生成器。
- 不做链上数据索引/存储。
- **不替代宿主的限流与 node failover**：exchequer 的 `Client::Base`（Node 限流、
  node migration、多节点超时分级）是框架资产，留在宿主；gem 只定义传输接口。
- prefetch/watchdog 等扫描编排逻辑留在宿主（exchequer 侧），gem 不做多进程调度。

## 3. 分层架构

```
┌────────────────────────────────────────────────────────┐
│ 宿主适配层（exchequer Client::Solana / caishenye）        │
│ 限流 · node failover · 扫描编排 · 缓存/日志实现注入        │
└───────────────────────┬────────────────────────────────┘
                        │ 注入 Transport / Cache / Logger / Clock
┌───────────────────────▼────────────────────────────────┐
│ Solana::Wire（纯逻辑，无 Rails 依赖）                     │
│                                                        │
│  Wire::Parser        块/交易解析（strict、Token-2022）     │
│  Wire::Message       legacy + v0 versioned 序列化         │
│  Wire::Instructions  System/SPL/Token-2022/ATA/CU 构建器  │
│  Wire::Codec::Borsh  二进制编解码原语                     │
│  Wire::Addresses     base58 校验、PDA/ATA 推导            │
│  Wire::Signing       Ed25519 签名/验签                   │
│  Wire::Transport     接口 + 默认 Net::HTTP JSON-RPC       │
└────────────────────────────────────────────────────────┘
```

依赖方向自上而下单向：Parser → Message/Instructions → Codec/Addresses/Signing；
Transport 独立，被宿主注入或直接使用。无反向依赖、无全局状态。

### 3.1 Codec::Borsh（M1）

- 原语：u8/u16/u32/u64/i64、bool、pubkey（32 字节）、option、vec、string、
  常量前缀（指令 discriminant）。
- 只做小端显式编码，不做反射式 schema DSL（指令构建器手写布局，数量有限）。

### 3.2 Addresses（M1）

- base58 编解码 + 32 字节长度校验（对齐 caishenye 已验证规则：非规范形拒收）。
- PDA 推导（find_program_address，seeds + program id，逐 bump 尝试）。
- ATA 推导（常规 Token 程序与 Token-2022 两套 program id）。

### 3.3 Instructions（M1）

无状态 `.build` 方法，产出原始指令（program_id、accounts、data bytes）：

| 模块 | 指令 | 来源（exchequer 已实战） |
|---|---|---|
| System | transfer | solana.rb `system_transfer_instruction` |
| SPL Token | transfer / transfer_checked | solana.rb `spl_transfer_instruction` / `transfer_checked_instruction` |
| Token-2022 | transfer_checked（带 extension 感知） | protocol/token2022.rb + mint_extension_denials |
| ATA | create（含 idempotent 变体） | solana.rb `create_ata_instruction` |
| ComputeBudget | limit/price | 常量 + Borsh |

### 3.4 Message + Signing（M2）

- legacy 消息与 v0 versioned 消息序列化（header、静态 account keys、
  address lookup tables、recent blockhash）。
- 1232 字节 wire 上限检查（exchequer 实测边界）。
- Ed25519 签名/验签（`ed25519` gem，exchequer `signer/ed25519.rb` 同源），
  签名验证用常量时间比较。

### 3.5 Parser（M3，核心资产）

输入为 getBlock/getTransaction 的 jsonParsed JSON（本地 JSON，不触网）：

- 转账抽取：SOL system transfer、SPL/Token-2022 transfer/transfer_checked、
  mint/ATA 余额配对（exchequer `process_transaction` 425–546 行逻辑）。
- strict 模式 fail-closed：未知 program、未知指令布局、未知 Token-2022
  extension 一律拒收并归因（对齐 exchequer strict 校验语义）。
- skipped slot / 版本化交易分类：`SkippedSlot`、`maxSupportedTransactionVersion`
  需要 v1 回退等已实战语义（exchequer `classify_block_error`、prefetch 降级路径）。
- 输出结构化对象（Transfer/Event/Skip），不含 IO 与日志副作用。

### 3.6 Transport（M4）

- 接口：`request(method, *params) → parsed JSON result`，可注入于 Parser 之外的
  任何读取路径。
- 默认实现 `Transport::NetHttp`：最小 JSON-RPC 2.0（对齐 caishenye 已验证的
  Net::HTTP 方案），可配超时、重试（幂等方法）、commitment 预设。
- 宿主可整体替换为自己的传输（exchequer 注入 httpx + Base 限流那套）。

### 3.7 注入接口

| 接口 | 用途 | 宿主实现 |
|---|---|---|
| `cache` | 块/账户/mint 只读缓存（fetch/read 语义） | exchequer: Rails.cache 包装 |
| `logger` | 结构化日志 | exchequer: Rails.logger 包装 |
| `clock` | 单调时间（重试/超时） | 测试可注入假时钟 |
| `transport` | RPC 传输 | 见 3.6 |

gem 内零 `Rails.*`、零 ENV、零全局状态。

## 4. 目标 API 草图

```ruby
require "solana/wire"

# 解析（M3）
parsed = Solana::Wire::Parser.parse_block(block_json, strict: true)
parsed.transfers  # => [#<Wire::Parser::Transfer …>]
parsed.skipped    # => [{slot:, reason:}]

# 指令（M1）
ix = Solana::Wire::Instructions::SPLToken.transfer_checked(
  source:, mint:, destination:, authority:, amount:, decimals:)

# 消息与签名（M2）
msg = Solana::Wire::Message.build(instructions: [ix], payer:, recent_blockhash:)
tx  = Solana::Wire::Transaction.new(msg).sign(signing_key)  # → wire base64

# 传输（M4）
rpc = Solana::Wire::Transport::NetHttp.new(endpoint, logger:, timeout:)
rpc.request("getBalance", pubkey, commitment: "confirmed")
```

## 5. 集成边界

- **exchequer**：`Client::Solana` 保留 `Client::Base` 继承（限流、node failover、
  Platform/Node 模型），内部改调 `Solana::Wire` 的 Parser/Instructions/Message；
  Rails.cache/Rails.logger 经注入接口适配。
- **caishenye**：删除自写 transport 与 base58 地址规则，改用 gem 默认
  Transport + Addresses；adapter 层保持 ChainFamily 接口不变。

## 6. 正确性与安全契约

1. **fixture 黄金集**：`fixtures/` 已入库（来自 exchequer 真主网数据：多跳路由
   getBlock、Raydium swap、skipped slot error、Token-2022 mint account、
   legacy/NFT/fungible metadata base64）。M3 起所有解析行为以 fixture 快照
   差分为验收口径；新增主网形态先补 fixture 再改代码。
2. **strict fail-closed**：解析器遇到无法归因的字节/JSON 一律拒收，宁缺不误；
   非严格模式须在返回结构中显式标注 `unknown` 项。
3. **解析器不执行指令、不触网**：Parser 是纯函数层；触网仅限 Transport。
4. **签名安全**：SigningKey 不序列化、不落日志；验签常量时间比较；
   私钥材料不进入异常消息。
5. **已知坑回归**：以下实战教训必须有对应用例守门——
   - `maxSupportedTransactionVersion` 未指定时含 v0 交易块整体失败，需 v1 回退；
   - 原生交易零余额配对死循环（nebux-test2 实证）；
   - owner ATA 推导是解析热路径大头（exchequer 微基准实证），实现须缓存友好；
   - 1232 字节消息上限。
6. **JSON 数值精度**：lamport/u64 一律按十进制字符串处理为 BigDecimal/整数，
   禁 Float 路径（exchequer json 列吞 BigDecimal 教训）。

## 7. 性能口径

- 基准：单 fixture（多跳 getBlock）解析耗时与对象分配数，逐里程碑记录。
- exchequer 侧已知结论：正常交易 JSON/BigDecimal 解析非瓶颈，owner ATA 推导
  才是热点——gem 实现 ATA 推导须支持按 (owner, mint) 缓存。
- 不预设性能倍数，M5 出基线数据后再谈优化。

## 8. 发布边界

- 源码：GitHub `ShiningRay/solana-wire`（公开，MIT）。
- 分发：RubyGems 正式发布在 M5（首发注意 OIDC 需 owner 账户数字 ID）；
  M0–M4 仅 `gem build` 本地验证。
- 版本：0.1.0.pre 起步；M1–M4 每里程碑升 -pre 版本号；M5 发 0.1.0 正式版。
- 兼容：Ruby >= 4.0；CI 双平台（ubuntu-latest + macos-latest）矩阵守门。
