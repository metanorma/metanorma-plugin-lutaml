# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      class LutamlPreprocessor < BasePreprocessor
        EXPRESS_PREPROCESSOR_REGEX = %r{
          ^                            # Start of line
          \[                           # Opening bracket
          (?:\blutaml\b|               # Match lutaml or
            \blutaml_express\b|        # lutaml_express or
            \blutaml_express_liquid\b) # lutaml_express_liquid
          ,                            # Comma separator
          (?<index_names>[^,]+)?       # Optional index names
          ,?                           # Optional comma
          (?<context_name>[^,]+)?      # Optional context name
          (?<options>,.*)?             # Optional options
          \]                           # Closing bracket
        }x

        protected

        def lutaml_liquid?(line)
          line.match(EXPRESS_PREPROCESSOR_REGEX)
        end

        def load_lutaml_file(document, file_path, _options)
          full_path = Utils.relative_file_path(document, file_path)

          if full_path.end_with?(".exp")
            # Shared per process (ExpressRepositoryCache): a collection's
            # documents re-parse the same schema file otherwise.
            ExpressRepositoryCache.fetch_or_store(
              ExpressRepositoryCache.source_key([full_path]),
            ) do
              ::Expressir::Express::Parser.from_file(full_path)
            end
          else
            require "lutaml/lml"
            file = File.new(full_path, encoding: "UTF-8")
            # The lutaml monogem front door (lutaml-lml >= 0.3.8 shims it):
            # Source.wrap reads the File's contents and carries its path for
            # imports. The bare Parser.parse would grammar-parse the File's
            # PATH STRING - its contract is an in-memory input.
            ::Lutaml::Lml.parse(file)
          end
        end

        def index_type_name
          "EXPRESS"
        end

        def index_missing_message(path)
          "Unable to load EXPRESS index for `#{path}`, " \
            "please define it at `:lutaml-express-index:` or specify " \
            "the full path."
        end

        def update_repo(options, repo)
          adapter = ExpressRemarkAdapter.for(repo)
          unwrapped = adapter.unwrap
          return unwrapped unless unwrapped

          # Applied here, before the first template render of this
          # repository: Liquid memoizes a drop class's invokable methods
          # on first render, so the listing method must exist by then.
          ExpressSchemaListing.apply
          ExpressRemarkFigures.apply
          adapter.decorate_remarks(options)
          unwrapped
        end

        def template(lines)
          ::Liquid::Template.parse(
            lines.join("\n"),
            environment: create_liquid_environment,
          )
        end

        def reorder_schemas(repo_liquid, options)
          return repo_liquid.schemas unless options["selected_schemas"]

          options["selected_schemas"].filter_map do |schema_name|
            repo_liquid.schemas.find do |schema|
              schema.id == schema_name || schema.file_basename == schema_name
            end
          end
        end
        SealedExtensionConfig.seal!(self)
      end
    end
  end
end
