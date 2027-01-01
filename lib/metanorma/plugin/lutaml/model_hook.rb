# frozen_string_literal: true

require "ceradoc"

module Metanorma
  module Plugin
    module Lutaml
      # Model-front-end entry point: registers the plugin's source
      # preprocessing as a generic Ceradoc before_parse hook. The hook is a
      # no-op unless the model front end has set a document source context,
      # so other Ceradoc uses stay untouched.
      module ModelHook
        HOOK_NAME = "metanorma-plugin-lutaml-model"
        AFTER_HOOK_NAME = "metanorma-plugin-lutaml-model-after"
        CONTEXT_ATTRIBUTE = "lutaml_model_document"

        class << self
          def register!
            return if @registered
            return unless defined?(::Ceradoc::Hooks)

            ::Ceradoc::Hooks.register(:before_parse, name: HOOK_NAME) do |text, format:, **|
              ModelHook.call(text, format)
            end
            ::Ceradoc::Hooks.register(:after_parse, name: AFTER_HOOK_NAME) do |model, format: nil, final: false, **|
              final ? ModelHook.after_parse(model, format) : model
            end
            @registered = true
          end

          def call(text, format)
            return text unless asciidoc_format?(format)

            context = source_context
            return text unless context

            ensure_model_document!
            existing = context.attributes[CONTEXT_ATTRIBUTE]
            # Another plugin hook owns the shared document context: its own
            # preprocessing pipeline runs the source, so this hook stays
            # out of its way.
            return text if existing && !existing.is_a?(Model::Document)

            document = document_for(context)
            document.current_dir = context.current_dir
            source_preprocessor.new(document).process(text)
          end

          # Expand the generated document's inline +lutaml_table::+ macros
          # once the whole document (includes resolved) is a CoreModel. The
          # +final+ flag the source front end passes distinguishes this
          # whole-document pass from Ceradoc's per-include after-parse hook.
          def after_parse(model, format)
            return model unless asciidoc_format?(format)
            return model unless defined?(::Ceradoc::CoreModel::Base)

            context = source_context
            return model unless context

            ensure_model_document!
            document = context.attributes[CONTEXT_ATTRIBUTE]
            return model unless document.is_a?(Model::Document)

            ensure_plugin_loaded!
            require_relative "model/block_macro"
            Model::BlockMacro.prepare(document, model)
            Model::BlockMacro.new(document).expand(model)
            require_relative "model/entity_reference"
            Model::EntityReference.new(document).expand(model)
          end

          private

          def asciidoc_format?(format)
            %w[asciidoc adoc ascii_doc].include?(format.to_s)
          end

          def source_context
            return unless defined?(::Metanorma::Document::Builder::Source)

            ::Metanorma::Document::Builder::Source.document_context
          end

          def document_for(context)
            context.attributes[CONTEXT_ATTRIBUTE] ||= begin
              ensure_model_document!
              Model::Document.new(
                base_dir: context.base_dir,
                docfile: context.docfile,
              )
            end
          end

          def ensure_model_document!
            return if defined?(Model::Document)

            ensure_plugin_loaded!
            require_relative "model/document"
          end

          def ensure_plugin_loaded!
            require_relative "../../../metanorma-plugin-lutaml" unless
              ::Metanorma::Plugin::Lutaml.autoload?(:EaSourceDocument)
          end

          def source_preprocessor
            ensure_plugin_loaded!
            require_relative "model/source"
            Model::Source
          end
        end
      end
    end
  end
end

Metanorma::Plugin::Lutaml::ModelHook.register!
