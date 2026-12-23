# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # Per-Ractor storage for the plugin's shared state.
      #
      # metanorma compiles documents in non-main Ractors, where neither a
      # module instance variable nor a mutable constant can be read or
      # written (Ractor::IsolationError). Ractor.current[...] storage is
      # local to one Ractor and lives as long as it does: in the main
      # Ractor that is the process-wide store, in a worker it is that
      # worker's own copy, so the documents a worker compiles keep sharing
      # the caches.
      module RactorStore
        class << self
          # The value under +key+, built by the block once per Ractor.
          def fetch(key)
            store = Ractor.current[key]
            return store unless store.nil?

            Ractor.current[key] = yield
          end

          # Drops the value under +key+ in this Ractor.
          def reset!(key)
            Ractor.current[key] = nil
          end
        end
      end
    end
  end
end
