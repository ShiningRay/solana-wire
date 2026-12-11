# frozen_string_literal: true

module Solana
  module Wire
    module Message
      # Message compilation from Instructions::Instruction value objects.
      #
      # Static keys are ordered writable signers, readonly signers, writable
      # non-signers, readonly non-signers; the payer is always first.
      # Duplicate accounts are merged with OR-combined signer/writable flags.
      # ALT content must be provided by the caller; the gem never fetches
      # tables.
      module Compiler
        module_function

        def compile(version:, payer:, instructions:, recent_blockhash:, address_table_lookups:)
          validate_compile_inputs!(instructions, address_table_lookups)

          merged = merge_accounts(payer, instructions, address_table_lookups)
          ordered_keys = groups_of(merged).flatten
          key_index = ordered_keys.each_with_index.to_h

          Compiled.new(
            version: version,
            header: compute_header(merged),
            account_keys: ordered_keys,
            recent_blockhash: recent_blockhash,
            instructions: compile_instructions(instructions, key_index),
            address_table_lookups: compile_lookups(address_table_lookups, key_index)
          )
        end

        def validate_compile_inputs!(instructions, address_table_lookups)
          unless instructions.is_a?(Array) && instructions.all?(Instructions::Instruction)
            raise InvalidMessage, "instructions must be an Array of Instructions::Instruction"
          end
          return if address_table_lookups.is_a?(Array) && address_table_lookups.all?(AddressTableLookup)

          raise InvalidMessage, "address_table_lookups must be an Array of Message::AddressTableLookup"
        end

        # Insertion-ordered merge: { pubkey => [signer, writable] } with
        # OR-combined flags; the payer is inserted first.
        def merge_accounts(payer, instructions, address_table_lookups)
          accounts = {}
          upsert = ->(pubkey, signer, writable) { upsert_meta(accounts, pubkey, signer, writable) }

          upsert.call(payer, true, true) # fee payer first
          instructions.each { |instruction| upsert_instruction(upsert, instruction) }
          address_table_lookups.each { |lookup| upsert.call(lookup.account, false, false) }
          accounts
        end

        def upsert_instruction(upsert_proc, instruction)
          instruction.accounts.each { |meta| upsert_proc.call(meta.pubkey, meta.signer, meta.writable) }
          upsert_proc.call(instruction.program_id, false, false)
        end

        def upsert_meta(accounts, pubkey, signer, writable)
          meta = accounts[pubkey]
          if meta
            meta[0] ||= signer
            meta[1] ||= writable
          else
            accounts[pubkey] = [signer, writable]
          end
        end

        def groups_of(accounts)
          writable_signers, readonly_signers, writable_others, readonly_others = Array.new(4) { [] }
          accounts.each do |pubkey, (signer, writable)|
            group = if signer
                      writable ? writable_signers : readonly_signers
                    else
                      writable ? writable_others : readonly_others
                    end
            group << pubkey
          end
          [writable_signers, readonly_signers, writable_others, readonly_others]
        end

        def compute_header(merged)
          signers = merged.count { |_pubkey, (signer, _writable)| signer }
          readonly_signers = merged.count { |_pubkey, (signer, writable)| signer && !writable }
          readonly_others = merged.count { |_pubkey, (signer, writable)| !signer && !writable }
          [signers, readonly_signers, readonly_others]
        end

        def compile_instructions(instructions, key_index)
          instructions.map do |ix|
            CompiledInstruction.new(
              program_id_index: key_index.fetch(ix.program_id),
              account_indexes: ix.accounts.map { |meta| key_index.fetch(meta.pubkey) },
              data: ix.data
            )
          end
        end

        def compile_lookups(address_table_lookups, key_index)
          address_table_lookups.map do |lookup|
            CompiledAddressTableLookup.new(
              account_key_index: key_index.fetch(lookup.account),
              writable_indexes: lookup.writable_indexes,
              readonly_indexes: lookup.readonly_indexes
            )
          end
        end
      end
    end
  end
end
