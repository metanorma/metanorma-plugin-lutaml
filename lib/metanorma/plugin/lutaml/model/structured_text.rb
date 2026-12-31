# frozen_string_literal: true

require_relative "../json2_text_preprocessor"
require_relative "../yaml2_text_preprocessor"
require_relative "../data2_text_preprocessor"

module Metanorma
  module Plugin
    module Lutaml
      module Model
        # The structured-text directives (`[yaml2text,...]`,
        # `[json2text,...]`, `[data2text,...]`) in the model front end:
        # the preprocessors' rendering over their data files, with source
        # text in place of an Asciidoctor reader.
        class StructuredText < LinePreprocessor
          def process_source(text)
            self.class::PROCESSOR.new.render_text(@document, text)
          end

          class Json2Text < StructuredText
            PROCESSOR = ::Metanorma::Plugin::Lutaml::Model::Json2TextPreprocessor
          end

          class Yaml2Text < StructuredText
            PROCESSOR = ::Metanorma::Plugin::Lutaml::Model::Yaml2TextPreprocessor
          end

          class Data2Text < StructuredText
            PROCESSOR = ::Metanorma::Plugin::Lutaml::Model::Data2TextPreprocessor
          end
        end
      end
    end
  end
end
