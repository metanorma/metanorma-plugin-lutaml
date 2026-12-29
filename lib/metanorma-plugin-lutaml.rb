# frozen_string_literal: true

require_relative "metanorma/plugin/lutaml/version"
require "lutaml/uml"
require "lutaml/lml"
require "lutaml/model"
require "ea"
require_relative "metanorma/plugin/lutaml"

module Metanorma
  module Plugin
    module Lutaml
      autoload :Asciidoctor, "metanorma/plugin/lutaml/asciidoctor"
      autoload :BasePreprocessor, "metanorma/plugin/lutaml/base_preprocessor"
      autoload :BaseStructuredTextPreprocessor,
               "metanorma/plugin/lutaml/base_structured_text_preprocessor"
      autoload :CacheStore, "metanorma/plugin/lutaml/cache_store"
      autoload :CacheRegistry, "metanorma/plugin/lutaml/cache_registry"
      autoload :Config, "metanorma/plugin/lutaml/config"
      autoload :Content, "metanorma/plugin/lutaml/content"
      autoload :DataProviders, "metanorma/plugin/lutaml/data_providers"
      autoload :Data2TextPreprocessor,
               "metanorma/plugin/lutaml/data2_text_preprocessor"
      autoload :EaSourceDocument, "metanorma/plugin/lutaml/ea_source_document"
      autoload :ExpressRemarkAdapter,
               "metanorma/plugin/lutaml/express_remark_adapter"
      autoload :ExpressRemarkFigures,
               "metanorma/plugin/lutaml/express_remark_figures"
      autoload :ExpressRepositoryCache,
               "metanorma/plugin/lutaml/express_repository_cache"
      autoload :ExpressSchemaListing,
               "metanorma/plugin/lutaml/express_schema_listing"
      autoload :FileNotFoundError,
               "metanorma/plugin/lutaml/file_not_found_error"
      autoload :Json2TextPreprocessor,
               "metanorma/plugin/lutaml/json2_text_preprocessor"
      autoload :LutamlDiagramBase, "metanorma/plugin/lutaml/lutaml_diagram_base"
      autoload :LutamlDiagramBlock,
               "metanorma/plugin/lutaml/lutaml_diagram_block"
      autoload :LutamlDataPreprocessor,
               "metanorma/plugin/lutaml/lutaml_data_preprocessor"
      autoload :LutamlDiagramBlockMacro,
               "metanorma/plugin/lutaml/lutaml_diagram_block_macro"
      autoload :LutamlEaDiagramBlockMacro,
               "metanorma/plugin/lutaml/lutaml_ea_diagram_block_macro"
      autoload :LutamlEaXmiBase, "metanorma/plugin/lutaml/lutaml_ea_xmi_base"
      autoload :LutamlEaXmiPreprocessor,
               "metanorma/plugin/lutaml/lutaml_ea_xmi_preprocessor"
      autoload :LutamlEnumTableBlockMacro,
               "metanorma/plugin/lutaml/lutaml_enum_table_block_macro"
      autoload :LutamlFigureInlineMacro,
               "metanorma/plugin/lutaml/lutaml_figure_inline_macro"
      autoload :LutamlGmlDictionaryBase,
               "metanorma/plugin/lutaml/lutaml_gml_dictionary_base"
      autoload :LutamlGmlDictionaryBlock,
               "metanorma/plugin/lutaml/lutaml_gml_dictionary_block"
      autoload :LutamlGmlDictionaryBlockMacro,
               "metanorma/plugin/lutaml/lutaml_gml_dictionary_block_macro"
      autoload :LutamlKlassTableBlockMacro,
               "metanorma/plugin/lutaml/lutaml_klass_table_block_macro"
      autoload :LutamlJsonschemaPreprocessor,
               "metanorma/plugin/lutaml/lutaml_jsonschema_preprocessor"
      autoload :LutamlPreprocessor,
               "metanorma/plugin/lutaml/lutaml_preprocessor"
      autoload :LutamlTableInlineMacro,
               "metanorma/plugin/lutaml/lutaml_table_inline_macro"
      autoload :LutamlUmlDatamodelDescriptionPreprocessor,
               "metanorma/plugin/lutaml/" \
               "lutaml_uml_datamodel_description_preprocessor"
      autoload :LutamlXmiUmlPreprocessor,
               "metanorma/plugin/lutaml/lutaml_xmi_uml_preprocessor"
      autoload :LutamlEaUmlPreprocessor,
               "metanorma/plugin/lutaml/lutaml_ea_uml_preprocessor"
      autoload :LutamlXsdPreprocessor,
               "metanorma/plugin/lutaml/lutaml_xsd_preprocessor"
      autoload :LiquidTemplateCache,
               "metanorma/plugin/lutaml/liquid_template_cache"
      autoload :LiquidEnvironment,
               "metanorma/plugin/lutaml/liquid_environment"
      autoload :ParseError, "metanorma/plugin/lutaml/parse_error"
      autoload :RactorStore, "metanorma/plugin/lutaml/ractor_store"
      autoload :SealedExtensionConfig,
               "metanorma/plugin/lutaml/sealed_extension_config"
      autoload :XmiParseCache, "metanorma/plugin/lutaml/xmi_parse_cache"
      autoload :SliceGraphCache,
               "metanorma/plugin/lutaml/slice_graph_cache"
      autoload :XmiPartialLoadRegistry,
               "metanorma/plugin/lutaml/xmi_partial_load_registry"
      autoload :XmiPartialLoadPreprocessor,
               "metanorma/plugin/lutaml/xmi_partial_load_registry"
      autoload :SourceExtractor, "metanorma/plugin/lutaml/source_extractor"
      autoload :TemplateI18n, "metanorma/plugin/lutaml/template_i18n"
      autoload :Utils, "metanorma/plugin/lutaml/utils"
      autoload :XmlDataBindingGuard,
               "metanorma/plugin/lutaml/xml_data_binding_guard"
      autoload :XmlDataLoader, "metanorma/plugin/lutaml/xml_data_loader"
      autoload :XmlDataSubstitution,
               "metanorma/plugin/lutaml/xml_data_substitution"
      autoload :XmlDataValueCheck,
               "metanorma/plugin/lutaml/xml_data_value_check"
      autoload :XmlDataView, "metanorma/plugin/lutaml/xml_data_view"
      autoload :Yaml2TextPreprocessor,
               "metanorma/plugin/lutaml/yaml2_text_preprocessor"
    end
  end
