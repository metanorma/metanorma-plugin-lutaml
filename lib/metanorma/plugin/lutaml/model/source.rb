# frozen_string_literal: true

require_relative "ea_xmi"

module Metanorma
  module Plugin
    module Lutaml
      module Model
        # Source-text preprocessing for the model front end: the plugin's
        # line-based preprocessors applied in their legacy registration
        # order. Each processor is a no-op on files without its directive.
        class Source
          PROCESSORS = [
            UmlDatamodelDescription,
            EaXmi,
            EaUml,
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
