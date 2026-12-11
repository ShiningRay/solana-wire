# frozen_string_literal: true

module Solana
  module Wire
    # M1 instruction builders (docs/ARCHITECTURE.md §3.4): stateless methods
    # producing frozen Instruction value objects with fixed wire layouts.
    #
    # Every builder validates its amounts as raw-unit Integers (negative,
    # overflowing and fractional values are rejected) and its pubkeys as
    # canonical base58. Wire data bytes are pinned by explicit layouts —
    # being Borsh-encoded does not make every tag a single byte.
    module Instructions
      class Error < Wire::Error; end

      # An amount/decimals value is outside the raw-unit range of its field.
      class AmountOutOfRange < Error; end

      # A Token-2022 extension is denied by the 0.1.0 policy matrix
      # (value semantics or unknown), see docs/ARCHITECTURE.md §3.4.1.
      class ExtensionDenied < Error
        REASONS = %i[value_semantic unknown].freeze

        attr_reader :extension, :reason

        def initialize(extension, reason)
          raise ArgumentError, "unknown denial reason: #{reason.inspect}" unless REASONS.include?(reason)

          @extension = extension
          @reason = reason
          super("token-2022 extension #{extension} denied (#{reason})")
        end
      end

      # One instruction account with its signer/writable flags.
      AccountMeta = Data.define(:pubkey, :signer, :writable) do
        def initialize(**attrs)
          Addresses.pubkey_bytes(attrs.fetch(:pubkey))
          super
        end
      end

      # A complete instruction: program id, ordered AccountMeta list and the
      # exact wire data bytes.
      Instruction = Data.define(:program_id, :accounts, :data) do
        def initialize(**attrs)
          Addresses.pubkey_bytes(attrs.fetch(:program_id))
          validate_accounts!(attrs.fetch(:accounts))
          data = attrs.fetch(:data)
          raise InvalidInput, "data must be a binary String" unless data.is_a?(String)

          super(
            program_id: attrs.fetch(:program_id),
            accounts: attrs.fetch(:accounts).freeze,
            data: data.b.freeze
          )
        end

        private

        def validate_accounts!(accounts)
          return if accounts.is_a?(Array) && accounts.all?(AccountMeta)

          raise InvalidInput, "accounts must be an Array of AccountMeta"
        end
      end

      module_function

      def u64_amount!(value, field)
        unless value.is_a?(Integer) && value.between?(0, Codec::Borsh::U64_MAX)
          raise AmountOutOfRange, "#{field} must be an Integer in 0..#{Codec::Borsh::U64_MAX}"
        end

        value
      end

      def u8_field!(value, field)
        unless value.is_a?(Integer) && value.between?(0, Codec::Borsh::U8_MAX)
          raise AmountOutOfRange, "#{field} must be an Integer in 0..#{Codec::Borsh::U8_MAX}"
        end

        value
      end

      # ---- System Program ---------------------------------------------

      # transfer: u32 LE tag 2 + u64 LE lamports.
      # System Program instruction builders.
      module System
        PROGRAM_ID = Addresses::SYSTEM_PROGRAM_ID
        TRANSFER_TAG = 2

        module_function

        def transfer(from:, to:, lamports:)
          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: [
              AccountMeta.new(pubkey: from, signer: true, writable: true),
              AccountMeta.new(pubkey: to, signer: false, writable: true)
            ],
            data: Codec::Borsh.encode do |writer|
              writer.u32(TRANSFER_TAG)
              writer.u64(Instructions.u64_amount!(lamports, "lamports"))
            end
          )
        end
      end

      # ---- SPL Token Program ------------------------------------------

      # SPL Token Program instruction builders.
      module SPLToken
        PROGRAM_ID = Addresses::TOKEN_PROGRAM_ID
        TRANSFER_TAG = 3
        TRANSFER_CHECKED_TAG = 12

        module_function

        # transfer: u8 tag 3 + u64 LE amount.
        def transfer(source:, destination:, authority:, amount:)
          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: [
              AccountMeta.new(pubkey: source, signer: false, writable: true),
              AccountMeta.new(pubkey: destination, signer: false, writable: true),
              AccountMeta.new(pubkey: authority, signer: true, writable: false)
            ],
            data: Codec::Borsh.encode do |writer|
              writer.u8(TRANSFER_TAG)
              writer.u64(Instructions.u64_amount!(amount, "amount"))
            end
          )
        end

        # transfer_checked: u8 tag 12 + u64 LE amount + u8 decimals.
        def transfer_checked(source:, mint:, destination:, authority:, amount:, decimals:)
          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: [
              AccountMeta.new(pubkey: source, signer: false, writable: true),
              AccountMeta.new(pubkey: mint, signer: false, writable: false),
              AccountMeta.new(pubkey: destination, signer: false, writable: true),
              AccountMeta.new(pubkey: authority, signer: true, writable: false)
            ],
            data: Codec::Borsh.encode do |writer|
              writer.u8(TRANSFER_CHECKED_TAG)
              writer.u64(Instructions.u64_amount!(amount, "amount"))
              writer.u8(Instructions.u8_field!(decimals, "decimals"))
            end
          )
        end
      end

      # ---- Token-2022 Program -----------------------------------------

      # Token-2022 Program instruction builders plus the 0.1.0 extension policy.
      module Token2022
        PROGRAM_ID = Addresses::TOKEN_2022_PROGRAM_ID
        TRANSFER_CHECKED_TAG = 12

        # 0.1.0 extension policy (docs/ARCHITECTURE.md §3.4.1). Names are the
        # canonical snake_case symbols; anything not listed is unknown and
        # therefore denied.
        PASSED_EXTENSIONS = %i[
          immutable_owner
          memo_transfer
          metadata_pointer
          token_metadata
          group_pointer
          token_group
        ].freeze

        DENIED_EXTENSIONS = %i[
          transfer_fee_config
          transfer_fee_amount
          transfer_hook
          transfer_hook_account
          confidential_transfer_mint
          confidential_transfer_account
          confidential_transfer_fee_config
          confidential_transfer_fee_amount
          interest_bearing_config
          non_transferable
          non_transferable_account
          permanent_delegate
          default_account_state
          cpi_guard
        ].freeze

        # Accept/deny gate over caller-provided extension metadata (§3.4.1);
        # separated from serialization: the TransferChecked wire layout is
        # identical regardless of extensions.
        module ExtensionPolicy
          module_function

          # Raises ExtensionDenied for the first denied or unknown extension.
          def enforce(mint_extensions)
            raise ArgumentError, "mint_extensions must be an explicit Array (nil rejected)" if mint_extensions.nil?
            raise InvalidInput, "mint_extensions must be an Array" unless mint_extensions.is_a?(Array)

            mint_extensions.each do |extension|
              name = extension.to_sym
              next if PASSED_EXTENSIONS.include?(name)
              raise ExtensionDenied.new(name, :value_semantic) if DENIED_EXTENSIONS.include?(name)

              raise ExtensionDenied.new(name, :unknown)
            end
            nil
          end
        end

        module_function

        # transfer_checked on Token-2022: same wire layout as SPL Token
        # (u8 tag 12 + u64 LE amount + u8 decimals), different program id,
        # plus the extension policy gate.
        def transfer_checked(source:, mint:, destination:, authority:, amount:, decimals:, mint_extensions:)
          ExtensionPolicy.enforce(mint_extensions)
          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: [
              AccountMeta.new(pubkey: source, signer: false, writable: true),
              AccountMeta.new(pubkey: mint, signer: false, writable: false),
              AccountMeta.new(pubkey: destination, signer: false, writable: true),
              AccountMeta.new(pubkey: authority, signer: true, writable: false)
            ],
            data: Codec::Borsh.encode do |writer|
              writer.u8(TRANSFER_CHECKED_TAG)
              writer.u64(Instructions.u64_amount!(amount, "amount"))
              writer.u8(Instructions.u8_field!(decimals, "decimals"))
            end
          )
        end
      end

      # ---- Associated Token Account Program ---------------------------

      # Associated Token Account Program instruction builders.
      module ATA
        PROGRAM_ID = Addresses::ASSOCIATED_TOKEN_PROGRAM_ID
        SYSVAR_RENT_PUBKEY = "SysvarRent111111111111111111111111111111111"
        CREATE_IDEMPOTENT_TAG = 1

        module_function

        def meta_accounts(payer:, associated_token_account:, owner:, mint:, token_program_id:)
          [
            AccountMeta.new(pubkey: payer, signer: true, writable: true),
            AccountMeta.new(pubkey: associated_token_account, signer: false, writable: true),
            AccountMeta.new(pubkey: owner, signer: false, writable: false),
            AccountMeta.new(pubkey: mint, signer: false, writable: false),
            AccountMeta.new(pubkey: System::PROGRAM_ID, signer: false, writable: false),
            AccountMeta.new(pubkey: token_program_id, signer: false, writable: false),
            AccountMeta.new(pubkey: SYSVAR_RENT_PUBKEY, signer: false, writable: false)
          ]
        end

        # create: mainnet-compatible empty data, fixed seven accounts.
        def create(payer:, associated_token_account:, owner:, mint:, token_program_id: Addresses::TOKEN_PROGRAM_ID)
          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: meta_accounts(
              payer: payer,
              associated_token_account: associated_token_account,
              owner: owner,
              mint: mint,
              token_program_id: token_program_id
            ),
            data: "".b
          )
        end

        # create_idempotent: single 0x01 data byte, same accounts.
        def create_idempotent(payer:, associated_token_account:, owner:, mint:, token_program_id: Addresses::TOKEN_PROGRAM_ID)
          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: meta_accounts(
              payer: payer,
              associated_token_account: associated_token_account,
              owner: owner,
              mint: mint,
              token_program_id: token_program_id
            ),
            data: Codec::Borsh.encode { |writer| writer.u8(CREATE_IDEMPOTENT_TAG) }
          )
        end
      end

      # ---- Compute Budget Program -------------------------------------

      # Compute Budget Program instruction builders.
      module ComputeBudget
        PROGRAM_ID = "ComputeBudget111111111111111111111111111111"
        SET_COMPUTE_UNIT_LIMIT_TAG = 2
        SET_COMPUTE_UNIT_PRICE_TAG = 3

        module_function

        # set_compute_unit_limit: u8 tag 2 + u32 LE units.
        def set_compute_unit_limit(units:)
          unless units.is_a?(Integer) && units.between?(0, Codec::Borsh::U32_MAX)
            raise AmountOutOfRange, "units must be an Integer in 0..#{Codec::Borsh::U32_MAX}"
          end

          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: [],
            data: Codec::Borsh.encode do |writer|
              writer.u8(SET_COMPUTE_UNIT_LIMIT_TAG)
              writer.u32(units)
            end
          )
        end

        # set_compute_unit_price: u8 tag 3 + u64 LE micro-lamports.
        def set_compute_unit_price(micro_lamports:)
          Instruction.new(
            program_id: PROGRAM_ID,
            accounts: [],
            data: Codec::Borsh.encode do |writer|
              writer.u8(SET_COMPUTE_UNIT_PRICE_TAG)
              writer.u64(Instructions.u64_amount!(micro_lamports, "micro_lamports"))
            end
          )
        end
      end
    end
  end
end
