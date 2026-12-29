# frozen_string_literal: true

require "ceradoc"

module Metanorma
  module Plugin
    module Lutaml
      module Model
        # Expands the plugin's inline `lutaml_table::[...]` macros in a parsed
        # CoreModel into typed CrossReferenceElements pointing at the model
        # sections the EA/XMI preprocessors generated. The entity ids come
        # from the document context's `lutaml_entity_id` map, filled by
        # XmiContextBuilder#fill_in_entities_refs_attributes while the
        # preprocessors ran.
        #
        # A reference whose entity id is unknown is removed, matching the
        # legacy inline macro processor, which returned nil for an unknown
        # entity.
        class EntityReference
          MACRO_PATTERN = /lutaml_table::\[([^\]]*)\]/
          ATTRIBUTE_PATTERN = /
            ([A-Za-z_][A-Za-z0-9_-]*)\s*=\s*
            (?:"([^"]*)"|'([^']*)'|“([^”]*)”|([^,\s\]]+))
          /x
          TABLE_OPTIONS = %w[class enum data_type].freeze
          ENTITY_ID_ATTRIBUTE = "lutaml_entity_id"

          def initialize(document)
            @document = document
            @entity_ids = document.attributes[ENTITY_ID_ATTRIBUTE] || {}
          end

          def expand(model)
            transform_node(model)
            model
          end

          private

          def transform_node(node)
            return node unless node.is_a?(::Ceradoc::CoreModel::Base)
            if node.is_a?(::Ceradoc::CoreModel::TextContent)
              return expand_text(node)
            end

            transform_children(node)
            node
          end

          def transform_children(node)
            if node.is_a?(::Ceradoc::CoreModel::StructuralElement) ||
               node.is_a?(::Ceradoc::CoreModel::ChildrenContent) ||
               node.is_a?(::Ceradoc::CoreModel::Term)
              replace_collection(node, :children, node.children)
            end
            if node.is_a?(::Ceradoc::CoreModel::InlineElement) &&
               !Array(node.nested_elements).empty?
              replace_collection(node, :nested_elements, node.nested_elements)
            end
            transform_special_children(node)
          end

          def transform_special_children(node)
            case node
            when ::Ceradoc::CoreModel::ListBlock
              Array(node.items).each { |item| transform_node(item) }
            when ::Ceradoc::CoreModel::DefinitionList
              Array(node.items).each { |item| transform_definition_item(item) }
            when ::Ceradoc::CoreModel::Table
              Array(node.rows).each do |row|
                Array(row.cells).each { |cell| transform_node(cell) }
              end
            end
          end

          def transform_definition_item(item)
            transform_collection_attr(item, :attached_children,
                                      item.attached_children)
            transform_node(item.nested) if item.nested
            transform_collection_attr(item, :term_children, item.term_children)
            transform_collection_attr(item, :definition_children,
                                      item.definition_children)
          end

          def transform_collection_attr(item, attr, collection)
            replacement = expand_array(collection)
            return if replacement.equal?(collection)

            item.public_send(:"#{attr}=", replacement)
          end

          def expand_array(collection)
            array = Array(collection)
            return collection if array.empty?

            changed = false
            result = []
            array.each do |child|
              if child.is_a?(::Ceradoc::CoreModel::Base)
                transformed = transform_node(child)
                if transformed.is_a?(Array)
                  result.concat(transformed)
                  changed = true
                else
                  result << transformed
                  changed ||= !transformed.equal?(child)
                end
              else
                result << child
              end
            end
            changed ? result : collection
          end

          def replace_collection(node, attr, collection)
            array = Array(collection)
            return if array.empty?

            changed = false
            result = []
            array.each do |child|
              transformed = transform_node(child)
              if transformed.is_a?(Array)
                result.concat(transformed)
                changed = true
              else
                result << transformed
                changed ||= !transformed.equal?(child)
              end
            end
            node.public_send(:"#{attr}=", result) if changed
          end

          def expand_text(text_node)
            text = text_node.text.to_s
            return text_node unless text.include?("lutaml_table::")

            matches = []
            text.scan(MACRO_PATTERN) do
              match = Regexp.last_match
              matches << [match.begin(0), match.end(0), match[1]]
            end
            return text_node if matches.empty?

            result = []
            cursor = 0
            matches.each do |start_pos, end_pos, attr_text|
              if start_pos > cursor
                result << text_segment(text_node, text[cursor...start_pos])
              end
              xmi_id = resolve_entity_id(attr_text)
              result << cross_reference(xmi_id) if xmi_id
              cursor = end_pos
            end
            result << text_segment(text_node, text[cursor..]) if
              cursor < text.length
            result
          end

          def text_segment(text_node, value)
            copy = text_node.dup
            copy.text = value
            copy
          end

          def cross_reference(xmi_id)
            ::Ceradoc::CoreModel::CrossReferenceElement.new(
              target: "section-#{xmi_id}",
            )
          end

          def resolve_entity_id(attr_text)
            attrs = parse_macro_attributes(attr_text)
            keyword = TABLE_OPTIONS.find { |option| attrs[option] }
            entity_key = [keyword, attrs["package"], attrs[keyword]]
              .compact.join(":")
            @entity_ids[entity_key]
          end

          def parse_macro_attributes(attr_text)
            attrs = {}
            attr_text.scan(ATTRIBUTE_PATTERN) do
              match = Regexp.last_match
              value = match[2] || match[3] || match[4] || match[5]
              attrs[match[1]] = value
            end
            attrs
          end
        end
      end
    end
  end
end
