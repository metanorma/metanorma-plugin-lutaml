# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      module Model
        # The document context the plugin macros read from inside the
        # Ceradoc model front end: the subset of the Asciidoctor document
        # API the plugin's rendering code relies on (document attributes,
        # the path resolver, and the catalog).
        #
        # One instance is kept per source parse in the source context's
        # attributes, so state the legacy preprocessors kept on the
        # Asciidoctor document (the XMI index, language, parsed document
        # caches) is shared across the document and its includes.
        class Document
          # No Asciidoctor extension registry in the model front end: the
          # plugin's post-parse reference macro is not installed here.
          class NullExtensions
            def inline_macro(*_args)
              nil
            end
          end

          attr_reader :attributes, :base_dir

          def initialize(base_dir:, docfile: nil)
            @base_dir = base_dir && File.expand_path(base_dir)
            @attributes = {}
            path = docfile || default_docfile
            @attributes["docfile"] = File.expand_path(path) if path
          end

          # The path resolver surface the plugin's Utils.relative_file_path
          # calls: resolve +file+ against +base+, with a relative base
          # taken against the document directory (as Asciidoctor's
          # PathResolver does).
          def path_resolver
            self
          end

          def system_path(file, base = nil)
            base_dir = base.to_s.empty? ? @base_dir : base.to_s
            base_dir = File.expand_path(base_dir, @base_dir.to_s) if
              @base_dir && !absolute_path?(base_dir)
            File.expand_path(file.to_s, base_dir.to_s.empty? ? "." : base_dir)
          end

          def attr(name)
            key = name.to_s
            attributes[key] || attributes[key.tr("-", "_")] ||
              attributes[key.tr("_", "-")]
          end

          # Kept for the i18n label lookup: the language line is recorded
          # by the plugin's own preprocessor scan.
          def document_language
            attr("language") || attributes["lutaml_document_language"]
          end

          def parent_document
            nil
          end

          def extensions
            @extensions ||= NullExtensions.new
          end

          def catalog
            @catalog ||= { refs: {} }
          end

          private

          def default_docfile
            @base_dir && File.join(@base_dir, "document.adoc")
          end

          def absolute_path?(path)
            path.start_with?("/") || path.match?(/\A[A-Za-z]:[\\\/]/)
          end
        end
      end
    end
  end
end
