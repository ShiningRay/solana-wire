# frozen_string_literal: true

# Deterministic synthetic fixture generator for the M3 coverage matrix
# (docs/PLAN.md "Fixture 覆盖矩阵"). Run from the repo root:
#   ruby script/generate_fixtures.rb
#
# Every file is written byte-for-byte from this script, so the fixtures are
# reproducible and reviewable. Addresses reuse real mainnet constants from
# the migrated fixtures; amounts are chosen to exercise the documented
# numeric edges. Balance arithmetic always reconciles against the fixed
# 5000-lamport fee unless a fixture intentionally leaves residue.
require "json"
require "fileutils"

FIXTURES = File.expand_path("../fixtures", __dir__)
EXPECTED = File.join(FIXTURES, "expected")
FileUtils.mkdir_p(EXPECTED)

WALLET = "G9CeFrCQCnubRmL5a4a8zAeP8cxYwZsCdfsXmiBhqYvc"
PAYER = "3QSDm8eWYfg93xh9AXJdXUkSx2GinX7dJeELVc6qxyQF"
DEST = "DHJojAJXP8rHHtBiu5fxpbnjPg5dD8dZGj5N5UwLuEQ7"
WSOL_MINT = "So11111111111111111111111111111111111111112"
WALLET_WSOL_ATA = "4KSuoaaFX75CeKpf3EdkoCDWpPhRxkWBXVnnbDXVKpW9"
SECOND_WSOL_ACCOUNT = "CoZQ6uBzUFrunkiDPMJrD8TiQVaJinEX2cag9jCWgoQm"
SYSTEM = "11111111111111111111111111111111"
TOKEN = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
TOKEN_2022 = "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"
SIGNATURE = "3Uu7oNUyG8yjDLUJJWwzj6mkntjnu57ZUvKWcjt6HMvgCxCZZxhURwd3azvgWvUoMBvm7R1MYZV5tmVc6sFCscuM"
FEE = 5000

def write(name, content)
  File.write(File.join(FIXTURES, name), "#{JSON.pretty_generate(content)}\n")
  puts "wrote fixtures/#{name}"
end

def write_expected(name, content)
  File.write(File.join(EXPECTED, name), "#{JSON.pretty_generate(content)}\n")
  puts "wrote fixtures/expected/#{name}"
end

def account_key(pubkey, signer: false, writable: false)
  { "pubkey" => pubkey, "signer" => signer, "writable" => writable, "source" => "transaction" }
end

def system_transfer_ix(source, destination, lamports)
  { "program" => "system", "programId" => SYSTEM, "stackHeight" => 1,
    "parsed" => { "type" => "transfer", "info" => { "source" => source, "destination" => destination, "lamports" => lamports } } }
end

def token_transfer_ix(source, destination, authority, amount, program: "spl-token", program_id: TOKEN)
  { "program" => program, "programId" => program_id, "stackHeight" => 1,
    "parsed" => { "type" => "transfer",
                  "info" => { "source" => source, "destination" => destination, "amount" => amount,
                              "authority" => authority } } }
end

def token_transfer_checked_ix(source, mint, destination, authority, amount, decimals, program: "spl-token-2022",
                              program_id: TOKEN_2022)
  { "program" => program, "programId" => program_id, "stackHeight" => 1,
    "parsed" => { "type" => "transfer_checked",
                  "info" => { "source" => source, "mint" => mint, "destination" => destination,
                              "amount" => amount, "decimals" => decimals, "authority" => authority } } }
end

def token_balance(index, mint, owner, amount, decimals)
  { "accountIndex" => index, "mint" => mint, "owner" => owner,
    "uiTokenAmount" => { "uiAmount" => nil, "decimals" => decimals, "amount" => amount.to_s, "uiAmountString" => amount.to_s } }
end

def base_tx(signers:, version:, instructions:, meta: {})
  keys = signers.map { |pubkey, writable| account_key(pubkey, signer: true, writable: writable) }
  {
    "version" => version,
    "transaction" => {
      "signatures" => [SIGNATURE],
      "message" => { "accountKeys" => keys, "instructions" => instructions,
                     "recentBlockhash" => "FvPenPKWHJ5KoLZY5Y6rNB8ZpgLeDgUSMGz5MvtNvcdS",
                     "addressTableLookups" => [] }
    },
    "meta" => {
      "err" => nil, "fee" => FEE, "innerInstructions" => [],
      "logMessages" => [], "rewards" => nil, "status" => { "Ok" => nil },
      "preBalances" => [], "postBalances" => [],
      "preTokenBalances" => [], "postTokenBalances" => []
    }.merge(meta)
  }
end

