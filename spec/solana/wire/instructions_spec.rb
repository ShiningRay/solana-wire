# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Instructions do
  let(:wallet) { "G9CeFrCQCnubRmL5a4a8zAeP8cxYwZsCdfsXmiBhqYvc" }
  let(:wallet_ata) { "4KSuoaaFX75CeKpf3EdkoCDWpPhRxkWBXVnnbDXVKpW9" }
  let(:dest_ata) { "5QqxM7DABRnMPzbPdkErTJyHZPm9Ak1NMR9pKXMWud9q" }
  let(:wsol_mint) { "So11111111111111111111111111111111111111112" }
  let(:system_prog) { Solana::Wire::Addresses::SYSTEM_PROGRAM_ID }
  let(:token_prog) { Solana::Wire::Addresses::TOKEN_PROGRAM_ID }
  let(:t2022_prog) { Solana::Wire::Addresses::TOKEN_2022_PROGRAM_ID }

  describe "Solana::Wire::Instructions::System.transfer" do
    it "pins the wire layout: u32 LE tag 2 + u64 LE lamports" do
      ix = described_class::System.transfer(from: wallet, to: dest_ata, lamports: 19_796)

      expect(ix.data.unpack1("H*")).to eq("02000000544d000000000000")
      expect(ix.program_id).to eq(system_prog)
      expect(ix.accounts).to eq([
                                  described_class::AccountMeta.new(pubkey: wallet, signer: true, writable: true),
                                  described_class::AccountMeta.new(pubkey: dest_ata, signer: false, writable: true)
                                ])
    end

    it "rejects negative, overflowing and fractional lamports" do
      aggregate_failures do
        expect { described_class::System.transfer(from: wallet, to: dest_ata, lamports: -1) }
          .to raise_error(described_class::AmountOutOfRange)
        expect { described_class::System.transfer(from: wallet, to: dest_ata, lamports: 2**64) }
          .to raise_error(described_class::AmountOutOfRange)
        expect { described_class::System.transfer(from: wallet, to: dest_ata, lamports: 1.5) }
          .to raise_error(described_class::AmountOutOfRange)
      end
    end
  end

  describe "Solana::Wire::Instructions::SPLToken" do
    it "pins transfer: u8 tag 3 + u64 LE amount, [source, destination, authority]" do
      ix = described_class::SPLToken.transfer(
        source: wallet_ata, destination: dest_ata, authority: wallet, amount: 1000
      )

      expect(ix.data.unpack1("H*")).to eq("03e803000000000000")
      expect(ix.program_id).to eq(token_prog)
      expect(ix.accounts.map(&:pubkey)).to eq([wallet_ata, dest_ata, wallet])
      expect(ix.accounts.map(&:signer)).to eq([false, false, true])
      expect(ix.accounts.map(&:writable)).to eq([true, true, false])
    end

    it "pins transfer_checked: u8 tag 12 + u64 LE amount + u8 decimals, [source, mint, destination, authority]" do
      ix = described_class::SPLToken.transfer_checked(
        source: wallet_ata, mint: wsol_mint, destination: dest_ata, authority: wallet,
        amount: 1000, decimals: 9
      )

      expect(ix.data.unpack1("H*")).to eq("0ce80300000000000009")
      expect(ix.program_id).to eq(token_prog)
      expect(ix.accounts.map(&:pubkey)).to eq([wallet_ata, wsol_mint, dest_ata, wallet])
      expect(ix.accounts.map(&:writable)).to eq([true, false, true, false])
    end

    it "rejects amounts and decimals outside their ranges" do
      aggregate_failures do
        expect do
          described_class::SPLToken.transfer(source: wallet_ata, destination: dest_ata, authority: wallet,
                                             amount: 2**64)
        end
          .to raise_error(described_class::AmountOutOfRange)
        expect do
          described_class::SPLToken.transfer_checked(source: wallet_ata, mint: wsol_mint, destination: dest_ata,
                                                     authority: wallet, amount: 1, decimals: 256)
        end
          .to raise_error(described_class::AmountOutOfRange, /decimals/)
        expect do
          described_class::SPLToken.transfer_checked(source: wallet_ata, mint: wsol_mint, destination: dest_ata,
                                                     authority: wallet, amount: 1, decimals: -1)
        end
          .to raise_error(described_class::AmountOutOfRange, /decimals/)
      end
    end
  end

  describe "Solana::Wire::Instructions::Token2022.transfer_checked" do
    def transfer_checked(mint_extensions)
      described_class::Token2022.transfer_checked(
        source: wallet_ata, mint: wsol_mint, destination: dest_ata, authority: wallet,
        amount: 1, decimals: 6, mint_extensions: mint_extensions
      )
    end

    it "uses the same wire layout as SPL with the Token-2022 program id" do
      ix = transfer_checked([])

      expect(ix.program_id).to eq(t2022_prog)
      expect(ix.data.unpack1("H*")).to eq("0c010000000000000006")
    end

    it "accepts every known-safe extension (string or symbol)" do
      Solana::Wire::Instructions::Token2022::PASSED_EXTENSIONS.each do |extension|
        expect(transfer_checked([extension]).data).to eq(transfer_checked([]).data)
        expect(transfer_checked([extension.to_s]).data).to eq(transfer_checked([]).data)
      end
    end

    it "denies every value-semantic extension" do
      Solana::Wire::Instructions::Token2022::DENIED_EXTENSIONS.each do |extension|
        expect { transfer_checked([extension]) }
          .to raise_error(described_class::ExtensionDenied) { |e| expect(e.reason).to eq(:value_semantic) }
      end
    end

    it "denies unknown extensions and rejects nil metadata" do
      aggregate_failures do
        expect { transfer_checked(["brand_new_extension"]) }
          .to raise_error(described_class::ExtensionDenied) { |e| expect(e.reason).to eq(:unknown) }
        expect { transfer_checked(nil) }.to raise_error(ArgumentError, /explicit/)
      end
    end
  end

  describe "Solana::Wire::Instructions::ATA" do
    it "pins create: seven accounts in fixed order, empty data" do
      ix = described_class::ATA.create(
        payer: wallet, associated_token_account: wallet_ata, owner: wallet, mint: wsol_mint
      )

      expect(ix.program_id).to eq(Solana::Wire::Addresses::ASSOCIATED_TOKEN_PROGRAM_ID)
      expect(ix.data).to eq("")
      rent = ["SysvarRent111111111111111111111111111111111", false, false]
      expect(ix.accounts.map { |m| [m.pubkey, m.signer, m.writable] }).to eq([
                                                                               [wallet, true, true],
                                                                               [wallet_ata, false, true],
                                                                               [wallet, false, false],
                                                                               [wsol_mint, false, false],
                                                                               [system_prog, false, false],
                                                                               [token_prog, false, false],
                                                                               rent
                                                                             ])
    end

    it "pins create_idempotent: single 0x01 byte, same accounts" do
      create = described_class::ATA.create(payer: wallet, associated_token_account: wallet_ata, owner: wallet,
                                           mint: wsol_mint)
      idem = described_class::ATA.create_idempotent(payer: wallet, associated_token_account: wallet_ata, owner: wallet,
                                                    mint: wsol_mint)

      expect(idem.data.bytes).to eq([1])
      expect(idem.accounts).to eq(create.accounts)
    end

    it "switches the token program account for Token-2022 derivations" do
      ix = described_class::ATA.create_idempotent(
        payer: wallet, associated_token_account: wallet_ata, owner: wallet, mint: wsol_mint,
        token_program_id: t2022_prog
      )

      expect(ix.accounts[5].pubkey).to eq(t2022_prog)
    end
  end

  describe "Solana::Wire::Instructions::ComputeBudget" do
    it "pins set_compute_unit_limit: u8 tag 2 + u32 LE units" do
      ix = described_class::ComputeBudget.set_compute_unit_limit(units: 300_000)

      expect(ix.program_id).to eq("ComputeBudget111111111111111111111111111111")
      expect(ix.accounts).to be_empty
      expect(ix.data.unpack1("H*")).to eq("02e0930400")
    end

    it "pins set_compute_unit_price: u8 tag 3 + u64 LE micro-lamports" do
      ix = described_class::ComputeBudget.set_compute_unit_price(micro_lamports: 5000)

      expect(ix.data.unpack1("H*")).to eq("038813000000000000")
    end

    it "rejects unit limits outside u32" do
      expect { described_class::ComputeBudget.set_compute_unit_limit(units: 2**32) }
        .to raise_error(described_class::AmountOutOfRange)
    end
  end

  describe "value objects" do
    it "validates pubkeys and freezes instruction parts" do
      expect { described_class::AccountMeta.new(pubkey: "not$$valid", signer: true, writable: true) }
        .to raise_error(Solana::Wire::Addresses::InvalidAddress)

      ix = described_class::System.transfer(from: wallet, to: dest_ata, lamports: 1)
      expect(ix.accounts).to be_frozen
      expect(ix.data).to be_frozen
    end

    it "rejects non-AccountMeta account lists" do
      expect do
        described_class::Instruction.new(program_id: system_prog, accounts: [wallet], data: "")
      end.to raise_error(Solana::Wire::InvalidInput, /AccountMeta/)
    end
  end
end
