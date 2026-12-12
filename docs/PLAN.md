# Solana::Wire 里程碑计划

承接 [ARCHITECTURE.md](ARCHITECTURE.md)。架构文档是协议与分层契约的单一事实源；
本计划只拆解交付和验收。每个里程碑独立可验证，验证门不过不进下一里程碑。

## 验证门（每里程碑必过）

1. `bundle exec rspec` 全绿；对应阶段的协议向量、不变量和黄金差分不得跳过；
2. `bundle exec rubocop` 0 违例；
3. `gem build solana-wire.gemspec` 成功，断言产物不含 spec/fixtures；
4. M1 起在空目录仅安装运行时依赖，执行 require 和本阶段功能 smoke；
5. CI 双平台（ubuntu + macOS，Ruby 4.0）全绿；
6. 黄金输出变更必须附人工复核依据；禁止用自动接受快照代替正确性审查。

## M0 工程基线（已完成）

- [x] gem 骨架：gemspec（Ruby >= 4.0，MIT）/ lib / spec / rake / rubocop；
- [x] CI 双平台矩阵，执行 rspec、rubocop 和 gem build；
- [x] 建立架构与计划文档；
- [x] 主网样本资产迁移入库，只入库不接线；入库本身不代表黄金输出已验证；
- [x] 版本 0.1.0.pre，README 明示尚无功能层、勿用于生产。

## M0.1 契约修订（进入 M1 前必须完成）

本次已完成的文档决策：

- [x] 明确 0.1.0 出账只构建 legacy/v0，读取支持 legacy/v0/v1；
- [x] 固定 `maxSupportedTransactionVersion` 省略/0/1 矩阵、混合版本块规则和
      版本重试边界，禁止静默降级；
- [x] 将 1232 修正为 legacy/v0 完整 Transaction（含签名）上限，v1 不套用该值；
- [x] 固定 Parser 的 result-only/jsonParsed 输入、value context、ParseResult、
      strict 粒度、Issue 归因和 raw 输入的 UnsupportedEncoding 边界；
- [x] 将 skipped/version 纯分类与网络重发拆开，明确 Transport/RPC::Client/宿主职责；
- [x] 固定 raw amount Integer、UI 字符串 BigDecimal、event_id 和余额/失败交易语义；
- [x] 修正 ATA 缓存键为 `(owner, token_program_id, mint)`，补 compact-u16 和
      独立协议向量要求；
- [x] 将 exchequer/caishenye 的真实契约验证前移，增加隔离安装与发布 smoke。

仍需完成的验收资产：

- [x] 建立 `fixtures/manifest.yml` 与 `fixtures/expected/`，为现有每个资产声明角色、
      RPC 方法/encoding、包装形态、context、expected 或 reference-only 原因；
- [x] 将 ParseResult/Transfer/Event/Issue 字段、typed errors、error codes 和 strict
      行为转成可执行 spec 合约（`lib/solana/wire/errors.rb`、
      `lib/solana/wire/parser/result.rb` 及对应 spec），确保文档与公开 API 一致；
- [x] 列出 0.1.0 Token-2022 extension 的支持/拒绝矩阵（ARCHITECTURE.md §3.4.1），
      未知和有价值语义的扩展默认拒绝；
- [x] 为首批输入建立人工确认的 expected 输出（getBlock 多跳两笔 System transfer、
      skipped-slot 分类、raw getTransaction 的 UnsupportedEncoding）或 exchequer
      旧实现结构化差分依据（Raydium swap，锚定 exchequer@4c89edd60391）；
      M1/M2 另登记独立公开向量来源，不能只复刻私有实现；
- [x] 清点"Fixture 覆盖矩阵"中的 M3 阻断样本（manifest `planned:` 清单）；
      样本实体补齐在 M3 前完成（ARCHITECTURE.md §8）。

**完成标准**：上述勾选项全部完成，API/error/schema spec 与 manifest 评审通过，
才能进入 M1。文档修订本身不等于这些资产已经存在。

## M1 Codec、Addresses 与指令构建

### 交付

