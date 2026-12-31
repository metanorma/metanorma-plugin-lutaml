# frozen_string_literal: true

require_relative "ea_xmi"
require_relative "structured_text"
require_relative "../lutaml_data_preprocessor"
require_relative "../lutaml_preprocessor"
require_relative "../lutaml_xsd_preprocessor"
require_relative "../lutaml_jsonschema_preprocessor"

module Metanorma
  module Plugin
    module Lutaml
      module Model
        # The LutaML data, EXPRESS, XSD and JSON Schema preprocessors: their
        # directive blocks are expanded over the source text by the
        # BasePreprocessor subclasses' render_text.
        class BasePreprocessorAdapter < LinePreprocessor
          class << self
            attr_reader :processor
          end

          def process_source(text)
            self.class.processor.new.render_text(@document, text)
          end
        end

        class LutamlData < BasePreprocessorAdapter
          @processor = ::Metanorma::Plugin::Lutaml::Model::LutamlDataPreprocessor
        end

        class Express < BasePreprocessorAdapter
          @processor = ::Metanorma::Plugin::Lutaml::Model::LutamlPreprocessor
        end

        class Xsd < BasePreprocessorAdapter
          @processor = ::Metanorma::Plugin::Lutaml::Model::LutamlXsdPreprocessor
        end

        class Jsonschema < BasePreprocessorAdapter
          @processor = ::Metanorma::Plugin::Lutaml::Model::LutamlJsonschemaPreprocessor
        end

        # Source-text preprocessing for the model front end: the plugin's
        # line-based preprocessors applied in their processing order. Each
        # processor is a no-op on files without its directive.
        class Source
          PROCESSORS = [
            UmlDatamodelDescription,
            EaXmi,
            EaUml,
            StructuredText::Json2Text,
            StructuredText::Yaml2Text,
            StructuredText::Data2Text,
            LutamlData,
            Express,
            Xsd,
            Jsonschema,
            XmiUml,
          ].freeze

          def initialize(document)
            @document = document
          end

          def process(text)
            PROCESSORS.reduce(text) do |current, processor|
              processor.new(@document).process(current)
            end
          end
        end
      end
    end
  end
end
