# frozen_string_literal: true

require "stringio"
require "xmi"
require "ea/xmi"

module Metanorma
  module Plugin
    module Lutaml
      class XmiParseCache
        def initialize(max_size: 50)
          @parse_cache = CacheStore.new(max_size: max_size)
          @drop_cache = CacheStore.new(max_size: max_size)
          @slice_cache = SliceGraphCache.new
        end

        # slice: a XmiPartialLoadRegistry token; when given, the macro parses
        # the package slice prepared for it instead of the whole source.
        # Slice graphs are kept under a byte budget, not unboundedly: the
        # table macros of a large document walk dozens of packages whose
        # parsed closures overlap, and holding every graph at once costs
        # more than the source export itself.
        def fetch(full_path, retain: true, slice: nil)
          key = slice || full_path
          return fetch_unretained(full_path, slice) unless retain
          return fetch_slice(full_path, slice) if slice

          @parse_cache.fetch_or_store(key) do
            load_parsed(full_path, slice)
          end
        end

        def fetch_unretained(full_path, slice = nil)
          load_parsed(full_path, slice)
        end

        def fetch_drop(full_path, guidance: nil, slice: nil)
          parsed = fetch(full_path, slice: slice)
          @drop_cache.fetch_or_store([key_for(full_path, slice), guidance]) do
            ::Ea::Xmi::LiquidDrops::RootDrop.new(
              parsed.uml_document, guidance, parsed.drop_options
            )
          end
        end

        def clear
          @parse_cache.clear
          @drop_cache.clear
          @slice_cache.clear
        end

        # Slice graphs of the document that just finished compiling are
        # dead weight for the next one; called when its slice preparation
        # retires the previous document's macros.
        def clear_slices
          @slice_cache.clear
        end

        private

        def key_for(full_path, slice)
          slice || full_path
        end

        def fetch_slice(full_path, slice)
          @slice_cache.fetch(slice) do
            load_parsed(full_path, slice)
          end
        end

        # The prepared slice is parsed whole: assembling it already
        # streamed the source once, so nothing re-reads the original
        # export here.
        def load_parsed(full_path, slice)
          if slice
            xml = XmiPartialLoadRegistry.slice_string(slice)
            ::Ea::Xmi.load_graph(StringIO.new(xml))
          elsif full_path.downcase.end_with?(".qea")
            # Ea-native lazy rendering (#278): .qea sources feed the
            # klass-table drops straight from the SQLite rows — no XMI
            # graph materialization.
            ::Ea::Qea::LazyDrops.parsed_graph(full_path)
          else
            ::Ea::Xmi.load_graph(full_path)
          end
        end
      end
    end
  end
end