- [x] `Wire::Codec::Borsh`：u8/u16/u32/u64/i64、bool、pubkey、option、vec、
      string、常量前缀的显式编码与解码；不做反射式 schema DSL；
- [x] `Wire::Addresses`：规范 base58、PDA create/find、Token/Token-2022 ATA 推导；
- [x] `Wire::Instructions`：System transfer、SPL transfer/transfer_checked、
      Token-2022 transfer_checked、ATA create/idempotent、ComputeBudget limit/price；
- [x] Token-2022 extension 政策与序列化分离，调用方显式提供扩展元数据
      （`ExtensionPolicy.enforce`，nil 元数据显式拒绝）。

### 验收

- [x] Borsh 编码和解码均有独立黄金向量；覆盖多字节 UTF-8、非法 bool/option、
      截断、整数溢出、尾随字节和长度分配上限；
- [x] PDA 覆盖 seed 数量/长度、on-curve 拒绝、首个候选在曲线上继续降 bump、
      255→0 顺序以及固定 address+bump 已知答案（链上真实 ATA bump 250/253，
      bumps 255/254/252 on-curve 拒绝实录）；
- [x] ATA 覆盖两种 token program；同 owner/mint 得到不同 ATA，缓存命中/绕过及
      并发访问不串键，键包含 token_program_id 与布局版本；
- [x] 逐指令固定 data 字节、AccountMeta 顺序和 signer/writable：
      System 为 u32 LE tag，SPL/Token/ATA/ComputeBudget 按架构 §3.4；
- [x] lamports/amount 负数、u64 溢出、decimals 超过 255 均拒绝；
- [x] 已知安全 extension、价值语义 extension、未知 extension 分别有通过/拒绝用例；
- [x] 与 exchequer 做字节级差分（exchequer@4c89edd60391：digest 公式、base58、
      system/SPL/ATA 指令 bytes 与布局全 MATCH），独立公开向量（RFC 8032 公钥、
      链上 ATA 已知答案、fixture 真实地址）并行验证；不 import 宿主代码。
      **差分发现**：exchequer 的 CurveFn on-curve 判定把部分在曲线候选误判为
      off-curve（如 wallet G9CeFr../mint So1111.. 的 ATA 真实 bump=250，exchequer
      返回 bump=255 的错误地址 522vs61h...）；solana-wire 以链上事实为准。
      差分 harness 在仓外 solana-wire-ref/ 目录，不入库。

## M2 ShortVec、消息、交易与签名

### 交付

- [x] `Wire::Codec::ShortVec`：实现 Solana compact-u16，与 Borsh 长度前缀完全分离；
- [x] legacy message、v0 message 和非空 ALT lookups 编译；
- [x] Transaction shortvec 签名列表、多 SigningKey 完整签名、bytes/base64 输出；
- [x] `Wire::Signing` 使用 ed25519 标准签名/验签；gemspec 声明运行时依赖
      （ed25519 ~> 1.4）；
- [x] v1 构建显式返回 UnsupportedVersion，不实现半截 v1 序列化。

### 验收

- [x] ShortVec 覆盖 0、127、128、16383、16384、65535，以及截断、overlong、溢出；
      明确 `128 => 80 01`（与 Borsh u32 对照断言）；
- [x] 固定 legacy/v0 前缀和字段顺序，覆盖 payer 第一、账户去重、权限归并、
      header 计数、compiled instructions、签名顺序（含全量 golden hex）；
- [x] v0 使用调用方提供的 ALT 内容，不触网；覆盖非空 writable/readonly indexes；
- [x] 签名输入为原始 message 字节（v0 含 `0x80`），覆盖多签名、错误 key、
      篡改 message/signature，并使用标准 Ed25519 verification；
- [x] 现有双签名真实交易（fixtures/getTransaction.json，v0、空 ALT）重建
      message 并验证两枚签名，重组完整交易 1198 字节 ≤ 1232；非空 ALT 以
      固定 seed 签名向量独立覆盖；
- [x] legacy、v0、多签名分别在完整 Transaction 上验证 1232 接受、1233 拒绝；
      在 Base64/Base58 前检查；
