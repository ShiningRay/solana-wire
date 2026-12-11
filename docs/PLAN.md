# Solana::Wire 里程碑计划

承接 docs/ARCHITECTURE.md。每个里程碑独立可验证，验证门不过不进下一里程碑。
模式先例：eth-native M0→M5 流程。

## 验证门（每里程碑必过）

1. `bundle exec rspec` 全绿（M3 起含 fixture 快照差分）；
2. `bundle exec rubocop` 0 违例；
3. `gem build solana-wire.gemspec` 成功，产物不含 fixtures/测试；
4. CI 双平台（ubuntu + macOS，Ruby 4.0）全绿。

## M0 工程基线（本轮交付）

- [x] gem 骨架：gemspec（Ruby >= 4.0，MIT）/ lib / spec / rake / rubocop；
- [x] CI：`.github/workflows/ci.yml`，双平台矩阵，rspec + rubocop + gem build；
- [x] docs：ARCHITECTURE.md（方案）+ PLAN.md（本文件）；
- [x] fixture 黄金集迁移入库（exchequer 84K，只入库不接线）；
- [x] 版本 0.1.0.pre，README 明示「尚无功能层，勿用于生产」。

## M1 Codec 与 Addresses + 指令构建

- [ ] `Wire::Codec::Borsh`：u8/u16/u32/u64/i64、bool、pubkey、option、vec、
      string、常量前缀；编码黄金向量单测；
- [ ] `Wire::Addresses`：base58 校验（非规范形拒收）、PDA 推导、ATA 推导
      （Token 与 Token-2022 两套 program id）；
- [ ] `Wire::Instructions`：System transfer、SPL transfer/transfer_checked、
      Token-2022 transfer_checked、ATA create（含 idempotent）、ComputeBudget；
- [ ] 对拍：与 exchequer `lib/client/solana.rb` 888–980 行现有实现逐指令
      产出字节级一致（写对拍用例锁定）。

## M2 消息与签名

- [ ] legacy 消息序列化（header/静态 keys/recent blockhash）；
- [ ] v0 versioned 消息（address lookup tables）；
- [ ] 1232 字节上限检查；
- [ ] `Wire::Signing`：Ed25519 签名/验签，验签常量时间比较；
- [ ] 对拍：构造交易 wire 输出与 exchequer 出账路径（PR#134 wire 实现）一致。

## M3 解析层（核心）

- [ ] `Wire::Parser`：getBlock/getTransaction → Transfer/Event/Skip 结构；
- [ ] SOL/SPL/Token-2022 转账抽取与余额配对；
- [ ] strict fail-closed：未知 program/布局/extension 拒收并归因；
- [ ] skipped slot 分类、`maxSupportedTransactionVersion` v1 回退语义；
- [ ] fixture 全接线：`fixtures/` 每个文件成为快照用例；ARCHITECTURE §6.5
      四个已知坑回归用例落位；
- [ ] u64/lamport 全程十进制字符串→BigDecimal/整数，无 Float 路径。

## M4 Transport

- [ ] `Wire::Transport` 接口定义（request/超时/重试/commitment 预设）；
- [ ] 默认 `NetHttp` 实现（最小 JSON-RPC 2.0）；
- [ ] 注入接口定型：cache/logger/clock 与宿主对接文档；
- [ ] 用例：WebMock 拦截 + 幂等重试、超时、错误响应归因。

## M5 双端接入与发布

- [ ] exchequer：`Client::Solana` 改造为适配层（保留 Base 限流/failover），
      全量回归（PG + MySQL 双库、live hardhat 套件不受影响）；
- [ ] caishenye：删除自写 transport/base58 规则，切换 gem；
- [ ] 性能基线：单 fixture 解析耗时与对象分配数记录入 docs；
- [ ] RubyGems 首发 0.1.0（OIDC trusted publishing，owner 数字 ID）；
- [ ] GitHub Release + CHANGELOG 定稿。

## 风险与对策

| 风险 | 对策 |
|---|---|
| M3 解析层抽取走样 | 以 fixture 快照差分为准，不做语义「改进」；行为变化必须先立 fixture |
| exchequer 接入回归面大 | M5 前宿主保持双轨（旧实现可切回），适配层逐方法迁移 |
| Ruby 4.0 生态兼容（rubocop/CI） | M0 已实证双平台 CI 可绿；依赖锁定在 Gemfile.lock |
| 对拍依赖 exchequer 私有实现细节 | 对拍用例只锁定字节输出，不 import exchequer 代码 |
