# frozen_string_literal: true

require "set"

module Metanorma
  module Plugin
    module Lutaml
      # The model-reference inventories the XMI templates produce. Stored on
      # the document attributes so the inline references the templates emit
      # can be checked against the anchors the model defined, without the
      # Asciidoctor inline-macro processor.
      module XmiModelInventory
        INVENTORY_ATTRIBUTE = "lutaml_model_anchors"
        ANCHORABLE_ATTRIBUTE = "lutaml_model_anchorable"

        class << self
          def register(document, anchors)
            document.attributes[INVENTORY_ATTRIBUTE] ||= {}
            document.attributes[INVENTORY_ATTRIBUTE]
              .merge!(anchors) { |_, old, new| new || old }
          end

          def register_anchorable(document, ids)
            document.attributes[ANCHORABLE_ATTRIBUTE] ||= Set.new
            document.attributes[ANCHORABLE_ATTRIBUTE].merge(ids)
          end
        end
      end
    end
  end
end
