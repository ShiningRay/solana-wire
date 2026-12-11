# Solana::Wire 架构方案

**状态**：契约修订完成；M0.1 验收资产待补，功能实现仍处于 M0

**gem**：`solana-wire`（Ruby >= 4.0，MIT）

**来源**：代码与测试资产抽取自 exchequer 生产实现；模式先例为 eth-native。

## 1. 定位与动机

Ruby Solana 生态的候选 gem 多为 tx-centric（RPC 包装 + 出账签名），本项目的
独立价值是块扫描解析层：将 getBlock/getTransaction 响应转换为可审计、可归因的
转账与事件结构，覆盖 Token-2022、skipped slot 和 legacy/v0/v1 交易读取。

exchequer 已有生产实现与真主网样本，caishenye 又实现了最小 Solana transport 和
base58 地址规则。`solana-wire` 抽出公共层，目标是：

1. 为 Ruby 提供独立的块/交易解析能力；
2. 让 exchequer 与 caishenye 共用协议实现，消除重复建设；
3. 用人工确认的黄金输出、协议不变量和宿主差分测试严格回归，而非只做代码搬迁。

## 2. 范围与非目标

### 2.1 0.1.0 范围

- System/SPL Token/Token-2022/ATA/ComputeBudget 指令构建；
- legacy/v0 出账消息构建、完整签名与序列化；
- getBlock/getTransaction 的 `jsonParsed` 成功结果读取，覆盖 legacy/v0/v1；
- SOL/SPL Token/Token-2022 转账抽取、归因和余额校验；
- JSON-RPC 错误纯分类、可注入 Transport 和默认 Net::HTTP 实现。

### 2.2 非目标

- 不做钱包、UI、密钥管理/托管；SigningKey 仅内存态包装，不落盘；
- 不做 Anchor IDL 全家桶、程序客户端生成器、链上数据索引/存储；
- **0.1.0 不构建 v1 message/transaction**，但必须能读取 v1 `jsonParsed` 交易；
- **0.1.0 不解析 raw `json`/base64 交易输入**；此类输入返回
  `UnsupportedEncoding`，不得猜测或静默降级；
- 不替代宿主的限流、node failover、prefetch/watchdog、扫描推进和多进程调度；
- 不让 Parser 自动获取 mint/account/ALT 数据；需要的上下文由调用方预取。

## 3. 分层架构

```text
┌──────────────────────────────────────────────────────────┐
│ 宿主适配层（exchequer Client::Solana / caishenye）         │
│ 限流 · failover · 扫描编排 · 上下文预取 · 持久化/去重         │
└───────────────────────┬──────────────────────────────────┘
                        │ value context / Transport / adapters
┌───────────────────────▼──────────────────────────────────┐
│ Solana::Wire                                             │
│                                                          │
│  Parser          纯 jsonParsed 解析、strict、余额校验        │
│  RPC::Classifier 纯 RPC 错误分类，不发请求、不推进 slot       │
│  RPC::Client     高层读取参数、版本协商、result/null 语义     │
│  Transport       JSON-RPC 传输、有界重试、超时、错误包装       │
│  Message         legacy + v0 出账序列化                     │
│  Instructions    System/SPL/Token-2022/ATA/CU             │
│  Codec           Borsh + Solana compact-u16（ShortVec）     │
│  Addresses       base58、PDA/ATA 推导                       │
│  Signing         Ed25519 签名与标准验签                      │
└──────────────────────────────────────────────────────────┘
```

约束如下：

- Parser 和 RPC::Classifier 不依赖 Transport，不执行 IO、日志或 sleep；
- RPC::Client 依赖 Transport 和 RPC::Classifier，但不依赖 Parser；
- Message 依赖 Codec/Addresses/Instructions 的值对象；Parser 不依赖 Message；
- cache/logger/clock/sleeper 由外层适配器注入，不使用 Rails 常量、ENV 或全局状态；
- 同一输入与 value context 必须得到相同解析结果，缓存有无、重复或并发调用均如此。

### 3.1 Codec::Borsh（M1）

- 原语：u8/u16/u32/u64/i64、bool、pubkey（32 字节）、option、vec、string、
  常量前缀；整数使用显式小端布局；