- [x] 与 exchequer 出账路径做字节差分（@4c89edd60391：compile_message 对
      system transfer 与 ata create + SPL transfer 场景全 MATCH），公开/真实
      链上向量并行；
- [x] 干净安装仅带运行时依赖后完成签名 smoke（ed25519 自动解析）。

## M3 Parser、纯错误分类与宿主影子差分

### 交付

- [x] `Wire::Parser` 只接收成功响应 result Hash 和 value context，支持 jsonParsed
      legacy/v0/v1 与混合版本块；交易级 raw json/base64 明确 UnsupportedEncoding；
- [x] 输出 ParseResult/Transfer/Event/Issue，落实 event_id、instruction path、
      raw amount、owner/mint/program 和 complete? 契约；
- [x] SOL/SPL/Token-2022 transfer/transfer_checked 抽取与余额校验；
- [x] `Wire::RPC::ErrorClassifier` 纯分类 SkippedSlot、VersionUnsupported、
      BlockUnavailable 和普通 RPC error，不执行重试或 slot 推进；
- [x] exchequer 以同一响应语料运行旧/新实现，输出结构化差分，不改变生产副作用
      （本仓外 solana-wire-ref/m3_shadow_diff.rb，锚定 exchequer@4c89edd60391）。

### strict、数值与纯函数验收

- [x] 无关第三方 opaque program 只记录信息（unknown_program info），不误拒
      Raydium 样本；其已知 System/SPL inner instructions 正常解析；
- [x] 已知资金程序未知布局（closeAccount/createAccount 等）、未知/价值语义
      extension、必要 metadata 缺失时：strict 按交易/块拒绝且不暴露部分转账；
      非严格结果 complete=false、每项有 Issue，不构造语义不明的 Transfer；
- [x] Issue/ParseError 精确归因 slot、signature、transaction index、
      instruction path、program id；同块多错误不丢失归因；
- [x] `meta.err` 不产生有效转账，手续费不冒充普通转账；多跳不合并净额、
      不重复计数；零差额配对以逐账户残差核对保证终止，无法唯一归因的差额
      只产生 Issue/Event，不猜测 source/destination；
- [x] raw lamports/u64 使用 Integer；覆盖 JSON number/十进制字符串、`2^53+1`、
      u64::MAX、零值、Float 拒绝；损坏 uiAmount 不影响 raw amount；
- [x] UI 十进制仅从字符串构造 BigDecimal（解析路径只读 raw，不经过 Float）；
- [x] 相同输入与 context 在重复调用下结果一致（spec 以 JSON 前后比对证明输入
      未被改动）；Parser/Classifier 无网络、日志、sleep 副作用。

### Fixture 与正确性门

- [x] manifest 标记的 Parser/Classifier 资产全部接入；reference-only 资产
      不执行、不触网；raw 样本兼作 UnsupportedEncoding 和真实签名向量（M2）；
- [x] 每个 M3 必需行有确定性合成样本（script/generate_fixtures.rb，可复现、
      spec 固定断言）或真实样本（getBlock 多跳人工 golden、Raydium 真实交易）；
      快照之外保留 event 数量、event_id、金额、归因和错误路径精确断言；
- [x] Fixture 覆盖矩阵 M3 必需项全部落地（manifest_spec 断言包含关系）；
- [x] exchequer 影子差分裁决：多跳块上旧实现零差额配对死循环（remainder 0
      同时回队双方）；Raydium 块上旧实现把租金差额伪造成 1e-05 SOL 转账
      （CUcmxCg→A4UY），且 SOL 金额差 1 lamport 档；新实现逐指令归因 + 残差
      fail-closed，差异逐项裁决，不用新输出覆盖旧基线；
- [x] 性能基线：Ruby 4.0.10 arm64-darwin25，getBlock 473995108（1 交易、
      3 条外层指令）解析 19.8 µs/次、79 次对象分配/次（2000 次迭代）。

## M4 Transport、RPC::Client 与 caishenye 契约

### 交付

- [x] `Transport#request(method, params, idempotent: false)` 成功返回 result
      （含 nil），错误使用 typed error（ConnectionError/HttpError/
      MalformedResponse/IdMismatch/DeadlineExceeded + RPC::CallError）；
      调用方不接触 envelope；
