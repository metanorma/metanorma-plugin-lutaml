# frozen_string_literal: true

require "liquid"
require "asciidoctor"
require "asciidoctor/reader"
require "lutaml/uml"
require_relative "utils"
require "metanorma/plugin/lutaml/asciidoctor/preprocessor"
require "metanorma/plugin/lutaml/lutaml_ea_xmi_base"

module Metanorma
  module Plugin
    module Lutaml
      #  Macro for rendering Lutaml::Uml models which are parsing from
      #  XMI/QEA/LUR file
      class LutamlEaUmlPreprocessor < ::Asciidoctor::Extensions::Preprocessor
        include LutamlEaXmiBase

        MACRO_REGEXP = /\A\[lutaml_ea_uml,([^,]+),?(.+)?\]/

        private

        def parse_result_document(full_path, _guidance)
          case File.extname(full_path).downcase
          when ".xmi"
            ::Ea::Xmi::Parser.parse(full_path)
          when ".qea"
            ::Ea.to_uml(full_path)
          when ".lur"
            repo = ::Lutaml::UmlRepository::Repository.from_file(full_path)
            repo.document
          end
        end

        def process_text_blocks(document, input_lines) # rubocop:disable Metrics/MethodLength,Metrics/AbcSize
          line = input_lines.next

          process_xmi_index_lines(document, line)
          block_match = line.match(get_macro_regexp)

          return [line] if block_match.nil?

          config_yaml_path = block_match[2]&.strip
          filepath_or_index = block_match[1]&.strip

          lutaml_document, yaml_config = load_lutaml_doc_and_config(
            document,
            filepath_or_index,
            config_yaml_path,
          )

          block_lines = collect_block_lines(input_lines, input_lines.next)

          render_result, errors = Utils.render_liquid_string(
            template_string: block_lines.join("\n"),
            contexts: create_default_context_object(
              lutaml_document, yaml_config
            ),
            document: document,
            include_path: template_path(document, yaml_config.template_path),
          )
          Utils.notify_render_errors(document, errors)

          render_result.split("\n")
        end

        def create_default_context_object(uml_document, options)
          context_name = "context"
          if options.context_name
            context_name = options.context_name
          end
          contexts = {}
          contexts[context_name] = uml_document.to_liquid
          contexts
        end
        SealedExtensionConfig.seal!(self)
      end
    end
  end
end