- vec/string 使用 u32 LE 长度；string 长度按 UTF-8 字节数而非字符数；
- 编码与解码均有黄金向量；非法 bool/option tag、截断、溢出和非预期尾随字节拒收；
- 解码在分配前校验长度与输入字节上限，不做反射式 schema DSL；
- 指令布局由构建器显式固定，不能因为“使用 Borsh”而推断所有 tag 都是单字节。

### 3.2 Codec::ShortVec（M2）

Solana compact-u16/shortvec 是独立编解码器，不属于 Borsh：

- 用于签名数、静态账户数、指令数、账户索引数、data 长度和 v0 ALT 数量/索引数；
- 必须覆盖 0、127、128、16383、16384、65535，以及截断、overlong、溢出；
- 例如 128 编码为 `80 01`，不是 Borsh u32 LE 的 `80 00 00 00`。

### 3.3 Addresses（M1）

- base58 编解码、32 字节长度校验和编码后往返校验，非规范形拒收；
- 通用 Pubkey 是任意 32 字节，不把 PDA 错判为非法地址；
- `create_program_address` 使用
  `SHA256(seeds || program_id || "ProgramDerivedAddress")`，校验 seed 数量/长度，
  并拒绝 on-curve 候选；
- `find_program_address` 将单字节 bump 作为最后 seed，按 255→0 尝试；
- ATA 使用同一个 Associated Token program，seeds 固定为
  `[owner, token_program_id, mint]`；Token 与 Token-2022 改变的是 token program id；
- ATA 缓存键至少为 `(owner, token_program_id, mint)`；若 ATA program 可配置，
  也必须纳入键。缓存命名空间需带布局版本，防止升级后误读旧值。

### 3.4 Instructions（M1）

无状态 `.build` 方法产出 `Instruction(program_id, accounts, data)`。每条指令必须用
独立黄金向量固定 data、AccountMeta 顺序和 signer/writable 标志：

| 模块 | 指令 | wire data 契约 |
|---|---|---|
| System | transfer | `02 00 00 00 || lamports_u64le` |
| SPL Token | transfer | `03 || amount_u64le` |
| SPL Token | transfer_checked | `0c || amount_u64le || decimals_u8` |
| Token-2022 | transfer_checked | 与 SPL 相同，program id 不同，另做 extension 政策校验 |
| ATA | create / create_idempotent | create 使用现网兼容的空 data；idempotent 为 `01` |
| ComputeBudget | limit / price | `02 || u32le` / `03 || u64le` |

所有金额在进入构建器时即为 raw-unit Integer；负数、超过 u64、decimals 超过 u8
一律拒绝。Token-2022 的 extension 政策与序列化分开：TransferChecked 布局不会因
extension 改变，但 0.1.0 默认拒绝 transfer hook、transfer fee、confidential
transfer 等影响转账语义或未识别的 extension；调用方必须显式提供 extension
元数据，未知值默认拒绝，不能靠静态白名单猜测。

#### 3.4.1 Token-2022 extension 支持矩阵（0.1.0）

政策对象只接受调用方显式提供的 extension 元数据；不在下表的名字一律按
未知 extension 拒绝（fail-closed），不维护静态猜测名单。

| extension | 0.1.0 政策 | 理由 |
|---|---|---|
| ImmutableOwner | 通过 | 不改变转账金额与可转移性 |
| MemoTransfer | 通过 | memo 要求由链上强制，成功转账即已满足 |
| MetadataPointer / TokenMetadata | 通过 | 纯元数据，不影响金额与语义 |
| GroupPointer / TokenGroup | 通过 | 纯分组元数据，不影响金额与语义 |
| TransferFeeConfig / TransferFeeAmount | 拒绝 | 到账金额被扣费，raw amount 不再等于声明金额 |
| TransferHook / TransferHookAccount | 拒绝 | 转账可能被外部程序改写语义 |
| ConfidentialTransfer(Mint/Account) | 拒绝 | 金额不可明文审计 |
| ConfidentialTransferFee(Config/Amount) | 拒绝 | 同上且叠加扣费 |
| InterestBearingConfig | 拒绝 | 利息使余额差额不可静态归因 |
| NonTransferable / NonTransferableAccount | 拒绝 | 转账本身非法（价值语义） |
| PermanentDelegate | 拒绝 | 第三方可划转资产（价值语义） |
| DefaultAccountState | 拒绝 | 冻结态阻断转账（价值语义） |
| CpiGuard | 拒绝 | 改变转账可执行路径（语义相关） |
| 其他/未知 | 拒绝 | fail-closed，未知即拒绝 |