# Balances reconcile exactly: payer pays fee + amount, destination receives.
def with_transfer_balances(tx, amount, extra_keys: [])
  keys = [account_key(PAYER, signer: true, writable: true), account_key(DEST, writable: true)] + extra_keys
  tx["transaction"]["message"]["accountKeys"] = keys
  tx["meta"]["preBalances"] = [10_000_000, 50_000] + Array.new(extra_keys.length, 1_000_000)
  tx["meta"]["postBalances"] = [10_000_000 - FEE - amount, 50_000 + amount] + Array.new(extra_keys.length, 1_000_000)
  tx
end

# base_tx already has the getTransaction result shape (version/transaction/meta);
# wrapping only adds the slot.
def wrap_transaction(tx, slot)
  tx.merge("slot" => slot)
end

# ---- versions ------------------------------------------------------------

write("v0_matrix_legacy_block.json", {
        "parentSlot" => 1, "blockTime" => 1_700_000_000,
        "transactions" => [with_transfer_balances(
          base_tx(signers: [[PAYER, true]], version: "legacy",
                  instructions: [system_transfer_ix(PAYER, DEST, 10_000)]), 10_000
        )]
      })

# v0 with declared-but-empty ALTs and empty loadedAddresses
tx = base_tx(signers: [[PAYER, true]], version: 0,
             instructions: [system_transfer_ix(PAYER, DEST, 20_000)],
             meta: { "loadedAddresses" => { "writable" => [], "readonly" => [] } })
tx["transaction"]["message"]["addressTableLookups"] = []
write("v0_matrix_empty_alt_block.json", {
        "parentSlot" => 2, "blockTime" => 1_700_000_100,
        "transactions" => [with_transfer_balances(tx, 20_000)]
      })

# v0 transaction with non-empty ALT lookups + loadedAddresses; the loaded
# token accounts appear in the token balances with mint/owner/decimals
lookup_table = "8nzG6Bwdf3F7sDFeHGCRTJpQdsGzzLPpkNHZHgLMpsQF"
tx = base_tx(signers: [[PAYER, true]], version: 0,
             instructions: [token_transfer_ix(WALLET_WSOL_ATA, SECOND_WSOL_ACCOUNT, PAYER, "12345")],
             meta: { "loadedAddresses" => { "writable" => [WALLET_WSOL_ATA, SECOND_WSOL_ACCOUNT], "readonly" => [] },
                     "preTokenBalances" => [token_balance(2, WSOL_MINT, PAYER, "10000000", 9)],
                     "postTokenBalances" => [token_balance(2, WSOL_MINT, PAYER, "9998765", 9),
                                             token_balance(3, WSOL_MINT, DEST, "12345", 9)] })
tx["transaction"]["message"]["addressTableLookups"] = [
  { "accountKey" => lookup_table, "writableIndexes" => [0, 1], "readonlyIndexes" => [] }
]
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true), account_key(TOKEN)]
# balances cover the full key list: static keys + loaded accounts
tx["meta"]["preBalances"] = [10_000_000, 1_000_000, 1_000_000, 1_000_000]
tx["meta"]["postBalances"] = [9_995_000, 1_000_000, 1_000_000, 1_000_000]
write("v0_matrix_nonempty_alt_transaction.json", tx)

# v1 jsonParsed getTransaction result: no ALTs at all
tx = base_tx(signers: [[PAYER, true]], version: 1,
             instructions: [system_transfer_ix(PAYER, DEST, 30_000)])
write("v1_matrix_transaction.json", wrap_transaction(with_transfer_balances(tx, 30_000), 42))

# mixed block: legacy + v0 + v1 transactions side by side
tx_legacy = with_transfer_balances(base_tx(signers: [[PAYER, true]], version: "legacy",
                                           instructions: [system_transfer_ix(PAYER, DEST, 1)]), 1)
tx_v0 = with_transfer_balances(base_tx(signers: [[PAYER, true]], version: 0,
                                       instructions: [system_transfer_ix(PAYER, DEST, 2)]), 2)
tx_v1 = with_transfer_balances(base_tx(signers: [[PAYER, true]], version: 1,
                                       instructions: [system_transfer_ix(PAYER, DEST, 3)]), 3)
write("v0_matrix_mixed_versions_block.json", {
        "parentSlot" => 3, "blockTime" => 1_700_000_300,
        "transactions" => [tx_legacy, tx_v0, tx_v1]
      })

# unknown future version - must raise UnsupportedVersion, never guessed
write("v0_matrix_unknown_version_transaction.json",
      base_tx(signers: [[PAYER, true]], version: 7, instructions: []))

# ---- RPC classification errors ------------------------------------------

write("rpc_version_unsupported_error.json",
      { "jsonrpc" => "2.0", "id" => 1,
        "error" => { "code" => -32_000, "message" => "Transaction version not supported" } })