end

autoload :GmlDictionaryDrop,
         "metanorma/plugin/lutaml/liquid_drops/gml_dictionary_drop"
autoload :GmlDictionaryEntryDrop,
         "metanorma/plugin/lutaml/liquid_drops/gml_dictionary_entry_drop"

# Eager: registers the collection renderer's reference-anchor resolver
# for the EXPRESS vocabulary's hidden bibitems (a load-time side effect,
# not a lazily-referenced class). Guarded for stacks without the
# metanorma#658 renderer seam.
if defined?(Metanorma::Collection::Renderer) &&
    Metanorma::Collection::Renderer
        .respond_to?(:register_reference_anchor_resolver)
  require "metanorma/plugin/lutaml/express_hotspot_anchor"
end

# Eager: patches the loaded Ea::Xmi::Slicer in place (constant and
# method overrides, a load-time side effect). Carries the primitive
# types closure fix until a released ea ships it; the shim retires on
# its own once the released slicer carries the fix.
require "metanorma/plugin/lutaml/ea_xmi_slicer_compat"

# Eager: builds and seals the plugin's Liquid environment, the shared
# read-only content every Ractor renders with. Liquid::Environment.new
# only runs in the main Ractor (StrainerTemplate.inherited sets a class
# instance variable, which Ruby forbids outside it), so the load cannot
# be left to the first render - that may well be a worker's.
require "metanorma/plugin/lutaml/liquid_environment"

require_relative "metanorma/plugin/lutaml/model_hook"