拒绝语义：`transfer_checked` 构建器在 mint 声明拒绝项时抛出（M1 细化错误类型）；
Parser 在扫描侧遇到拒绝项产生 `value_semantic_extension` 或 `unknown_extension`
的 error Issue（M3）。

### 3.5 Message + Transaction + Signing（M2）

- legacy 无版本前缀；v0 message 以 `0x80` 开始；
- message 顺序为 header、static keys、recent blockhash、compiled instructions，
  v0 最后追加 address table lookups；
- payer 第一，签名者位于静态 keys；重复账户需合并并正确归并 signer/writable，
  header 计数和签名顺序必须与静态 keys 一致；
- v0 构建接收调用方已解析的 ALT 内容并编译 indexes，不自动触网查表；
- Transaction 在 message 前添加 shortvec 签名列表；签名输入是原始 message 字节，
  v0 包含 `0x80` 前缀；支持多个 SigningKey 完成所有必需签名；
- **1232 字节限制的对象是 legacy/v0 完整序列化 Transaction**：
  `shortvec(签名数) + N×64 字节签名 + serialized message`；
- 在 Base64/Base58 编码前，由 Transaction 对最终字节执行 1232 接受、1233 拒绝；
  不得只检查 message，也不把此限制推广到 v1；
- 使用 `ed25519` gem 的标准 Ed25519 verification 验证原始 message；不得以
  “重新签名后常量时间比较”代替验签。私钥材料不序列化、不落日志、不进入异常消息。

### 3.6 Parser（M3，核心资产）

#### 输入边界

- `parse_block`/`parse_transaction` 只接收 JSON-RPC 成功响应的 **`result` Hash**，
  不接收完整 envelope，不处理 HTTP/RPC 重试；
- 仅支持 `jsonParsed`。交易级 encoding 为 raw `json`/base64，或缺少必要结构的输入返回/抛出
  `UnsupportedEncoding` 或 `InvalidInput`，具体错误类型在 M0.1 manifest 中固定；
- 调用方传入 value context：slot、commitment，以及严格解析所需的预取
  mint/account/extension 信息；Parser 不读取 Rails.cache，不自动补 RPC；
- `result: null` 不是 Parser 的合法 Hash 输入，由 RPC::Client 映射为 NotFound 或
  BlockUnavailable，不能等同于 skipped slot。

#### strict 与完整性

Parser 的完整性只针对声明支持的 SOL/System 与 SPL/Token-2022 转账语义：

1. 无关第三方 program 的 opaque 指令记录 `unknown_program` 信息和 instruction path，
   **不因 program id 未知本身失败**；其已知 System/SPL inner instructions 照常解析；
2. 已知资金程序的未知布局、无法解析的金额/账户、未知或有价值语义的
   Token-2022 extension、必要上下文或 inner instructions 缺失，产生 error Issue；
3. `strict: true` 时，任一 error Issue 使当前 transaction/block 抛出带归因的
   `ParseError`，不向调用方返回可误用的部分转账；
4. `strict: false` 时返回 `ParseResult(complete: false)`，仅保留已完整归因的转账，
   所有跳过项都有 Issue；不会为未知金额或未知语义构造 Transfer；
5. 做账调用方必须要求 `complete?`；非严格结果仅供观测，不得静默用于入账。

ParseError/Issue 至少包含 code、slot、signature、transaction index、
outer/inner instruction path 和 program id。严格模式的失败粒度为：
`parse_transaction` 拒绝当前交易，`parse_block` 拒绝当前块并保留全部归因上下文。

#### 输出与余额语义

`ParseResult` 包含 `transfers`、`events`、`issues` 和 `complete?`；skipped slot 不是
块内 Transfer/Event，由 RPC::Classifier 单独返回。

每个 Transfer 至少包含：

