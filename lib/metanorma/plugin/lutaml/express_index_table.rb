# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # The document's `:lutaml-express-index:` index table: the header
      # declarations map an index name to the EXPRESS manifest or folder
      # path a directive block requests. A declared repository is parsed on
      # its first lookup, not when the header line is scanned, so a source
      # that carries the header entry but no directive block (a document
      # the graph has already preprocessed) never parses its EXPRESS
      # manifests.
      #
      # The table stands in for the plain name => { model: } hash the
      # preprocessors index: +[]+ returns the memoized entry (the loaded
      # repository for a declared index, or an entry written by +[]=+ for
      # a literal path), +[]=+ records a literal-path entry.
      class ExpressIndexTable
        include Enumerable

        def initialize(document, entries: nil)
          @document = document
          @declarations = {}
          @entries = entries ? entries.dup : {}
        end

        # Declare (or redeclare) the path an index name names. An unchanged
        # redeclaration (the same header scanned by each preprocessor)
        # keeps the loaded repository.
        def declare(name, path:, cache: nil)
          declaration = { path: path, cache: cache }
          return self if @declarations[name] == declaration

          @declarations[name] = declaration
          @entries.delete(name)
          self
        end

        def [](name)
          name = name.to_s
          return @entries[name] if @entries.key?(name)

          declaration = @declarations[name]
          return unless declaration

          @entries[name] = load_declaration(declaration)
        end

        def []=(name, entry)
          @entries[name.to_s] = entry
        end

        def key?(name)
          @declarations.key?(name.to_s) || @entries.key?(name.to_s)
        end

        def each
          return enum_for(:each) unless block_given?

          (@declarations.keys | @entries.keys).each do |name|
            yield name, self[name]
          end
        end

        private

        def load_declaration(declaration)
          model = Utils.load_express_repositories(
            path: declaration[:path],
            cache_path: declaration[:cache],
            document: @document,
          )
          model = reload_from_cache(declaration, model) if model
          model ? { model: model } : nil
        end

        # The preprocessors decorate a repository with the document faces
        # (singleton methods), which cannot be dumped to the cache file
        # afterwards. The cache file is written from the pristine parse;
        # decorate its copy, as the eager header scan's next preprocessor
        # pass did, so the shared process parse is never mutated.
        def reload_from_cache(declaration, model)
          cache_path = declaration[:cache]
          return model unless cache_path
          return model if Utils.express_artifact?(
            Utils.relative_file_path(@document, declaration[:path]),
          )

          full_path = Utils.relative_file_path(@document, cache_path)
          Utils.load_express_repo_from_cache(full_path) || model
        end
      end
    end
  end
end
