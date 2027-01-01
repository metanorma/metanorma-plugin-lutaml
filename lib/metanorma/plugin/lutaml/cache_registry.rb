# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # The plugin's long-lived caches, each per Ractor; clear_all drops
      # those of the calling Ractor.
      module CacheRegistry
        def self.xmi_cache
          XmiCache.xmi_parse_cache
        end

        def self.xsd_cache
          require_relative "lutaml_xsd_preprocessor"
          Model::LutamlXsdPreprocessor.cache
        end

        def self.jsonschema_cache
          require_relative "lutaml_jsonschema_preprocessor"
          Model::LutamlJsonschemaPreprocessor.cache
        end

        def self.clear_all
          xmi_cache.clear
          xsd_cache.clear
          jsonschema_cache.clear
        end
      end
    end
  end
end
