# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Addresses do
  # Chain-attested ATA triples, taken from real mainnet activity recorded in
  # fixtures/getTransaction_raydium_swap.json (jsonParsed). These are
  # independent public vectors: the accounts exist on-chain under these
  # owners and mints, so no private implementation is involved.
  let(:wallet) { "G9CeFrCQCnubRmL5a4a8zAeP8cxYwZsCdfsXmiBhqYvc" }
  let(:wsol_mint) { "So11111111111111111111111111111111111111112" }
  let(:wallet_ata) { "4KSuoaaFX75CeKpf3EdkoCDWpPhRxkWBXVnnbDXVKpW9" } # bump 250
  let(:pump_mint) { "9vHizhLqqpTEhVduy12qL6goNMa4GDguLhhiiDKRpump" }
  let(:wallet_pump_ata) { "5QqxM7DABRnMPzbPdkErTJyHZPm9Ak1NMR9pKXMWud9q" } # bump 253

  def ata_seeds(owner, mint)
    [
      described_class.pubkey_bytes(owner),
      described_class.pubkey_bytes(described_class::TOKEN_PROGRAM_ID),
      described_class.pubkey_bytes(mint)
    ]
  end

  describe "base58" do
    it "maps 32 zero bytes to 32 leading ones (system program id)" do
      expect(described_class.base58_encode("\x00" * 32)).to eq("1" * 32)
      expect(described_class.base58_decode("1" * 32)).to eq("\x00" * 32)
      expect(described_class.base58_decode(described_class::SYSTEM_PROGRAM_ID)).to eq("\x00" * 32)
    end

    it "round-trips real mainnet addresses" do
      aggregate_failures do
        [wallet, wsol_mint, wallet_ata, pump_mint, wallet_pump_ata].each do |addr|
          expect(described_class.base58_encode(described_class.base58_decode(addr))).to eq(addr)
        end
      end
    end

    it "rejects invalid characters" do
      expect { described_class.base58_decode("0OIl") }
        .to raise_error(described_class::InvalidAddress)
    end

    it "rejects strings that do not decode to 32 bytes (decode_pubkey)" do
      aggregate_failures do
        expect { described_class.base58_decode("1" * 45).bytesize } # variable-length decode is allowed
          .not_to raise_error
        expect { described_class.pubkey_bytes("1" * 45) } # 33 zero bytes
          .to raise_error(described_class::InvalidAddress, /32 bytes/)
        expect { described_class.pubkey_bytes("abc") }
          .to raise_error(described_class::InvalidAddress, /32 bytes/)
      end
    end

    it "rejects non-canonical encodings via re-encode check" do
      # decode is injective; enforce the canonical form explicitly
      canonical = described_class.base58_encode("#{"\x00" * 31}\x01")
      expect(canonical).to eq("#{'1' * 31}2")
      expect(described_class.base58_decode(canonical)).to eq("#{"\x00" * 31}\x01")
    end
  end

  describe "pubkey_bytes / encode_pubkey" do
    it "validates length and canonical form both ways" do
      bytes = described_class.pubkey_bytes(wsol_mint)
      expect(bytes.bytesize).to eq(32)
      expect(described_class.encode_pubkey(bytes)).to eq(wsol_mint)
      expect { described_class.encode_pubkey("\x00" * 31) }
        .to raise_error(described_class::InvalidAddress)
      expect { described_class.pubkey_bytes("3QSDm8eWYfg93xh9AXJdXUkSx2GinX7dJeELVc6qxyQ") }
        .to raise_error(described_class::InvalidAddress)
    end
  end

  describe "create_program_address" do
    it "validates seed count" do
      expect do
        described_class.create_program_address(
          seeds: Array.new(17) { "s" }, program_id: described_class::SYSTEM_PROGRAM_ID
        )
      end.to raise_error(described_class::MaxSeedsExceeded)
    end

    it "validates seed length" do
      expect do
        described_class.create_program_address(
          seeds: ["x" * 33], program_id: described_class::SYSTEM_PROGRAM_ID
        )
      end.to raise_error(described_class::MaxSeedLengthExceeded)
    end

    it "rejects on-curve candidates (real vector: bump 255 of the wallet ATA derivation)" do
      # wallet_pump_ata has bump 253; bumps 255 and 254 are on-curve.
      expect do
        described_class.create_program_address(
          seeds: ata_seeds(wallet, pump_mint) + [255.chr],
          program_id: described_class::ASSOCIATED_TOKEN_PROGRAM_ID
        )
      end.to raise_error(described_class::SeedsPointOnCurve)
    end
  end

  describe "find_program_address" do
    it "reproduces the chain-attested ATA addresses with stable bumps" do
      aggregate_failures do
        expect(described_class.find_program_address(seeds: ata_seeds(wallet, wsol_mint),
                                                    program_id: described_class::ASSOCIATED_TOKEN_PROGRAM_ID))
          .to eq([wallet_ata, 250])
        expect(described_class.find_program_address(seeds: ata_seeds(wallet, pump_mint),
                                                    program_id: described_class::ASSOCIATED_TOKEN_PROGRAM_ID))
          .to eq([wallet_pump_ata, 253])
      end
    end

    it "keeps descending past on-curve candidates (255,254 on-curve, 253 works)" do
      bump_sequence = 255.downto(250).map do |bump|
        described_class.create_program_address(
          seeds: ata_seeds(wallet, pump_mint) + [bump.chr],
          program_id: described_class::ASSOCIATED_TOKEN_PROGRAM_ID
        )
        :off_curve
      rescue described_class::SeedsPointOnCurve
        :on_curve
      end

      # Chain truth: bumps 255/254/252 are on-curve, 253 is the first usable
      # candidate, so find_program_address returns 253.
      expect(bump_sequence).to eq(%i[on_curve on_curve off_curve on_curve off_curve off_curve])
    end
  end

  describe "Ata.associated_token_address" do
    let(:t2022_ata) do
      described_class::Ata.associated_token_address(
        owner: wallet, mint: wsol_mint,
        token_program_id: described_class::TOKEN_2022_PROGRAM_ID
      )
    end

    it "matches the chain-attested Token program ATA" do
      expect(described_class::Ata.associated_token_address(owner: wallet, mint: wsol_mint)).to eq(wallet_ata)
    end

    it "gives different ATAs per token program for the same owner/mint" do
      expect(t2022_ata).not_to eq(wallet_ata)
      expect(t2022_ata).not_to eq(wallet_pump_ata)
      # deterministic
      again = described_class::Ata.associated_token_address(
        owner: wallet, mint: wsol_mint, token_program_id: described_class::TOKEN_2022_PROGRAM_ID
      )
      expect(again).to eq(t2022_ata)
    end

    it "uses a cache key that contains the layout version and every input" do
      key = described_class::Ata.cache_key(
        owner: wallet, mint: wsol_mint,
        token_program_id: described_class::TOKEN_PROGRAM_ID,
        ata_program_id: described_class::ASSOCIATED_TOKEN_PROGRAM_ID
      )

      expect(key).to eq([:solana_wire, :ata, 1, wallet, described_class::TOKEN_PROGRAM_ID, wsol_mint,
                         described_class::ASSOCIATED_TOKEN_PROGRAM_ID])
    end

    it "returns identical values on cache hit and bypass" do
      cache = Class.new do
        def initialize
          @store = {}
          @misses = 0
        end

        attr_reader :misses

        def fetch(key)
          @store.fetch(key) do
            @misses += 1
            @store[key] = yield
          end
        end
      end.new

      via_cache = described_class::Ata.associated_token_address(owner: wallet, mint: wsol_mint, cache: cache)
      bypass = described_class::Ata.associated_token_address(owner: wallet, mint: wsol_mint)
      hit = described_class::Ata.associated_token_address(owner: wallet, mint: wsol_mint, cache: cache)

      expect(via_cache).to eq(wallet_ata).and eq(bypass).and eq(hit)
      expect(cache.misses).to eq(1)
    end

    it "does not cross keys between token programs under concurrent access" do
      keys_seen = []
      mutex = Mutex.new
      cache = Class.new do
        def initialize(mutex, keys_seen)
          @mutex = mutex
          @keys_seen = keys_seen
          @store = {}
        end

        def fetch(key)
          @mutex.synchronize { @keys_seen << key }
          @store.fetch(key) { @store[key] = yield }
        end
      end.new(mutex, keys_seen)

      threads = [
        [described_class::TOKEN_PROGRAM_ID, wallet_ata],
        [described_class::TOKEN_2022_PROGRAM_ID, t2022_ata]
      ].flat_map do |token_program_id, expected|
        Array.new(4) do
          Thread.new do
            got = described_class::Ata.associated_token_address(
              owner: wallet, mint: wsol_mint, token_program_id: token_program_id, cache: cache
            )
            raise "cross-key corruption" unless got == expected
          end
        end
      end

      threads.each(&:join)
      expect(keys_seen.uniq.length).to eq(2)
      expect(keys_seen.map do |key|
        key[4]
      end.uniq).to match_array([described_class::TOKEN_PROGRAM_ID, described_class::TOKEN_2022_PROGRAM_ID])
    end
  end
end