- slot、signature、transaction index、instruction path、event sequence、稳定 event_id；
- asset（SOL 或 mint）、program/token program、transfer kind；
- source/destination 及可确定的 owner；
- raw-unit Integer amount 和 decimals（SOL 为 9）。

event_id 由 signature、instruction path 和 event sequence 稳定派生；派生规则固定为
`SHA256 hex("sw1:" + signature + ":" + path.join(".") + ":" + event_sequence)`，
其中 path 为外层/内层指令下标序列，event_sequence 为交易内 1 起计数。宿主持久化去重，
gem 不维护全局去重状态。指令事件保持逐笔语义，不把多跳净额合并成一笔：
pre/post balances 用于校验和补充明确可归因的余额事件，不对同一指令重复生成转账。
`meta.err` 非空时不产生有效转账；手续费不作为普通 SOL transfer。零差额配对必须
终止，无法唯一归因的差额只产生 Issue/Event，不猜测 source/destination。

### 3.7 RPC::ErrorClassifier（M3）

这是纯函数分类器，输入解析后的 error Hash 和显式 request context，不触网：

- `-32007` + getBlock context → `SkippedSlot(slot:, reason: :skipped_or_missing)`；
  slot 来自请求参数，不解析错误 message 中的数字。该分类不自动授权推进 slot，
  宿主须按节点历史覆盖和 failover 策略决定跳过、换节点或稍后重试；
- 明确的 transaction-version-not-supported → `VersionUnsupported`；
- 其他区块不可用/节点历史缺失 → `BlockUnavailable`，供宿主 failover 或稍后重试；
- 普通 JSON-RPC error、参数错误和未知错误保持各自类别，不做版本盲试；
- 分类结果不含扫描推进决策。是否跳过 slot、切换节点或报警由 RPC::Client/宿主决定。

### 3.8 Transport 与 RPC::Client（M4）

低层接口统一为：

```ruby
transport.request(method, params, idempotent: false) # => result（可为 nil）
```

- Transport 在成功时剥离 envelope 并返回 result；HTTP、超时、 malformed JSON、
  id 不匹配和 JSON-RPC error 分别成为可归因的 typed error；
- JSON-RPC error 保留 code/message/data 与安全化 request context；`result: null`
  是成功值，不是传输异常；
- 通用 request 默认不按幂等猜测，也不重试。RPC::Client 对 getBlock/getTransaction
  等只读方法显式传 `idempotent: true`；
- Net::HTTP 支持 connect/open/read timeout、总 deadline、最大尝试次数、指数退避和
  jitter；clock/sleeper 可注入。429 可在 deadline 内遵守 Retry-After，5xx/连接/读
  超时按政策重试；普通 RPC error、 malformed JSON、id 不匹配不做通用重试；
- 宿主注入自己的 Transport 时，gem 不再嵌套宿主 failover/retry。测试必须用计数
  transport 证明最大调用次数；
- commitment 是 RPC::Client 的读取参数，不是 Transport 隐式全局状态；版本重试保持
  slot/signature、commitment、encoding 和 transactionDetails 不变；
- RPC::Client 将 getTransaction 的 null 映射为 NotFound，将 getBlock 的 null 映射为
  BlockUnavailable；只有明确 `-32007` 才映射为 SkippedSlot；
- 日志不得输出私钥、endpoint userinfo/query 中的凭据或完整敏感请求体。Net::HTTP
  不隐式读取代理 ENV，需显式禁用环境代理或由调用方注入代理配置。

### 3.9 注入接口

| 接口 | 所属层 | 用途与约束 |
|---|---|---|
| `cache` | 宿主/RPC 适配层 | 块、账户、mint、ATA 只读缓存；Parser 只接收预取值 |
| `logger` | Transport/RPC 适配层 | 结构化且脱敏；Parser 无日志副作用 |
| `clock` / `sleeper` | Transport | deadline、退避和可控测试 |
| `transport` | RPC::Client | 可整体替换；替换后不在 gem 内重复 failover |

## 4. 版本与尺寸契约

### 4.1 读取版本矩阵

`maxSupportedTransactionVersion` 是“允许返回的最高版本”，不是指定只返回某一版本。

