# frozen_string_literal: true

require "metanorma/plugin/lutaml/gc_budget"

module Metanorma
  module Plugin
    module Lutaml
      module XmiCache
        # Bounded parse-once cache: every macro touching a source (the
        # full file, or its package slice under the default partial
        # XMI load) reuses the one parsed graph; the LRU bound keeps the
        # retained graphs to a few live at once, which the section-ordered
        # macros of a document turn into near-perfect reuse. Per Ractor:
        # a parsed graph is unshareable, so a worker keeps its own store.
        class << self
          def xmi_parse_cache
            RactorStore.fetch(:lutaml_plugin_xmi_parse_cache) do
              XmiParseCache.new(max_size: 4)
            end
          end
        end

        def lutaml_document_from_file_or_cache(document, file_path, yaml_config,
yaml_config_path = nil)
          full_path = Utils.relative_file_path(document, file_path)
          load_ea_extensions(yaml_config, yaml_config_path)
          guidance = get_guidance(document, yaml_config.guidance)
          paths = (document.attributes["lutaml_xmi_paths"] ||= [])
          paths << full_path unless paths.include?(full_path)
          XmiCache.xmi_parse_cache.fetch_drop(full_path, guidance: guidance)
        end

        def load_ea_extensions(yaml_config, yaml_config_path)
          yaml_config.ea_extension&.each do |ea_extension_path|
            ea_extension_full_path = File.expand_path(
              ea_extension_path, File.dirname(yaml_config_path)
            )
            unless Xmi::EaRoot.loaded_extensions.value?(ea_extension_full_path)
              Xmi::EaRoot.load_extension(ea_extension_full_path)
            end
          end
        end

        KLASS_TYPES = ["uml:Class", "uml:AssociationClass"].freeze

        def find_packaged_klass(index, path, root_model_name: nil)
          segments = path.split("::").reject(&:empty?)
          if root_model_name && segments.first == root_model_name
            segments.shift
          end
          if segments.one?
            named = elements_named(index, KLASS_TYPES, segments.first)
            warn_if_ambiguous(index, path, named)
            named.first
          else
            find_packaged_klass_by_path(index, segments)
          end
        end

        def find_packaged_klass_by_path(index, segments)
          klass_name = segments.pop

          matches = elements_named(index, KLASS_TYPES, klass_name)
            .select do |klass|
            match_parent_chain?(index, klass,
                                segments)
          end
          warn_if_ambiguous(index, (segments + [klass_name]).join("::"),
                            matches)
          matches.first
        end

        def find_packaged_datatype(index, path, root_model_name: nil)
          segments = path.split("::").reject(&:empty?)
          if root_model_name && segments.first == root_model_name
            segments.shift
          end
          if segments.one?
            named = elements_named(index, ["uml:DataType"], segments.first)
            warn_if_ambiguous(index, path, named)
            named.first
          else
            find_packaged_datatype_by_path(index, segments)
          end
        end

        def find_packaged_datatype_by_path(index, segments)
          datatype_name = segments.pop

          matches = elements_named(index, ["uml:DataType"], datatype_name)
            .select do |datatype|
            match_parent_chain?(index, datatype,
                                segments)
          end
          warn_if_ambiguous(index, (segments + [datatype_name]).join("::"),
                            matches)
          matches.first
        end

        def match_parent_chain?(index, element, parent_segments)
          current = element
          parent_segments.reverse_each do |pkg_name|
            parent = index.find_parent(current.id)
            return false unless parent && parent.name == pkg_name

            current = parent
          end
          true
        end

        # An enumeration resolves by bare name or by package path. The
        # package segments must match the element's parent chain, and a
        # name carried by more than one enumeration is reported the way
        # classes and data types are (#458).
        def find_packaged_enum(index, path)
          segments = path.split("::").reject(&:empty?)
          name = segments.pop

          matches = index.packaged_elements_of_type("uml:Enumeration")
            .select { |enum| enum.name == name }
          unless segments.empty?
            matches = matches.select do |enum|
              match_parent_chain?(index, enum, segments)
            end
          end
          warn_if_ambiguous(index, path, matches)
          matches.first
        end

        def serialize_klass_or_datatype_drop_by_name(xmi_path,
          name, _document = nil, guidance = nil)
          drop = serialize_klass_drop_by_name(xmi_path, name, _document,
                                              guidance, quiet: true)
          drop ||= serialize_datatype_drop_by_name(xmi_path, name, _document,
                                                   guidance, quiet: true)
          drop or warn "No class or data type found for name: #{name}"
          drop
        end

        def serialize_klass_drop_by_name(xmi_path,
          name, _document = nil, guidance = nil, quiet: false)
          GcBudget.gc_when_bloated!
          xmi_path, name, slice = XmiPartialLoadRegistry.rewrite(xmi_path, name)
          parsed = XmiCache.xmi_parse_cache.fetch(xmi_path, slice: slice)
          klass = resolve_packaged_klass(parsed, name)
          if klass.nil?
            warn("Class not found for name: #{name}") unless quiet
            return nil
          end

          ::Ea::Xmi::LiquidDrops::KlassDrop.new(
            klass, guidance, guided_drop_options(parsed, guidance)
          )
        end

        def serialize_datatype_drop_by_name(xmi_path, name, _document = nil,
          guidance = nil, quiet: false)
          GcBudget.gc_when_bloated!
          xmi_path, name, slice = XmiPartialLoadRegistry.rewrite(xmi_path, name)
          parsed = XmiCache.xmi_parse_cache.fetch(xmi_path, slice: slice)
          datatype = resolve_packaged_datatype(parsed, name)
          if datatype.nil?
            warn("Datatype not found for name: #{name}") unless quiet
            return nil
          end

          ::Ea::Xmi::LiquidDrops::DataTypeDrop.new(
            datatype, guidance, guided_drop_options(parsed, guidance)
          )
        end

        def serialize_enum_drop_by_name(xmi_path, name, _document = nil)
          GcBudget.gc_when_bloated!
          xmi_path, name, slice = XmiPartialLoadRegistry.rewrite(xmi_path, name)
          parsed = XmiCache.xmi_parse_cache.fetch(xmi_path, slice: slice)
          raw_enum = find_packaged_enum(parsed.parser.xmi_index, name)
          if raw_enum.nil?
            warn "Enumeration not found for name: #{name}"
            return nil
          end

          enum = parsed.xmi_id_index[raw_enum.id]
          ::Ea::Xmi::LiquidDrops::EnumDrop.new(
            enum, parsed.drop_options
          )
        end

        # Loader.build_drop_options banks a guidance-less LookupService in
        # the cached parse - guidance arrives per macro invocation, after
        # the parse is banked - so the drop's init_guidance lookup branch
        # indexes an empty guidance set and every attribute renders
        # Used/Guidance empty (metanorma-plugin-lutaml#409). Rebuild the
        # lookup with the invocation's guidance; the service memoizes its
        # indexes lazily, so this is one small object per drop.
        def guided_drop_options(parsed, guidance)
          return parsed.drop_options unless guidance

          parsed.drop_options.merge(
            lookup: ::Ea::Xmi::LookupService.new(parsed.parser, guidance),
          )
        end

        private

        # Same-named elements of the given types, in the index's order, which
        # is EA's project-tree order on both routes.
        def elements_named(index, types, name)
          types.flat_map { |type| index.packaged_elements_of_type(type) }
            .select { |element| element.name == name }
        end

        # The macro cannot tell two same-named elements under same-named
        # packages apart; the index order decides. Say which one was taken.
        def warn_if_ambiguous(index, path, matches)
          return unless matches.size > 1

          paths = matches.map { |match| full_path(index, match) }
          listed = paths.join(", ")
          warn "#{path}: #{matches.size} elements match (#{listed}); " \
               "using #{paths.first}, the first in EA's project-tree order. " \
               "Spell out the full package path to choose one."
        end

        def full_path(index, element)
          names = [element.name]
          current = element
          while (parent = index.find_parent(current.id))
            names << parent.name
            current = parent
          end
          names.reverse.join("::")
        end

        def resolve_packaged_klass(parsed, name)
          root_model_name = parsed.parser.xmi_root_model.model.name
          raw_klass = find_packaged_klass(
            parsed.parser.xmi_index, name,
            root_model_name: root_model_name
          )
          raw_klass && parsed.xmi_id_index[raw_klass.id]
        end

        def resolve_packaged_datatype(parsed, name)
          root_model_name = parsed.parser.xmi_root_model.model.name
          raw_datatype = find_packaged_datatype(
            parsed.parser.xmi_index, name,
            root_model_name: root_model_name
          )
          raw_datatype && parsed.xmi_id_index[raw_datatype.id]
        end
      end
    end
  end
end
