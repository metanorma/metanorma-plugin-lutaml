# frozen_string_literal: true

require "ceradoc"

module Metanorma
  module Plugin
    module Lutaml
      module Model
        # Expands the plugin's inline `lutaml_table::[...]` and
        # `lutaml_figure::[...]` macros in a parsed CoreModel into typed
        # CrossReferenceElements pointing at the model sections and figures
        # the EA/XMI preprocessors generated. The ids come from the document
        # context's `lutaml_entity_id` and `lutaml_figure_id` maps, filled by
        # XmiContextBuilder while the preprocessors ran.
        #
        # A reference whose id is unknown is removed, matching the legacy
        # inline macro processors, which returned nil for an unknown entity.
        #
        # The XMI templates also link model entities with native
        # `<<section-<id>,<label>>>` xrefs. Links to ids the XMI never
        # declares (attribute types and association ends present solely as
        # idrefs) degrade to plain text; XMI-declared entities keep their
        # link even when the current template does not render their section,
        # and take their model name as label when the template left it empty.
        class EntityReference
          MACRO_PATTERN = /lutaml_(table|figure)::\[([^\]]*)\]/
          MODEL_XREF_PATTERN = /(?<!\\)<<section-([^,\s>]+)(?:,([^>]*))?>>/
          SOURCE_ANCHOR_PATTERN = /\[\[([^\]\s]+)\]\]/
          LITERAL_FENCE = /\A(?:-{4,}|\.{4,}|\+{4,}|\/{4,})\z/
          ATTRIBUTE_PATTERN = /
            ([A-Za-z_][A-Za-z0-9_-]*)\s*=\s*
            (?:"([^"]*)"|'([^']*)'|“([^”]*)”|([^,\s\]]+))
          /x
          TABLE_OPTIONS = %w[class enum data_type].freeze
          ENTITY_ID_ATTRIBUTE = "lutaml_entity_id"
          FIGURE_ID_ATTRIBUTE = "lutaml_figure_id"
          INVENTORY_ATTRIBUTE = "lutaml_model_anchors"
          ANCHORABLE_ATTRIBUTE = "lutaml_model_anchorable"

          def initialize(document)
            @document = document
            @entity_ids = document.attributes[ENTITY_ID_ATTRIBUTE] || {}
            @figure_ids = document.attributes[FIGURE_ID_ATTRIBUTE] || {}
            @inventory = document.attributes[INVENTORY_ATTRIBUTE] || {}
            @anchorable = Array(document.attributes[ANCHORABLE_ATTRIBUTE])
          end

          def expand(model)
            unless @inventory.empty? && @anchorable.empty?
              @anchor_ids = collect_anchor_ids(model)
            end
            transform_node(model)
            model
          end

          # Source-level counterpart of the model reference pass, for hosts
          # that expand the plugin's rendered AsciiDoc before parsing: the
          # never-declared model links become plain text and declared links
          # take their model name label. Escaped references and the content
          # of literal blocks are left untouched, as the parser keeps them.
          def expand_source(text)
            return text if @inventory.empty? && @anchorable.empty?

            anchored = text.scan(SOURCE_ANCHOR_PATTERN).flatten
            literal_fence = nil
            text.each_line.map do |line|
              stripped = line.strip
              if literal_fence
                literal_fence = nil if stripped == literal_fence
                next line
              end
              if LITERAL_FENCE.match?(stripped)
                literal_fence = stripped
                next line
              end
              expand_source_line(line, anchored)
            end.join
          end

          private

          def expand_source_line(line, anchored)
            line.gsub(MODEL_XREF_PATTERN) do
              id = Regexp.last_match(1)
              label = Regexp.last_match(2)
              reference_markup(id, label, anchored)
            end
          end

          def transform_node(node)
            return node unless node.is_a?(::Ceradoc::CoreModel::Base)
            if node.is_a?(::Ceradoc::CoreModel::TextContent)
              return expand_text(node)
            end
            if node.is_a?(::Ceradoc::CoreModel::CrossReferenceElement)
              return resolve_model_reference(node)
            end

            transform_children(node)
            node
          end

          # The explicit anchors the CoreModel defines for its sections.
          def collect_anchor_ids(model)
            ids = []
            each_core_node(model) do |node|
              id = node.id
              ids << id if id.is_a?(String) && !id.empty?
            end
            ids
          end

          def each_core_node(node, &block)
            return unless node.is_a?(::Ceradoc::CoreModel::Base)

            block.call(node)
            if node.is_a?(::Ceradoc::CoreModel::StructuralElement) ||
               node.is_a?(::Ceradoc::CoreModel::ChildrenContent) ||
               node.is_a?(::Ceradoc::CoreModel::Term)
              Array(node.children).each { |child| each_core_node(child, &block) }
            end
            if node.is_a?(::Ceradoc::CoreModel::InlineElement)
              Array(node.nested_elements).each do |child|
                each_core_node(child, &block)
              end
            end
            each_special_core_node(node, &block)
          end

          def each_special_core_node(node, &block)
            case node
            when ::Ceradoc::CoreModel::ListBlock
              Array(node.items).each { |item| each_core_node(item, &block) }
            when ::Ceradoc::CoreModel::DefinitionList
              Array(node.items).each do |item|
                each_core_definition_item(item, &block)
              end
            when ::Ceradoc::CoreModel::Table
              Array(node.rows).each do |row|
                Array(row.cells).each { |cell| each_core_node(cell, &block) }
              end
            end
          end

          def each_core_definition_item(item, &block)
            Array(item.attached_children).each { |child| each_core_node(child, &block) }
            each_core_node(item.nested, &block) if item.nested
            Array(item.term_children).each { |child| each_core_node(child, &block) }
            each_core_node(item.definition_children, &block) if
              item.definition_children.is_a?(::Ceradoc::CoreModel::Base)
            Array(item.definition_children).each do |child|
              each_core_node(child, &block) if child.is_a?(::Ceradoc::CoreModel::Base)
            end
          end

          def resolve_model_reference(node)
            return node if @inventory.empty? && @anchorable.empty?

            target = node.target.to_s
            return node unless target.start_with?("section-")

            id = target.delete_prefix("section-")
            resolved = reference_label(id, node.content)
            if suppress_link?(id)
              ::Ceradoc::CoreModel::TextContent.new(
                text: plain_reference_text(resolved, id),
              )
            else
              node.content = resolved if resolved != node.content
              node
            end
          end

          def reference_markup(id, label, anchored)
            resolved = reference_label(id, label)
            if suppress_link?(id, anchored)
              plain_reference_text(resolved, id)
            else
              target = "section-#{id}"
              if resolved.to_s.strip.empty?
                "<<#{target}>>"
              else
                "<<#{target},#{resolved}>>"
              end
            end
          end

          def suppress_link?(id, anchored = @anchor_ids || [])
            @inventory.key?(id) && !anchored.include?("section-#{id}") &&
              !@anchorable.include?(id)
          end

          def reference_label(id, label)
            name = @inventory[id]
            if name && (label.to_s.strip.empty? || label == id)
              name
            else
              label
            end
          end

          def plain_reference_text(label, id)
            label.to_s.strip.empty? ? id : label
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
            unless text.include?("lutaml_table::") ||
                text.include?("lutaml_figure::")
              return text_node
            end

            matches = []
            text.scan(MACRO_PATTERN) do
              match = Regexp.last_match
              matches << [match.begin(0), match.end(0), match[1], match[2]]
            end
            return text_node if matches.empty?

            result = []
            cursor = 0
            matches.each do |start_pos, end_pos, kind, attr_text|
              if start_pos > cursor
                result << text_segment(text_node, text[cursor...start_pos])
              end
              target = reference_target(kind, attr_text)
              result << cross_reference(target) if target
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

          def cross_reference(target)
            ::Ceradoc::CoreModel::CrossReferenceElement.new(
              target: target,
            )
          end

          def reference_target(kind, attr_text)
            case kind
            when "table"
              xmi_id = resolve_entity_id(attr_text)
              "section-#{xmi_id}" if xmi_id
            when "figure"
              xmi_id = resolve_figure_id(attr_text)
              "figure-#{xmi_id}" if xmi_id
            end
          end

          def resolve_entity_id(attr_text)
            attrs = parse_macro_attributes(attr_text)
            keyword = TABLE_OPTIONS.find { |option| attrs[option] }
            entity_key = [keyword, attrs["package"], attrs[keyword]]
              .compact.join(":")
            @entity_ids[entity_key]
          end

          def resolve_figure_id(attr_text)
            attrs = parse_macro_attributes(attr_text)
            diagram_key = [attrs["package"], attrs["name"]].compact.join(":")
            @figure_ids[diagram_key]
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