| 请求参数 | 允许的成功响应 | 版本不支持时 |
|---|---|---|
| 省略 | legacy | 纯分类为 VersionUnsupported；全量读取可由 RPC::Client 升到 1 后仅重试一次 |
| `0` | legacy、v0 | 同上；保持 slot/commitment 等参数，不得改成部分块 |
| `1` | legacy、v0、v1 | 不再做版本升级重试，归因给节点能力或响应错误 |

- 全量主网块读取默认请求 `1`，避免遗漏 v1；显式省略/0 只用于声明受限版本的调用方；
- 节点不支持参数值 1 时返回 VersionCapabilityUnsupported，交由宿主换节点，
  **不得静默降级后继续声称支持全量主网块**；
- 响应 version 超出请求允许集合时是 InvalidResponse；未知数字版本是
  UnsupportedVersion，不按 v0/v1 猜测；
- Parser 对 v1 读取其 `jsonParsed` message、transactionConfig 和无 ALT 的布局；
  混合版本块逐交易保留 version，任何 error Issue 按 strict 规则处理；
- 版本重试是 RPC::Client/宿主行为，M3 Parser/Classifier 只测试纯分类和参数矩阵。

### 4.2 出账尺寸矩阵

| 格式 | 0.1.0 构建 | 完整 Transaction 上限 |
|---|---|---|
| legacy | 支持 | 1232 字节 |
| v0 | 支持，含 ALT | 1232 字节 |
| v1 | 不支持，显式非目标 | 不适用；不得套用 1232 |

## 5. 目标 API 草图

以下示例表达边界，不代表 M0 已实现：

```ruby
require "solana/wire"

# M3：block_result 已是成功 envelope 中的 result，slot 来自原请求。
parsed = Solana::Wire::Parser.parse_block(
  block_result,
  context: { slot: slot, commitment: "finalized", mints: prefetched_mints },
  strict: true
)
parsed.transfers
parsed.complete? # => true

# M3： skipped/version 只做纯分类，slot 不从 message 抠取。
classification = Solana::Wire::RPC::ErrorClassifier.call(
  error_hash,
  context: { method: "getBlock", slot: slot }
)

# M1：amount 为 raw-unit Integer。
ix = Solana::Wire::Instructions::SPLToken.transfer_checked(
  source:, mint:, destination:, authority:, amount:, decimals:)

# M2：0.1.0 出账只构建 legacy/v0，最终 Transaction 检查完整字节上限。
message = Solana::Wire::Message.legacy(
  instructions: [ix], payer:, recent_blockhash:)
transaction = Solana::Wire::Transaction.new(message).sign(signing_key)
transaction.to_bytes  # => <= 1232 bytes（含签名）
transaction.to_base64

# M4：低层 Transport 显式传完整 RPC params，成功只返回 result。
rpc = Solana::Wire::Transport::NetHttp.new(endpoint, logger:, timeout:)
rpc.request(
  "getBalance",
  [pubkey, { commitment: "confirmed" }],
  idempotent: true
)
```

## 6. 集成边界

- **exchequer**：`Client::Solana` 保留 `Client::Base`、限流、node failover 和扫描编排；
  预取 mint/account context 后调用 Parser，Transport/Logger/Cache 通过适配器注入；
- **caishenye**：替换自写 transport/base58 规则，adapter 保持 ChainFamily 接口和
  既有错误映射；
- M3 即以同一 fixture/响应做 exchequer 旧新结构化差分，M4 即跑 caishenye 契约，
  不把首次真实 API 验证推迟到 M5；
- 灰度双轨只允许一个写入/副作用出口。代码回滚之外，还需保持 event_id 和宿主
  去重键兼容，避免旧新实现重复入账。

## 7. 正确性与安全契约

1. **黄金输出不是自证正确**：输入 fixture 必须配人工确认的 expected 输出或旧实现
   结构化差分依据，并附关键协议不变量；首次从新实现生成快照不能直接视为正确；
2. **私有实现对拍只是回归手段**：M1/M2 另需公开固定向量、PDA/ATA 已知答案和
   真实签名验签，避免同源错误通过；
3. **strict fail-closed 有明确范围**：不因无关 program 误拒正常交易，也绝不静默
   丢弃已知资金程序的未知语义；
4. **Parser/Classifier 纯函数**：不执行指令、不触网、不写日志、不 sleep；相同输入
   和 context 在重复、并发、缓存有无时结果一致；
