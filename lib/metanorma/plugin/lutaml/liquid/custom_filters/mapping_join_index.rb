# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # Lexical-only: without this, ::Liquid (the gem) captures the
      # namespace when liquid is required before this file, and the
      # filter lands on ::Liquid::CustomFilters instead of the module
      # registered with the Liquid environment.
      const_set(:Liquid, Module.new) unless const_defined?(:Liquid, false)

      module Liquid
        module CustomFilters
          VALID_KEY_SIZES = [1, 3].freeze

          # Builds a join index from a mapping_keys table — the
          # newline/comma-separated `attr=>ns|Class` (one-part key) and
          # `pkg|class|attr=>ns|Class` (three-part key) entries the
          # klass-table templates scan linearly per attribute. Returns
          # { "one" => { "attr::Class" => ns },
          #   "three" => { "pkg::attr::Class" => ns } } with first
          # occurrence winning per key, matching the linear scan's
          # first-match-with-break semantics. Row emission probes the
          # one-part key first (the tables list one-part entries first)
          # and falls back to the three-part key, replacing the
          # O(entries) scan with an O(1) lookup.
          def lutaml_join_index(input)
            one = {}
            three = {}
            entries(input).each do |key_fields, target_ns, target_class|
              if key_fields.size == 3
                key = "#{key_fields[0]}::#{key_fields[2]}::#{target_class}"
                three[key] ||= target_ns
              else
                one["#{key_fields[0]}::#{target_class}"] ||= target_ns
              end
            end
            { "one" => one, "three" => three }
          end

          private

          # Parses each non-empty line into
          # [key_fields, target_ns, target_class]; nil for lines without
          # a target or whose key is neither one- nor three-part.
          def entries(input)
            input.to_s.split(/[\n,]/).filter_map do |line|
              parse_entry(line.strip)
            end
          end

          def parse_entry(entry)
            return if entry.empty?

            key_part, target_part = entry.split("=>")
            return if target_part.nil?

            target_ns, target_class = target_part.split("|")
            return if blank?(target_ns) || blank?(target_class)

            key_fields = key_part.split("|")
            return unless VALID_KEY_SIZES.include?(key_fields.size)

            [key_fields, target_ns, target_class]
          end

          def blank?(value)
            value.nil? || value.empty?
          end
        end
      end
    end
  end
end
