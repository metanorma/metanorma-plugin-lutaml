require "expressir"
require "expressir/express/parser"
require "expressir/express/cache"
require "liquid"

module Metanorma
  module Plugin
    module Lutaml
      # Helpers for lutaml macros
      module Utils
        # Prepended to Liquid::Context at load time to preserve the
        # original exception that Liquid 5.x wraps as InternalError
        # (discarding the cause). Prepending is a global class mutation:
        # done once, where the main Ractor loads the plugin, it never
        # runs on a worker's render path.
        module LiquidErrorCapturer
          module WithOriginal; end

          def handle_error(e, line_number = nil)
            if e.is_a?(::Liquid::Error)
              super
            else
              ie = ::Liquid::InternalError.new("internal")
              ie.set_backtrace(e.backtrace)
              ie.extend(WithOriginal)
              ie.define_singleton_method(:original_error) { e }
              ie.template_name ||= template_name
              ie.line_number ||= line_number
              errors.push(ie)
              exception_renderer.call(ie).to_s
            end
          end
        end

        unless ::Liquid::Context <= LiquidErrorCapturer
          ::Liquid::Context.prepend(LiquidErrorCapturer)
        end

        # Document-scoped cache of the `:lutaml-express-index:` indices the
        # header declares, keyed by index name. The model front end
        # preprocesses the document and each included file as separate
        # source texts with one shared document context; the index the
        # header declares serves the included files' blocks as well.
        EXPRESS_INDEXES_ATTRIBUTE = "lutaml_express_indexes"

        LUTAML_EXP_IDX_TAG = %r{
          ^:lutaml-express-index: # Start of the pattern
          (?<index_name>.+?)      # Capture index name
          ;                       # Separator
          (?<index_path>.+?)      # Capture index path
          ;?                      # Optional separator
          (?<cache_group>         # Optional cache group
            \s*cache=             # Cache prefix
            (?<cache_path>.+)     # Capture cache path
          )?                      # End of optional group
          $                       # End of the pattern
        }x

        module_function

        def relative_file_path(document, file_path)
          docfile_directory = File.dirname(
            document.attributes["docfile"] || ".",
          )
          document
            .path_resolver
            .system_path(file_path, docfile_directory)
        end

        def render_liquid_string( # rubocop:disable Metrics/MethodLength,Metrics/AbcSize
          contexts:, document:,
          template_string: nil, include_path: nil, template_path: nil
        )
          # Allow includes for the template
          include_paths = [
            Utils.relative_file_path(document, ""),
            include_path, template_path
          ].compact

          file_system = ::Metanorma::Plugin::Lutaml::Liquid::LocalFileSystem
            .new(include_paths, ["%s.liquid", "_%s.liquid", "_%s.adoc"])
          liquid_template = if template_path
                              LiquidTemplateCache.fetch_or_store_file(
                                template_path,
                                owner: "Utils.render_liquid_string",
                              ) do
                                ::Liquid::Template.parse(
                                  File.read(template_path),
                                  environment: create_liquid_environment,
                                )
                              end
                            else
                              LiquidTemplateCache.fetch_or_store(
                                template_string,
                                owner: "Utils.render_liquid_string",
                              ) do
                                ::Liquid::Template.parse(
                                  template_string,
                                  environment: create_liquid_environment,
                                )
                              end
                            end
          LiquidTemplateCache.prepare_for_render(
            liquid_template, file_system: file_system
          )
          rendered_string = liquid_template
            .render(document_context(document, contexts),
                    strict_variables: false,
                    error_mode: :warn)

          [rendered_string, liquid_template.errors]
        end

        # Template helpers resolve files against the document's directory,
        # not the process working directory (metanorma#627): expose the
        # docfile's directory as +docfile_directory+ so templates can pass
        # it to file-loading filters (loadfile et al). Caller assigns take
        # precedence, so a template can override the variable.
        def document_context(document, contexts)
          docfile = document&.attributes&.[]("docfile")
          return contexts unless docfile

          base = { "docfile_directory" => File.dirname(docfile) }
          contexts.is_a?(Hash) ? base.merge(contexts) : contexts
        end

        # Whitespace-only lines in rendered template output are blank
        # lines in AsciiDoc; Ceradoc's parser attaches a block anchor to
        # the heading that follows an empty line, but not to one that
        # follows a spaces-only line. Normalize them to empty lines.
        def blank_whitespace_lines(lines)
          lines.map { |line| line.strip.empty? ? "" : line }
        end

        # The Liquid environment every render parses with. It is built
        # and sealed once in the main Ractor (see LiquidEnvironment):
        # Liquid::Environment.new cannot run in a worker, and the old
        # memoized module instance variable was unreadable there.
        def create_liquid_environment
          LiquidEnvironment.environment
        end

        def processed_lines(document, input_lines)
          result = []
          loop do
            result.push(*process_text_blocks(document, input_lines))
          end
          result
        end

        # The render-error signatures already reported, per Ractor: a
        # module instance variable is unreachable from a worker Ractor,
        # and the documents one Ractor compiles are the ones whose
        # repeats are deduplicated.
        SEEN_LIQUID_ERRORS_KEY = :lutaml_plugin_seen_liquid_errors

        def notify_render_errors(_document, errors)
          return if errors.empty?

          grouped = errors.group_by { |e| error_signature(e) }
          seen = RactorStore.fetch(SEEN_LIQUID_ERRORS_KEY) { Set.new }
          grouped.each do |sig, errs|
            total = errs.size
            next if seen.include?(sig)

            seen << sig
            err = errs.first
            backtrace = err.backtrace&.first(3)&.join("\n").to_s
            count_label = total > 1 ? " (#{total}x)" : ""
            parts = ["[metanorma-plugin-lutaml] Liquid render error#{count_label}:"]
            parts << "  #{err.class}: #{err.message}"
            if err.is_a?(LiquidErrorCapturer::WithOriginal) && err.original_error
              orig = err.original_error
              parts << "  Caused by: #{orig.class}: #{orig.message}"
            end
            parts << backtrace unless backtrace.empty?
            ::Metanorma::Util.log(parts.join("\n"), :error)
          end
        end

        def error_signature(err)
          orig = err.is_a?(LiquidErrorCapturer::WithOriginal) && err.original_error
          base = "#{err.class}: #{err.message}"
          orig ? "#{base} (#{orig.class}: #{orig.message})" : base
        end

        def load_express_repositories( # rubocop:disable Metrics/AbcSize,Metrics/CyclomaticComplexity,Metrics/MethodLength,Metrics/PerceivedComplexity
          path:, cache_path:, document:, force_read: false
        )
          cache_full_path = cache_path &&
            Utils.relative_file_path(document, cache_path)

          if express_artifact?(
            Utils.relative_file_path(document, path),
          )
            return load_express_repo_from_path(
              document, Utils.relative_file_path(document, path)
            )
          end

          # If there is cache and "force read" not set.
          if !force_read && cache_full_path && File.file?(cache_full_path)
            cached = load_express_repo_from_cache(cache_full_path)
            return cached if cached

            # A corrupted or stale cache is a miss, not an error: drop
            # it and parse the sources below.
            ::Expressir::Cache.invalidate(cache_full_path)
          end

          # If there is no cache or "force read" is set.
          full_path = Utils.relative_file_path(document, path)
          lutaml_doc = load_express_repo_from_path(document, full_path)

          if cache_full_path && !File.file?(cache_full_path)
            save_express_repo_to_cache(
              cache_full_path,
              lutaml_doc,
              document,
            )
          end

          lutaml_doc
        rescue Expressir::Error, Expressir::Express::Error::ExpressError
          FileUtils.rm_rf(cache_full_path)

          load_express_repositories(
            path: path,
            cache_path: cache_path,
            document: document,
            force_read: true,
          )
        rescue StandardError => e
          ::Metanorma::Util.log(
            "[metanorma-plugin-lutaml] Failed to load " \
            "#{full_path}: #{e.message}",
            :error,
          )
          raise e
          # nil
        end

        # Reads the Expressir parse cache through the facade: a missing,
        # corrupted or stale cache reads as nil (a miss), never as one of
        # expressir's internal errors.
        def load_express_repo_from_cache(path)
          ExpressRepositoryCache.fetch_or_store(
            ExpressRepositoryCache.file_key(path),
          ) do
            ::Expressir::Cache.load(path)
          end
        end

        def save_express_repo_to_cache(path, repository, document)
          root_path = Pathname.new(relative_file_path(document, ""))
          ::Expressir::Cache.store(path, repository, root_path: root_path)
        end

        def load_express_repo_from_path(document, path)
          return load_express_from_artifact(path) if express_artifact?(path)
          return load_express_from_folder(path) if File.directory?(path)

          load_express_from_index(document, path)
        end

        def express_artifact?(path)
          path.to_s.end_with?(".exscs")
        end

        # Compiled-set artifacts (EXSCS1) hydrate per file on first
        # touch: rendering one schema's page costs one hydration, not
        # the whole repository. The artifact already carries content
        # digests, so the expressir Cache layer does not apply. The
        # repository handle itself is shared per process, so a second
        # document compile reuses the first one's hydrated files.
        def load_express_from_artifact(path)
          ExpressRepositoryCache.fetch_or_store(
            ExpressRepositoryCache.file_key(path),
          ) do
            Expressir::Express::LazyRepository.new(path.to_s)
          end
        end

        def load_express_from_folder(folder)
          parse_express_files(Dir["#{folder}/*.exp"])
        end

        # Parse a set of EXPRESS sources once per process: the parsed
        # repository is shared through ExpressRepositoryCache, keyed by
        # the sources' content digests, so the documents of a collection
        # reuse the first compile's parse instead of each re-parsing the
        # whole schema set (#341).
        def parse_express_files(file_paths)
          ExpressRepositoryCache.fetch_or_store(
            ExpressRepositoryCache.source_key(file_paths),
          ) do
            ::Expressir::Express::Parser.from_files(file_paths)
          end
        end

        # TODO: Refactor this using Suma::SchemaConfig
        def load_express_from_index(_document, path) # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
          yaml_content = YAML.safe_load_file(path)
          schema_yaml_base_path = Pathname.new(File.dirname(path))

          # If there is a global root path set, all subsequent paths are
          # relative to it.
          if yaml_content["path"]
            root_schema_path = Pathname.new(yaml_content["path"])
            schema_yaml_base_path = schema_yaml_base_path + root_schema_path
          end

          file_paths = yaml_content["schemas"].map do |key, value|
            schema_path = Pathname.new(value["path"] || "#{key}.exp")
            (schema_yaml_base_path + schema_path).cleanpath.to_s
          end

          parse_express_files(file_paths)
        end

        def parse_document_express_indexes(document, input_lines)
          express_indexes = express_index_table(document)
          scan_express_index_declarations(express_indexes, input_lines)
        ensure
          input_lines.rewind
        end

        def scan_express_index_declarations(express_indexes, input_lines)
          loop do
            line = input_lines.next

            # Finished parsing document attributes
            break if line.empty?

            declaration = express_index_declaration(line)
            next unless declaration

            express_indexes.declare(
              declaration[:name],
              path: declaration[:path],
              cache: declaration[:cache],
            )
          end

          express_indexes
        rescue StopIteration
          express_indexes
        end

        def express_index_declaration(line)
          match = line.match(LUTAML_EXP_IDX_TAG)
          return unless match

          name = match[:index_name]&.strip
          path = match[:index_path]&.strip
          unless name && path
            raise StandardError.new("No name and path set in " \
                                    "`:lutaml-express-index:` attribute.")
          end

          { name: name, path: path, cache: match[:cache_path]&.strip }
        end

        # The document's express index table, shared across the document
        # and its included source texts. A plain hash already stored on
        # the attribute is kept as the table's entries.
        def express_index_table(document)
          existing = document.attributes[EXPRESS_INDEXES_ATTRIBUTE]
          return existing if existing.is_a?(ExpressIndexTable)

          ExpressIndexTable.new(document, entries: existing).tap do |table|
            document.attributes[EXPRESS_INDEXES_ATTRIBUTE] = table
          end
        end
      end
    end
  end
end