5. **数值安全**：raw lamports/u64 使用 Integer；接受 JSON Integer 或十进制字符串，
   拒绝 Float、负数、非规范数字和 u64 溢出。UI 十进制只从字符串构造 BigDecimal，
   不读取依赖 Float 的 `uiAmount`；
6. **签名安全**：标准 Ed25519 验签，覆盖错误 key、篡改 message/signature、多签名和
   v0 前缀；私钥材料不进入日志、异常或序列化输出；
7. **输入安全**：Borsh/ShortVec 对截断、overlong、溢出、长度分配和尾随字节有明确
   拒绝策略；RPC 响应是不可信输入；
8. **已知坑回归**：版本不支持后的单次升级重试、混合版本块、原生零余额配对终止、
   ATA 跨 token program 缓存隔离、legacy/v0 完整交易 1232/1233 边界。

## 8. Fixture 与验收资产

M0.1 建立 `fixtures/manifest.yml` 和 `fixtures/expected/`，manifest 逐项声明：

- 资产角色：Parser 成功/负向输入、RPC error、Message/Signature 向量、预取 context、
  reference-only；
- RPC 方法、encoding、envelope/result 形态、请求版本参数和 context；
- expected 文件、人工复核来源、旧实现差分来源及覆盖的协议不变量。

现有资产按角色接入，不要求“每个文件都成为 Parser 快照”：

- getBlock/Raydium jsonParsed：Parser 输入；
- skipped-slot error：RPC::Classifier 输入；
- raw getTransaction：Parser 的 UnsupportedEncoding 负向用例，并可作为 M2 真实签名
  验签向量；
- SPL/Token-2022 mint account：预取 context，不是 getBlock/getTransaction 输入；
- metadata base64 与 JS：reference-only，不执行、不触网、不属于 0.1.0 Parser 范围。

M3 前必须补齐：Token/Token-2022 transfer/transfer_checked、支持和未知 extension、
非空 ALT/loadedAddresses、v1 与混合版本块、失败交易、inner instruction、多跳/零差额、
版本错误与成功重试对、skipped/unavailable/null/普通 RPC error，以及 `2^53+1`、
u64::MAX、损坏 uiAmount 和畸形二进制/JSON。快照差分之外必须保留精确字段断言。

## 9. 性能口径

- M3 建立多跳 getBlock 的耗时与对象分配基线，记录 Ruby/OS、fixture 版本、预热和
  迭代方式；M5 做宿主旧新实现同语料对比，不再要求“每个里程碑都记录”；
- owner ATA 推导是已知热点，缓存键按 §3.3 隔离 token program；缓存命中与绕过结果
  必须一致，并覆盖并发串键测试；
- 不预设性能倍数，先取得基线再决定优化；微基准不能替代宿主扫描回归。

## 10. 发布边界

- 源码：GitHub `ShiningRay/solana-wire`（公开，MIT）；
- M0–M4 本地/CI 验证 prerelease gem，M5 发布 0.1.0；
- 每个功能里程碑除 build 外，在空目录仅安装运行时依赖，执行 require 和对应功能
  smoke；包内容断言不含 spec/fixtures；
- M2 前在 gemspec 声明 ed25519 runtime dependency，避免开发环境漏依赖被掩盖；
- 发布 workflow 固定 tag、gem 版本与 CHANGELOG 一致，使用受保护环境、OIDC 和
  `id-token: write`；双端验收与发布锁定同一 gem checksum；
- RubyGems 发布后重新获取精确 0.1.0 并安装 smoke，再创建/定稿 GitHub Release；
- Ruby >= 4.0，CI 双平台（ubuntu-latest + macos-latest）矩阵守门。

## 11. 协议参考

- [Solana Versioned Transactions](https://solana.com/docs/core/transactions/versioned-transactions.md)
- [Solana Transaction Structure](https://solana.com/docs/core/transactions/transaction-structure.md)
- [getBlock RPC](https://solana.com/docs/rpc/http/getblock.md)
- [getTransaction RPC](https://solana.com/docs/rpc/http/gettransaction.md)
- [Associated Token Accounts](https://solana.com/docs/tokens/basics/create-token-account)
