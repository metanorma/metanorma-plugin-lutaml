# frozen_string_literal: true

require "ceradoc"
require "metanorma/document"

module Metanorma
  module Plugin
    module Lutaml
      module Model
        # Expands the plugin's block macros (`lutaml_klass_table::...`,
        # `lutaml_enum_table::...`, `lutaml_gml_dictionary::...`) in the
        # resolved CoreModel: the rendered AsciiDoc comes from the same
        # Liquid templates the plugin's templates define, and is parsed
        # through the model front end's AsciiDoc adapter so its source rules
        # apply.
        class BlockMacro
          include ::Metanorma::Plugin::Lutaml::LutamlGmlDictionaryBase
          include ::Metanorma::Plugin::Lutaml::LutamlEaXmiBase
          include ::Metanorma::Plugin::Lutaml::Content

          DEFAULT_KLASS_TEMPLATE = File.expand_path(
            "../liquid_templates/_klass_table.liquid", __dir__
          )
          DEFAULT_ENUM_TEMPLATE = File.expand_path(
            "../liquid_templates/_enum_table.liquid", __dir__
          )
          DIRECTIVE = /\A(lutaml_klass_table|lutaml_enum_table|lutaml_gml_dictionary)::([^\[]*)\[(.*)\]\s*\z/m
          ATTRIBUTE = /([A-Za-z_][A-Za-z0-9_-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^,\s\]]+))/
          CONTEXT_NAME = "klass"
          ENUM_CONTEXT_NAME = "enum"
          SKIP_ATTRIBUTES = %i[
            element_order metadata_entries element_attributes edges
          ].freeze

          def initialize(document)
            @document = document
          end

          # Expands the block-macro lines of source +text+ in place: seeds
          # the XMI partial-load registry from the macro lines, then
          # replaces each macro line with the rendered AsciiDoc text. This
          # is the source-level path for hosts that expand before parsing;
          # the Ceradoc hook expands the resolved CoreModel (#expand).
          def self.expand_text(document, text)
            lines = text.lines(chomp: true)
            macro_lines = lines.map(&:strip)
              .select { |line| DIRECTIVE.match?(line) }
            return text if macro_lines.empty?

            ::Metanorma::Plugin::Lutaml::XmiPartialLoadRegistry
              .prepare(document, macro_lines)
            expander = new(document)
            rendered = lines.map { |line| expander.expand_line(line) }
            out = rendered.join("\n")
            out += "\n" if text.end_with?("\n") && !out.end_with?("\n")
            out
          end

          # Expands one source line: a block-macro line becomes the rendered
          # AsciiDoc; any other line is returned unchanged.
          def expand_line(line)
            stripped = line.strip
            return line unless DIRECTIVE.match?(stripped)

            rendered = render_macro(stripped)
            rendered.nil? ? line : rendered.chomp
          end

          # Prepare the XMI partial-load seeds before any table macro
          # renders: every block-macro line in the resolved document
          # seeds the package slices the renderer looks up.
          def self.prepare(document, model)
            lines = collect_macro_lines(model)
            inherit_whole_load_attribute(document, model)
            ::Metanorma::Plugin::Lutaml::XmiPartialLoadRegistry
              .prepare(document, lines)
          end

          # The `lutaml-ea-xmi-load` document attribute opts out of partial
          # loading; the CoreModel carries the source header attributes
          # parsed after the before_parse hook ran, so copy the value onto
          # the document context before the registry inspects it.
          def self.inherit_whole_load_attribute(document, model)
            return unless model.respond_to?(:attributes)

            value = document_attribute(model.attributes, "lutaml-ea-xmi-load")
            document.attributes["lutaml-ea-xmi-load"] = value.to_s unless value.nil?
          end

          def self.document_attribute(attributes, name)
            return nil unless attributes
            return attributes[name] if attributes.is_a?(Hash)

            entry = Array(attributes.entries).find do |attribute|
              attribute.respond_to?(:key) && attribute.key.to_s == name
            end
            entry.respond_to?(:value) ? entry.value : nil
          end

          def self.collect_macro_lines(model)
            lines = []
            each_node(model) do |node|
              next unless macro_paragraph_node?(node)

              macro_text(node).each_line do |line|
                stripped = line.strip
                lines << stripped if stripped.start_with?("lutaml_")
              end
            end
            lines
          end

          def self.each_node(node, seen = {}.compare_by_identity, &blk)
            return unless node.is_a?(::Lutaml::Model::Serializable)
            return if seen[node]

            seen[node] = true
            yield node
            node.class.attributes.each_key do |name|
              next if SKIP_ATTRIBUTES.include?(name)

              value = node.public_send(name)
              if value.is_a?(Array)
                value.each { |child| each_node(child, seen, &blk) }
              elsif value.is_a?(::Lutaml::Model::Serializable)
                each_node(value, seen, &blk)
              end
            end
          end

          def self.macro_paragraph_node?(node)
            node.is_a?(::Ceradoc::CoreModel::ParagraphBlock) &&
              DIRECTIVE.match?(macro_text(node).strip)
          end

          def self.macro_text(node)
            children = Array(node.children)
            return node.content.to_s if children.empty?

            children.map do |child|
              child.is_a?(::Ceradoc::CoreModel::TextContent) ?
                child.text.to_s : ""
            end.join
          end

          def expand(model)
            expand_node(model)
            model
          end

          private

          def expand_node(node)
            return node unless node.is_a?(::Lutaml::Model::Serializable)
            if self.class.macro_paragraph_node?(node)
              return parse_rendered(render_macro(self.class.macro_text(node)))
            end

            node.class.attributes.each_key do |name|
              next if SKIP_ATTRIBUTES.include?(name)

              value = node.public_send(name)
              if value.is_a?(Array)
                replacement = expand_collection(value)
                node.public_send("#{name}=", replacement) unless
                  replacement.equal?(value)
              elsif value.is_a?(::Lutaml::Model::Serializable)
                expanded = expand_node(value)
                node.public_send("#{name}=", expanded) unless
                  expanded.equal?(value)
              end
            end
            node
          end

          def expand_collection(collection)
            changed = false
            result = []
            collection.each do |child|
              if child.is_a?(::Lutaml::Model::Serializable)
                expanded = expand_node(child)
                if expanded.is_a?(Array)
                  result.concat(expanded)
                  changed = true
                else
                  result << expanded
                  changed ||= !expanded.equal?(child)
                end
              else
                result << child
              end
            end
            changed ? result : collection
          end

          def render_macro(text)
            match = DIRECTIVE.match(text.strip) or return nil
            name, target, attr_text = match.captures
            attrs = parse_attributes(attr_text)
            case name
            when "lutaml_klass_table"
              render_klass_table(target.strip, attrs)
            when "lutaml_enum_table"
              render_enum_table(target.strip, attrs)
            when "lutaml_gml_dictionary"
              render_gml_dictionary(target.strip, attrs)
            end
          end

          def parse_attributes(text)
            attrs = {}
            text.to_s.scan(ATTRIBUTE) do |name, double, single, bare|
              attrs[name] = double || single || bare
            end
            attrs
          end

          def render_klass_table(target, attrs)
            @default_template = DEFAULT_KLASS_TEMPLATE
            xmi_path = get_xmi_path_for(@document, target, attrs)
            path = get_name_path(attrs)
            guidance = attrs["guidance"] &&
              get_guidance(@document, attrs["guidance"])
            klass = serialize_klass_or_datatype_drop_by_name(
              xmi_path, path, @document, guidance,
            )
            render_table_content(@document, klass, CONTEXT_NAME, attrs)
          end

          def render_enum_table(target, attrs)
            @default_template = DEFAULT_ENUM_TEMPLATE
            xmi_path = get_xmi_path_for(@document, target, attrs)
            path = get_name_path(attrs)
            enum = serialize_enum_drop_by_name(xmi_path, path, @document)
            render_table_content(@document, enum, ENUM_CONTEXT_NAME, attrs)
          end

          def render_gml_dictionary(target, attrs)
            tmpl = gml_dictionary_template(@document, attrs["template"])
            render_gml_dictionary_text(tmpl, @document, attrs, target)
          end

          def parse_rendered(rendered)
            return [] if rendered.nil? || rendered.empty?

            core = if defined?(::Metanorma::Document::Builder::Source)
                     adapter = ::Metanorma::Document::Builder::Source
                       .adapter_for(:asciidoc)
                     adapter.parse(::Metanorma::Utils.unescape_html(rendered),
                                   format: :asciidoc,
                                   resolve_includes: false)
                   else
                     require "ceradoc/asciidoc"
                     ::Ceradoc::AsciiDoc.parse_to_core(rendered)
                   end
            Array(core.children)
          end

          def get_default_template
            @default_template || DEFAULT_KLASS_TEMPLATE
          end
        end
      end
    end
  end
end
