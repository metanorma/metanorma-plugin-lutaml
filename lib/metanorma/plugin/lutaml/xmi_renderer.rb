# frozen_string_literal: true

require "liquid"

require_relative "model/document"
require_relative "xmi_model_inventory"

require "metanorma/plugin/lutaml/gc_budget"

module Metanorma
  module Plugin
    module Lutaml
      module XmiRenderer
        LIQUID_INCLUDE_PATH = File.join(
          Gem.loaded_specs["metanorma-plugin-lutaml"].full_gem_path,
          "lib", "metanorma", "plugin", "lutaml", "liquid_templates"
        ).freeze
        DEFAULT_RENDER_INCLUDE = "packages"
        RENDER_STYLES_INCLUDES = {
          "default" => "packages",
          "entity_list" => "packages_entity_list",
          "entity_list_class" => "packages_entity_list_class",
          "data_dictionary" => "packages_data_dictionary",
        }.freeze
        RENDER_STYLE_ATTRIBUTE = "render_style"

        def model_representation( # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
          lutaml_doc, document, add_context, options
        )
          fill_in_entities_refs_attributes(document, lutaml_doc, options)
          contexts = create_context_object(lutaml_doc, add_context, options,
                                           "context")
          contexts["labels"] = TemplateI18n.labels_for(
            document: document,
            language: options.language,
            i18n_file: options.i18n_file,
          )
          render_result, errors = Utils.render_liquid_string(
            template_string: template(options.section_depth || 2,
                                      options.render_style,
                                      options.include_root),
            contexts: contexts,
            document: document,
            include_path: template_path(document, options.template_path),
          )
          Utils.notify_render_errors(document, errors)
          additional_context = contexts.fetch("context")
            .fetch("additional_context", {})
          register_document_model_anchors(document, additional_context)
          render_result.split("\n")
        end

        # Record the model reference inventory for the document. The
        # Asciidoctor front end installs its inline reference macro here;
        # the model front end keeps the inventory on the document attributes
        # without an Asciidoctor extension.
        def register_document_model_anchors(document, additional_context)
          anchors = additional_context["model_anchors"] || {}
          anchorable = additional_context["model_anchorable"] || []
          if document.is_a?(Model::Document)
            XmiModelInventory.register(document, anchors)
            XmiModelInventory.register_anchorable(document, anchorable)
            return
          end
          XmiModelReference.register(document, anchors)
          XmiModelReference.register_anchorable(document, anchorable)
        end

        def template_path(document, tmpl_path)
          return LIQUID_INCLUDE_PATH if tmpl_path.nil?

          Utils.relative_file_path(document, tmpl_path)
        end

        def template(section_depth, render_style, include_root)
          include_name = RENDER_STYLES_INCLUDES.fetch(render_style,
                                                      DEFAULT_RENDER_INCLUDE)
          result = ""
          if include_root
            result += <<~LIQUID
              {% include "#{include_name}", package_skip_sections: context.package_skip_sections, package_entities: context.package_entities, context: context.root_packages, additional_context: context.additional_context, render_nested_packages: false %}
            LIQUID
          end
          result + <<~LIQUID
            {% include "#{include_name}", depth: #{section_depth}, package_skip_sections: context.package_skip_sections, package_entities: context.package_entities, context: context, additional_context: context.additional_context, render_nested_packages: context.render_nested_packages %}
          LIQUID
        end

        def render_table(context, context_name, parent, attrs)
          rendered_table = render_table_content(
            parent.document, context, context_name, attrs
          )
          block = create_open_block(parent, "", attrs)
          parse_content(block, rendered_table, attrs)
        end

        # Render the table body text for a klass/enum table macro. Shared by
        # the Asciidoctor macros and the model front end's block-macro
        # expansion, which hands the rendered AsciiDoc to Ceradoc.
        def render_table_content(document, context, context_name, attrs)
          table_tmpl = LiquidTemplateCache.prepare_for_render(
            get_template(document, attrs),
          )
          table_tmpl.assigns[context_name] = context
          table_tmpl.assigns["labels"] = TemplateI18n.labels_for(
            document: document,
            language: attrs["language"],
            i18n_file: attrs["i18n_file"],
          )

          if attrs["external_data"]
            data_array = attrs["external_data"].split(";")
            data_array.each do |data_item|
              external_name, external_data_path = data_item.split(":")
              external_data = content_from_file(
                document, external_data_path.strip
              )
              table_tmpl.assigns[external_name.strip] = external_data
            end
          end

          rendered_table = table_tmpl.render
          # The asciidoctor ingestion of a rendered table transiently
          # dwarfs its input; collect the liquid phase's garbage first.
          GcBudget.gc_when_bloated!
          rendered_table
        end

        def get_template(document, attrs)
          tmpl = get_default_template
          tmpl = attrs["template"] if attrs["template"]

          rel_tmpl_path = Utils.relative_file_path(
            document, tmpl
          )

          # Parse through the plugin's Liquid environment so the custom
          # filters (including lutaml_join_index) resolve in user
          # templates.
          LiquidTemplateCache.fetch_or_store_file(
            rel_tmpl_path, owner: "#{self.class.name}#get_template"
          ) do
            ::Liquid::Template.parse(
              File.read(rel_tmpl_path),
              environment: Utils.create_liquid_environment,
            )
          end
        end

        def get_name_path(attrs)
          return attrs["path"] if attrs["path"]

          return "#{attrs['package']}::#{attrs['name']}" if attrs["package"]

          attrs["name"]
        end
      end
    end
  end
end
