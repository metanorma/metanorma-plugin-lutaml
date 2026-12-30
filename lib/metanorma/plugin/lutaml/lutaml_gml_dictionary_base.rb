# frozen_string_literal: true

require "ogc/gml"
require "liquid"

require "metanorma/plugin/lutaml/gc_budget"

module Metanorma
  module Plugin
    module Lutaml
      module LutamlGmlDictionaryBase
        private

        # A document-scale compile resolves the same dictionary files many
        # times (the plateau corpus cites codelists up to 34 times each);
        # re-reading and re-parsing per macro was pure duplicate work.
        # The store is per Ractor: a parsed dictionary is unshareable.
        def gml_dictionary_cache
          RactorStore.fetch(:lutaml_plugin_gml_dictionary_cache) do
            CacheStore.new(max_size: 512)
          end
        end

        def render(tmpl, parent, attrs, orig_gml_path)
          GcBudget.gc_when_bloated!
          dict = get_gml_dictionary(parent, orig_gml_path)
          LiquidTemplateCache.prepare_for_render(tmpl)
          tmpl.assigns[attrs["context"]] = GmlDictionaryDrop.new(dict)
          rendered_tmpl = tmpl.render
          block = create_open_block(parent, "", attrs)
          parse_content(block, rendered_tmpl, attrs)
        end

        def get_gml_dictionary(parent, orig_gml_path)
          get_gml_dictionary_for(parent.document, orig_gml_path)
        end

        def get_gml_dictionary_for(document, orig_gml_path)
          gml_path = Utils.relative_file_path(
            document, orig_gml_path
          )

          gml_dictionary_cache.fetch_or_store(gml_path) do
            ::Ogc::Gml::Dictionary.from_xml(xml_content(gml_path))
          end
        end

        def gml_dictionary_template(document, template_path)
          if template_path.nil?
            ::Metanorma::Util.log(
              "[lutaml_gml_dictionary] Error: Template not found!", :error
            )
          end

          rel_tmpl_path = Utils.relative_file_path(
            document, template_path
          )

          LiquidTemplateCache.fetch_or_store_file(
            rel_tmpl_path, owner: "#{self.class.name}#gml_dictionary_template"
          ) { ::Liquid::Template.parse(File.read(rel_tmpl_path)) }
        end

        # Render the dictionary template body text. Shared by the
        # Asciidoctor macros and the model front end's block-macro
        # expansion, which hands the rendered AsciiDoc to Ceradoc.
        def render_gml_dictionary_text(tmpl, document, attrs, orig_gml_path)
          GcBudget.gc_when_bloated!
          dict = get_gml_dictionary_for(document, orig_gml_path)
          LiquidTemplateCache.prepare_for_render(tmpl)
          tmpl.assigns[attrs["context"]] = GmlDictionaryDrop.new(dict)
          tmpl.render
        end

        def xml_content(filepath)
          File.read(filepath).gsub(
            'xmlns:gml="http://www.opengis.net/gml"',
            'xmlns:gml="http://www.opengis.net/gml/3.2"',
          )
        end
      end
    end
  end
end