- [x] 默认 Net::HTTP 实现 connect/open/read timeout、总 deadline、最大尝试次数、
      backoff+jitter、Retry-After 和 clock/sleeper 注入（random 亦可注入）；
- [x] `RPC::Client` 统一 commitment/encoding 参数、版本协商、null 语义和错误分类；
- [x] cache/logger/clock/sleeper/transport 适配文档落地（README "Usage (M4
      adapter interfaces)"）；日志脱敏（无 userinfo/query/body），禁用隐式代理 ENV；
- [ ] caishenye 以 gem Transport/Addresses 跑原 ChainFamily 契约：**受阻**——
      caishenye 仓不在本机、远端为 sparkler-labs 私有仓；跨仓接入需宿主仓库
      侧改造（adapter 保持 ChainFamily 接口），留待双端切换阶段单独执行，
      本仓内契约面已由 README 适配接口 + 计数 transport spec 覆盖。

### 验收

- [x] 分别覆盖连接/读超时、429/Retry-After、5xx、其他 HTTP 非 2xx、malformed
      JSON、id 不匹配、HTTP 200 的 JSON-RPC error、result:null；
- [x] 通用 request 默认不重试；只读高层方法显式幂等；普通 RPC error、
      malformed JSON、id 不匹配不进入重试；
- [x] fake clock/sleeper 验证总 deadline、退避和最大次数；计数 transport 证明
      RPC::Client 与宿主 Transport 之间不发生重试叠乘（每次读恰好一次调用）；
- [x] 全量块读取默认 maxSupportedTransactionVersion=1；省略/0 仅在明确
      version-not-supported 时升级到 1 一次，保持 slot、commitment、encoding
      和其他参数；参数 1 不再版本重试；
- [x] getTransaction null → NotFound，getBlock null → BlockUnavailable；只有
      -32007 + getBlock context → SkippedSlot(slot 来自请求)，不自动推进，
      slot 不从错误 message 抠取；
- [x] 计数 fake 验证版本重试对与 mixed-version 响应交给 Parser 的 result 形态
      （parser_spec 的 mixed block 直接覆盖 result 形态）；
- [ ] caishenye ChainFamily/base58/RPC 错误映射/调用次数契约：同上受阻，留待
      双端切换。

## M5 双端切换、性能与发布

### 仓内交付（本仓完成）

- [x] 发布 workflow 落地（.github/workflows/release.yml）：tag/`lib` 版本/
      CHANGELOG 三方一致性校验失败即中止；`environment: release`（宿主需在
      GitHub 配置受保护环境）；Trusted Publishing（`id-token: write`，
      rubygems/release-gem@v1）；发布前重跑 rspec/rubocop/build 并断言包内
      无 spec/fixtures；GitHub Release 附 CHANGELOG 与 gem 产物；
- [x] 版本定版 0.1.0，CHANGELOG 定稿（里程碑、验证依据、差分发现）；
- [x] 包内容、隔离安装、运行时依赖 smoke 全绿（M1–M4 每阶段独立安装冒烟，
      运行时依赖仅 ed25519，自动解析无遗漏）；
- [x] 性能基线（M3）：19.8 µs / 79 allocations per multi-hop block parse
      （ruby 4.0.10 arm64-darwin25，2000 次迭代）。

### 跨仓交付（受阻，明记）

- [ ] exchequer 将 `Client::Solana` 改为适配层（仓在远端、不在本机）；
- [ ] exchequer 全量回归与 PG/MySQL/live 补充（依赖上一项）；
- [ ] caishenye 删除旧 transport/base58 并默认切换（M4 已明记受阻）；
- [ ] 灰度双轨单副作用出口与 event_id/宿主去重键兼容验证（宿主侧）；
- [ ] 宿主旧新实现同语料耗时/对象分配/错误率对比（宿主侧；M3 已有新实现基线
      与影子差分裁决可作输入）；
- [ ] 双端锁定同一 gem checksum（依赖双端接入）。

### 发布步骤（宿主执行清单）

- [ ] rubygems.org 账户注册 Trusted Publisher（Pending 即可支持首发）：
      Repository `ShiningRay/solana-wire`、Workflow `release.yml`、
      Environment 留空；