write("rpc_block_unavailable_error.json",
      { "jsonrpc" => "2.0", "id" => 1,
        "error" => { "code" => -32_000, "message" => "Block not available for requested slot" } })
write("rpc_param_error.json",
      { "jsonrpc" => "2.0", "id" => 1,
        "error" => { "code" => -32_602, "message" => "Invalid Request: param slot must be u64" } })

# ---- transaction results -------------------------------------------------

# failed transaction: meta.err set - no transfers, no issues
tx = with_transfer_balances(
  base_tx(signers: [[PAYER, true]], version: "legacy",
          instructions: [system_transfer_ix(PAYER, DEST, 5_000)],
          meta: { "err" => { "InstructionError" => [0, { "Custom" => 1 }] } }), 0
)
write("tx_result_failed_transaction.json", wrap_transaction(tx, 43))

# fee-only transaction: the fee fully explains the payer delta
tx = base_tx(signers: [[PAYER, true]], version: "legacy", instructions: [])
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true)]
tx["meta"]["preBalances"] = [10_000_000]
tx["meta"]["postBalances"] = [10_000_000 - FEE]
write("tx_result_fee_only.json", wrap_transaction(tx, 44))

# closeAccount / wSOL unwrapping: rent delta stays unattributed (fail-closed)
tx = base_tx(signers: [[PAYER, true]], version: "legacy",
             instructions: [{ "program" => "spl-token", "programId" => TOKEN, "stackHeight" => 1,
                              "parsed" => { "type" => "closeAccount",
                                            "info" => { "account" => WALLET_WSOL_ATA, "destination" => PAYER,
                                                        "owner" => PAYER } } }],
             meta: {})
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true),
                                               account_key(WALLET_WSOL_ATA)]
tx["meta"]["preBalances"] = [1_000_000, 2_039_000]
tx["meta"]["postBalances"] = [1_000_000 + 2_039_000 - FEE, 0]
write("tx_result_close_account_wsol.json", wrap_transaction(tx, 45))

# ---- system/spl ----------------------------------------------------------

# SPL plain transfer (no mint in the instruction): mint/decimals resolved
# from the response's own token balances
tx = base_tx(signers: [[PAYER, true]], version: "legacy",
             instructions: [token_transfer_ix(WALLET_WSOL_ATA, SECOND_WSOL_ACCOUNT, PAYER, "777")],
             meta: { "preTokenBalances" => [token_balance(1, WSOL_MINT, PAYER, "1000000", 9)],
                     "postTokenBalances" => [token_balance(1, WSOL_MINT, PAYER, "999223", 9),
                                             token_balance(2, WSOL_MINT, DEST, "777", 9)] })
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true),
                                               account_key(WALLET_WSOL_ATA),
                                               account_key(SECOND_WSOL_ACCOUNT)]
tx["meta"]["preBalances"] = [10_000_000, 1_000_000, 1_000_000]
tx["meta"]["postBalances"] = [9_995_000, 1_000_000, 1_000_000]
write("spl_plain_transfer_resolved.json", wrap_transaction(tx, 46))

# zero-diff: send-and-return over the same pair nets to zero token movement
tx = base_tx(signers: [[PAYER, true]], version: "legacy",
             instructions: [system_transfer_ix(PAYER, DEST, 1_000), system_transfer_ix(DEST, PAYER, 1_000)],
             meta: {})
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true),
                                               account_key(DEST, writable: true)]
tx["meta"]["preBalances"] = [10_000_000, 50_000]
tx["meta"]["postBalances"] = [10_000_000 - FEE, 50_000]
write("spl_zero_diff_pairing.json", wrap_transaction(tx, 47))

# same-account multi-hop: two sequential transfers over the same pair
tx = base_tx(signers: [[PAYER, true]], version: "legacy",
             instructions: [system_transfer_ix(PAYER, DEST, 100), system_transfer_ix(DEST, PAYER, 100)],
             meta: {})
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true),
                                               account_key(DEST, writable: true)]
tx["meta"]["preBalances"] = [10_000_000, 50_000]
tx["meta"]["postBalances"] = [10_000_000 - FEE, 50_000]
write("spl_same_account_multihop.json", wrap_transaction(tx, 48))

# ---- numeric and malformed ----------------------------------------------

def numeric_tx(amount)
  tx = base_tx(signers: [[PAYER, true]], version: "legacy",
               instructions: [system_transfer_ix(PAYER, DEST, amount)])
  keys = [account_key(PAYER, signer: true, writable: true), account_key(DEST, writable: true)]
  tx["transaction"]["message"]["accountKeys"] = keys
  tx["meta"]["preBalances"] = [20_000_000_000_000 + FEE + amount, 0]
  tx["meta"]["postBalances"] = [20_000_000_000_000, amount]
  wrap_transaction(tx, 49)
