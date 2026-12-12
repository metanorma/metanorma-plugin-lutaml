# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # Use-ordered, byte-budgeted store of parsed XMI slice graphs.
      #
      # A package slice parses into a graph several times the size of its
      # XML, and a plateau-scale document touches dozens of packages whose
      # closures overlap: caching every parse keeps dozens of partially
      # duplicated graphs alive at once. This store keeps only the most
      # recently used graphs under a byte budget (proxied by the slice's
      # XML size, which scales linearly with the graph), evicting
      # coldest-first. The slice XML strings stay available in
      # XmiPartialLoadRegistry, so an evicted entry re-parses from the
      # held string without another pass over the source export.
      class SliceGraphCache
        Entry = Struct.new(:key, :used, :bytes, :value, keyword_init: true)

        DEFAULT_BUDGET_BYTES = 1024 * 1024 * 1024

        def initialize(budget_bytes: SliceGraphCache.default_budget,
                       size_hint: SliceGraphCache.method(:registry_size_hint))
          @budget_bytes = budget_bytes
          @size_hint = size_hint
          @entries = {}
          @total_bytes = 0
          @clock = 0
          @mutex = Mutex.new
        end

        def self.default_budget
          mb = ENV.fetch("METANORMA_XMI_SLICE_BUDGET_MB", nil)
          return DEFAULT_BUDGET_BYTES unless mb

          mb.to_i * 1024 * 1024
        end

        # Production cost proxy: the prepared slice's XML size scales
        # linearly with its parse's live footprint.
        def self.registry_size_hint(key)
          XmiPartialLoadRegistry.slice_bytes(key).to_i
        end

        def fetch(key)
          @mutex.synchronize do
            entry = @entries[key]
            if entry
              entry.used = @clock += 1
              return entry.value
            end

            value = yield
            account(key, value)
            value
          end
        end

        def total_bytes
          @mutex.synchronize { @total_bytes }
        end

        def entry_count
          @mutex.synchronize { @entries.size }
        end

        # Drop every cached graph: called when the next document's slice
        # preparation retires the previous document's macros, whose
        # graphs nothing reads anymore.
        def clear
          @mutex.synchronize do
            @entries.clear
            @total_bytes = 0
          end
        end

        private

        def account(key, value)
          bytes = @size_hint.call(key)
          @entries[key] = Entry.new(key: key, used: @clock += 1,
                                    bytes: bytes, value: value)
          @total_bytes += bytes
          evict_while_over_budget
        end

        def evict_while_over_budget
          while @total_bytes > @budget_bytes && @entries.size > 1
            coldest = @entries.values.min_by(&:used)
            @entries.delete(coldest.key)
            @total_bytes -= coldest.bytes
          end
        end
      end
    end
  end
end