- [ ] `git tag v0.1.0 && git push origin v0.1.0` 触发 release workflow
      （concurrency 防对撞；gate：tag/版本/CHANGELOG 一致 + rspec/rubocop/
      build + 包内容校验；发布走 configure-rubygems-credentials@v2.1.0 +
      显式 gem push，弃用 release-gem@v1 的 rake release 隐式路径——极简
      Rakefile 必败，既证于 jsondb-rb/redis-exchange）；
- [ ] RubyGems 首发后在空目录重新获取精确 0.1.0 安装并 smoke；
- [ ] GitHub Release 由 workflow 自动创建（附 CHANGELOG 对应小节与 gem）。


## Fixture 覆盖矩阵

下表是最低要求，不以“现有文件全部跑一遍”替代。每项在 manifest 中有明确角色、
请求参数、context、expected 和复核来源。M3 完成时的落地状态：除“传输（M4）”
行由 transport/client spec 覆盖、“版本请求矩阵”请求侧行（省略/0/1 参数变体、
升级重试对、节点不支持 1）留待 M4/M5 双端接入外，其余各行的样本均已落地并
在 manifest 声明（含合成样本生成器 script/generate_fixtures.rb）。

| 类别 | 最低覆盖 |
|---|---|
| 输入形态 | jsonParsed result；完整 error envelope；交易级 raw json/base64 的 UnsupportedEncoding；null 的 RPC::Client 语义 |
| 版本 | legacy；v0 空 ALT；v0 非空 ALT + loadedAddresses；v1 transactionConfig/无 ALT；legacy+v0+v1 混合块 |
| 版本请求矩阵 | 参数省略/0/1 各自成功响应；version-not-supported；升级 1 后成功；节点不支持 1；非法响应版本 |
| System/SPL | SOL transfer、SPL transfer、transfer_checked、inner instructions、同账户多跳、零差额、重复形态不重复计数 |
| Token-2022 | transfer/transfer_checked、基础 mint、已知安全 extension、价值语义 extension、未知 extension、缺失 mint context |
| 交易结果 | 成功、meta.err、手续费、closeAccount/wSOL、无法唯一归因差额、零余额配对终止 |
| RPC 分类 | -32007 skipped、version unsupported、block unavailable/历史缺失、普通 RPC error、参数错误 |
| 传输（M4） | 连接/读超时、429、5xx、非 2xx、malformed JSON、id 不匹配、null、最大次数/deadline |
| 数值与畸形输入 | `2^53+1`、u64::MAX、零、负数、溢出、Float、损坏 uiAmount、截断、overlong、非法 UTF-8/长度 |

## 风险与对策

| 风险 | 对策 |
|---|---|
| v1 读取遗漏导致整块失败或静默漏账 | M0.1 版本矩阵；M3 v1/混合块 fixture；全量读取默认 1，禁止静默降级 |
| strict 过宽误拒正常块，过窄漏掉未知资金语义 | 区分第三方 opaque program 与已知资金程序错误；按 transaction/block 验收拒绝粒度 |
| 快照把新实现错误固化为黄金 | 人工 expected + 协议不变量 + 私有旧实现差分 + 独立公开向量，禁止自动接受即通过 |
| Parser 与 Transport 职责倒挂 | M3 纯分类、M4 网络策略；spy 证明 Parser 无 IO，版本重试只在 RPC::Client |
| Token/Token-2022 ATA 串缓存 | 缓存键包含 token_program_id，验证命中、绕过和并发一致性 |
| 私有实现同源错误通过 | 公开协议向量、PDA/ATA 已知答案、真实签名验签与私有差分并行 |
| 宿主重试与 gem 重试叠乘 | 通用默认不重试，高层显式幂等，计数 transport 验证总调用预算 |
| 双端接入过晚、回滚重复副作用 | M3/M4 前置差分；单副作用出口、兼容 event_id、灰度及回滚用例 |
| Ruby 4.0/原生依赖或漏声明 | 双平台 CI、Gemfile.lock、干净安装功能 smoke、精确发布版本复验 |
