# frozen_string_literal: true

require "yaml"

module Metanorma
  module Plugin
    module Lutaml
      # Resolves localized template labels with English defaults, bundled
      # locale overlays (e.g. zh), and optional user override YAML files.
      class TemplateI18n
        LOCALES_DIR = File.expand_path("locales", __dir__).freeze
        DEFAULT_LANGUAGE = "en"

        class << self
          def labels_for(document: nil, language: nil, i18n_file: nil)
            resolved_language = resolve_language(document, language)
            labels = load_bundled(DEFAULT_LANGUAGE)
            if resolved_language != DEFAULT_LANGUAGE
              labels = labels.merge(load_locale_overlay(resolved_language))
            end
            if i18n_file
              labels = labels.merge(load_override_file(document, i18n_file))
            end
            labels
          end

          def available_languages
            Dir.glob(File.join(LOCALES_DIR, "*.yml"))
              .map { |path| File.basename(path, ".yml") }
              .sort
          end

          private

          def resolve_language(document, explicit_language)
            raw = explicit_language ||
              document&.attr("language") ||
              document&.attributes&.[]("lutaml_document_language")
            normalized = normalize_language(raw)
            normalized.empty? ? DEFAULT_LANGUAGE : normalized
          end

          def normalize_language(raw)
            raw.to_s.strip.downcase.tr("_", "-")
          end

          def load_locale_overlay(language)
            candidates = [language, language.split("-").first].uniq
            path = candidates.filter_map { |tag| bundled_path(tag) }.first
            return {} unless path

            load_yaml_hash(path)
          end

          def load_bundled(language)
            cache = RactorStore.fetch(:lutaml_plugin_i18n_bundled_cache) { {} }
            cache[language] ||= begin
              path = bundled_path(language)
              path ? load_yaml_hash(path).freeze : {}.freeze
            end
          end

          def bundled_path(tag)
            return nil unless tag&.match?(/\A[a-z0-9-]+\z/)

            path = File.join(LOCALES_DIR, "#{tag}.yml")
            File.file?(path) ? path : nil
          end

          def load_override_file(document, i18n_file)
            path = if document
                     Utils.relative_file_path(document, i18n_file)
                   else
                     File.expand_path(i18n_file)
                   end
            load_yaml_hash(path)
          end

          def load_yaml_hash(path)
            data = YAML.safe_load(File.read(path, encoding: "UTF-8"))
            return {} unless data.is_a?(Hash)

            data.transform_keys(&:to_s).transform_values(&:to_s)
          end
        end
      end
    end
  end
end
