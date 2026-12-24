# frozen_string_literal: true

require "liquid"
require "asciidoctor"
require "asciidoctor/reader"
require "lutaml/uml"
require "ea/xmi"

module Metanorma
  module Plugin
    module Lutaml
      #  Macro for quick rendering of datamodel attributes/values table
      # TODO: merge with lutaml_ea_xmi
      class LutamlUmlDatamodelDescriptionPreprocessor <
          ::Asciidoctor::Extensions::Preprocessor
        include LutamlEaXmiBase

        MACRO_REGEXP =
          /\A\[lutaml_uml_datamodel_description,([^,]+),?(.+)?\]/

        private

        def parse_result_document(full_path, guidance)
          EaSourceDocument.liquid_drops(full_path, guidance)
        end
        SealedExtensionConfig.seal!(self)
      end
    end
  end
end