end

write("numeric_edge_2pow53_plus1.json", numeric_tx((2**53) + 1))
write("numeric_edge_u64_max.json", numeric_tx((2**64) - 1))
write("numeric_edge_zero.json", numeric_tx(0))

# Float lamports: unparseable_amount issue, no Transfer, residue flagged
tx = base_tx(signers: [[PAYER, true]], version: "legacy",
             instructions: [system_transfer_ix(PAYER, DEST, 1.5)])
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true),
                                               account_key(DEST, writable: true)]
tx["meta"]["preBalances"] = [10_000_000, 50_000]
tx["meta"]["postBalances"] = [10_000_000 - FEE - 1, 50_001]
write("numeric_edge_float_amount.json", wrap_transaction(tx, 52))

# corrupted uiAmount with intact raw amount: raw must survive
tx = base_tx(signers: [[PAYER, true]], version: "legacy",
             instructions: [token_transfer_checked_ix(WALLET_WSOL_ATA, WSOL_MINT, SECOND_WSOL_ACCOUNT, PAYER,
                                                      "5000000000", 9,
                                                      program: "spl-token", program_id: TOKEN)],
             meta: { "preTokenBalances" => [token_balance(1, WSOL_MINT, PAYER, "10000000000", 9)],
                     "postTokenBalances" => [token_balance(1, WSOL_MINT, PAYER, "5000000000", 9),
                                             token_balance(2, WSOL_MINT, DEST, "5000000000", 9)] })
tx["meta"]["postTokenBalances"].each do |balance|
  balance["uiTokenAmount"]["uiAmount"] = "CORRUPTED###"
  balance["uiTokenAmount"]["uiAmountString"] = "CORRUPTED###"
end
tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true),
                                               account_key(WALLET_WSOL_ATA), account_key(SECOND_WSOL_ACCOUNT)]
tx["meta"]["preBalances"] = [10_000_000, 1_000_000, 1_000_000]
tx["meta"]["postBalances"] = [9_995_000, 1_000_000, 1_000_000]
write("numeric_edge_corrupted_uiAmount.json", wrap_transaction(tx, 53))

# ---- token-2022 extension matrix ----------------------------------------
# The RPC responses are identical; the mint extension metadata is caller
# context. The specs drive the same fixture through safe/denied/unknown/
# missing contexts.

def token2022_tx
  tx = base_tx(signers: [[PAYER, true]], version: "legacy",
               instructions: [token_transfer_checked_ix(WALLET_WSOL_ATA, WSOL_MINT, SECOND_WSOL_ACCOUNT, PAYER,
                                                        "42", 6)],
               meta: { "preTokenBalances" => [token_balance(1, WSOL_MINT, PAYER, "100", 9)],
                       "postTokenBalances" => [token_balance(1, WSOL_MINT, PAYER, "58", 9),
                                               token_balance(2, WSOL_MINT, DEST, "42", 9)] })
  tx["transaction"]["message"]["accountKeys"] = [account_key(PAYER, signer: true, writable: true),
                                                 account_key(WALLET_WSOL_ATA), account_key(SECOND_WSOL_ACCOUNT)]
  tx["meta"]["preBalances"] = [10_000_000, 1_000_000, 1_000_000]
  tx["meta"]["postBalances"] = [9_995_000, 1_000_000, 1_000_000]
  wrap_transaction(tx, 54)
end

write("token2022_safe_extensions.json", token2022_tx)
write("token2022_denied_extension.json", token2022_tx)
write("token2022_unknown_extension.json", token2022_tx)
write("token2022_missing_mint_context.json", token2022_tx)

# ---- expected ------------------------------------------------------------

write_expected("synthetic_classification_expected.yml", {
                 "v0_matrix_unknown_version_transaction.json" => { "raises" => "Solana::Wire::UnsupportedVersion" },
                 "rpc_version_unsupported_error.json" => { "class" => "Solana::Wire::RPC::VersionUnsupported" },
                 "rpc_block_unavailable_error.json" => { "class" => "Solana::Wire::RPC::BlockUnavailable" },
                 "rpc_param_error.json" => { "class" => "Solana::Wire::RPC::CallError", "code" => -32_602 }
               })

write_expected("numeric_edge_expected.yml", {
                 "2pow53_plus1" => { "amount" => (2**53) + 1 },
                 "u64_max" => { "amount" => (2**64) - 1 },
                 "zero" => { "transfers" => 1, "amount" => 0 },
                 "float" => { "issue_codes" => %w[unparseable_amount unattributable_balance unattributable_balance],
                              "transfers" => 0 },
                 "corrupted_uiAmount" => { "amount" => 5_000_000_000, "decimals" => 9 }
               })

puts "done"
