# frozen_string_literal: true

require "delegate"
require "lutaml/model"
require "lutaml/xml"
require "moxml"
require "securerandom"
require "uri"
require "tmpdir"

module Metanorma
  module Plugin
    module Lutaml
      # Compiles fresh bindings and retains typed model values.
      class XmlDataLoader
        class Error < StandardError; end

        # A parsed schema document together with the URL it was read
        # from: schemaLocation resolution and the private-schema copies
        # key on it. moxml documents carry no base URL, so the pair
        # travels as one delegating object.
        class SchemaDocument < SimpleDelegator
          attr_reader :url

          def initialize(document, url)
            super(document)
            @url = url
          end
        end

        XSD_NAMESPACE = XmlDataBindingGuard::XSD
        # Prefix-independent xpaths: schemas declare the XSD namespace
        # under any prefix (xs:, xsd:), and moxml's xpath resolves
        # local names reliably where prefix mappings do not.
        REFERENCES = "/*[local-name()='schema']/*" \
                     "[local-name()='import' or local-name()='include']"
        GLOBAL_TYPES = "/*[local-name()='schema']/*" \
                       "[local-name()='complexType' or " \
                       "local-name()='simpleType']"
        PRESERVED_ATTRIBUTE_NAMESPACES = [
          XmlDataValueCheck::XSI_NAMESPACE,
          "http://www.w3.org/XML/1998/namespace",
        ].freeze
        XSI_NAMESPACE = XmlDataValueCheck::XSI_NAMESPACE
        TYPE_REFERENCES = XmlDataBindingGuard::TYPE_REFERENCES
        RENAMED_TYPE_PREFIX = "XmlDataType"

        def load(definition_path, instances_path, location: nil)
          definition_path = File.expand_path(definition_path)
          instances_path = File.expand_path(instances_path)
          load_files(definition_path, instances_path, location)
        rescue StandardError, ScriptError => e
          raise Error, "XML data #{instances_path} with XSD " \
                       "#{definition_path}: #{e.message}"
        end

        private

        # The moxml context and the compiler lock are per Ractor: a
        # Moxml::Context and a Mutex are unshareable, and the classes a
        # compile defines belong to the Ractor compiling them.
        def moxml_context
          RactorStore.fetch(:lutaml_plugin_moxml_context) do
            Moxml.new(:leptris)
          end
        end

        def compiler_mutex
          RactorStore.fetch(:lutaml_plugin_compiler_mutex) { Mutex.new }
        end

        def load_files(definition_path, instances_path, location)
          schema = read_schema(definition_path, location: location)
          instance = read_instance(instances_path)
          documents = schema_documents(schema)
          declaration = root_declaration(documents, instance.root) ||
            raise(Error, "No XSD declaration for #{instance.root.name}")
          XmlDataSubstitution.new(documents).expand
          guard = XmlDataBindingGuard.new(documents, declaration,
                                          instance.root.namespace&.href.to_s)
          reject_unbindable(documents, guard, instance)
          guard.normalize_text_unions

          Dir.mktmpdir("lutaml-xml-data") do |directory|
            renamed = private_schemas(documents, guard, directory)
            source, base = compile_source(schema, instance, declaration,
                                          documents)
            base = renamed || base || location || File.dirname(definition_path)
            compiler_mutex.synchronize do
              with_group_classes(documents) do
                bind(source, instance, declaration, base)
              end
            end
          end
        end

        # The compiler defines each xs:group model as a top-level class and
        # registers it by bare name in the default context. Left behind, the
        # next load's same-named group would reopen it and inherit its
        # attributes; an existing class of that name would be altered.
        def with_group_classes(documents)
          names = group_names(documents).uniq.map do |name|
            ::Lutaml::Model::Utils.camel_case(name)
          end
          taken = names.find { |name| Object.const_defined?(name, false) }
          raise Error, "Group #{taken} names an existing class" if taken

          registered = registry_entries(names)
          begin
            yield
          ensure
            forget_group_classes(names, registered)
          end
        end

        def registry_entries(names)
          types = register_registry.types
          names.to_h do |name|
            key = registry_key(name)
            [key, types.key?(key) ? types[key] : nil]
          end
        end

        def registry_key(name)
          ::Lutaml::Model::Utils.snake_case(name).to_sym
        end

        # The context the compiler registers the generated group classes
        # in: lutaml's generated register_class_with_id keys off
        # Config.default_register, which a host (e.g. uniword's load-time
        # pin to :uniword) may have moved away from :default. The group
        # bookkeeping reads the register context; collision detection
        # (built_in_symbols) keeps reading the default context.
        def register_context
          ::Lutaml::Model::GlobalContext
            .context(::Lutaml::Model::Config.default_register)
        end

        def register_registry
          register_context.registry
        end

        def group_registry
          ::Lutaml::Model::GlobalContext.default_context.registry
        end

        # Restores the registry entry this load changed and removes the
        # class it created: the entry is restored whenever it differs from
        # the caller's previous one; the constant is removed only when it
        # is still the class the entry named (a class another thread put
        # under the same name stays).
        def forget_group_classes(names, registered)
          types = register_registry.types
          names.each do |name|
            key = registry_key(name)
            group = types[key]
            next if group.equal?(registered[key])

            restore_entry(types, key, registered[key])
            Object.send(:remove_const, name) if owned_constant?(group, name)
          end
          ::Lutaml::Model::GlobalContext.resolver
            .clear_cache(register_context.id)
        end

        def owned_constant?(group, name)
          group.is_a?(Class) &&
            Object.const_defined?(name, false) &&
            Object.const_get(name, false).equal?(group)
        end

        def restore_entry(types, key, previous)
          previous ? types[key] = previous : types.delete(key)
        end

        # A root from an imported namespace compiles from its own document,
        # because the compiler resolves equal type names by local name.
        # The declaration's document is the raw moxml node owner; the
        # schema wrapper carrying its URL is looked up by identity.
        def compile_source(schema, instance, declaration, documents)
          root_namespace = instance.root.namespace&.href.to_s
          target_namespace = schema.root["targetNamespace"].to_s
          return [schema, nil] if root_namespace == target_namespace

          document = documents.find do |parsed, _|
            parsed == declaration.document
          end&.first || schema
          [document, File.dirname(document.url)]
        end

        # Parses a schema, remembering the URL its relative
        # schemaLocations resolve against (moxml documents carry no
        # base URL). A location names the directory the file was
        # resolved from.
        def read_schema(path, location: nil)
          base = if location
                   File.join(File.expand_path(location),
                             File.basename(path))
                 else
                   path
                 end
          SchemaDocument.new(parse_xml(path), File.expand_path(base))
        end

        def read_instance(path)
          parse_xml(path)
        end

        def parse_xml(path)
          moxml_context.parse(File.read(path, encoding: "UTF-8"))
        end

        # This lookup binds the expanded element name, independently of the
        # instance's choice of namespace prefix. Compilation remains upstream.
        def root_declaration(documents, root)
          documents.each do |document, namespace|
            next unless namespace == root.namespace&.href.to_s

            elements = document.xpath(
              "/*[local-name()='schema']/*[local-name()='element']",
            )
            declaration = elements.find do |element|
              element["name"] == root.name
            end
            return declaration if declaration
          end
          nil
        end

        # Pairs each document with its effective namespace: a chameleon
        # include has none of its own and inherits the including schema's.
        def schema_documents(schema, namespace = nil, visited = {})
          namespace ||= schema.root["targetNamespace"].to_s
          return [] if visited[[schema.url, namespace]]

          visited[[schema.url, namespace]] = true
          references = schema.xpath(REFERENCES)
          [[schema, namespace]] + references.flat_map do |reference|
            next [] unless reference["schemaLocation"]

            document = read_schema(reference_path(reference, schema))
            schema_documents(
              document, effective_namespace(reference, document, namespace),
              visited
            )
          end
        end

        # A schemaLocation is a URI reference: the file it opens is named
        # by the decoded path, as the validator resolves it.
        def reference_path(reference, document)
          File.expand_path(URI::DEFAULT_PARSER.unescape(
                             reference["schemaLocation"],
                           ), File.dirname(document.url))
        end

        def encoded_location?(documents)
          documents.any? do |document, _|
            document.xpath(REFERENCES).any? do |node|
              node["schemaLocation"]&.include?("%")
            end
          end
        end

        def effective_namespace(reference, document, namespace)
          declared = document.root["targetNamespace"]
          return namespace if declared.nil? && reference.name == "include"

          declared.to_s
        end

        def reject_unbindable(documents, guard, instance)
          guard.check
          reject_dynamic_types(instance)
        end

        # Hydration follows the declared type, so a derived type's content
        # would be dropped. The attribute's namespace decides: a schema
        # may declare its own `type` attribute unrelated to xsi.
        def reject_dynamic_types(instance)
          typed = instance.xpath("//*[@*[local-name()='type']]")
          element = typed.find do |node|
            node.attributes.any? do |attribute|
              attribute.name == "type" &&
                attribute.namespace&.href == XSI_NAMESPACE
            end
          end
          return unless element

          raise Error, "Element #{element.name} uses xsi:type, " \
                       "which cannot bind"
        end

        def global_types(document)
          document.xpath(GLOBAL_TYPES)
        end

        # The compiler gives a schema type named like a built-in (Date) the
        # built-in's symbol, so it would replace xs:date. A private copy of
        # the validated schemas carries those types under another name.
        def private_schemas(documents, guard, directory)
          pruned = guard.prune
          shadowing = shadowing_types(documents)
          return unless pruned || shadowing.any? ||
            encoded_location?(documents)

          copy_schemas(documents, shadowing, directory)
        end

        def copy_schemas(documents, shadowing, directory)
          parsed = documents.map(&:first)
          files = parsed.map(&:url).uniq.each_with_index.to_h do |url, index|
            [url, "schema-#{index}.xsd"]
          end
          parsed.each do |document|
            rename_types(document, shadowing)
            relocate_references(document, files)
          end
          write_schemas(parsed, files, directory)
        end

        def write_schemas(parsed, files, directory)
          parsed.uniq(&:url).each do |document|
            File.write(File.join(directory, files[document.url]),
                       document.to_xml)
          end
          directory
        end

        def shadowing_types(documents)
          reserved = built_in_symbols
          names = documents.flat_map do |document, _|
            global_types(document).map { |type| type["name"] }
          end
          taken = (names + group_names(documents)).map do |name|
            XmlDataBindingGuard.class_key(name)
          end
          (names + group_names(documents)).uniq.select do |name|
            reserved.include?(::Lutaml::Model::Utils.snake_case(name))
          end.to_h { |name| [name, unused_type_name(name, taken)] }
        end

        def group_names(documents)
          documents.flat_map do |document, _|
            document
              .xpath("/*[local-name()='schema']/*[local-name()='group']")
              .map { |group| group["name"] }
          end
        end

        def unused_type_name(name, taken)
          candidate = "#{RENAMED_TYPE_PREFIX}#{name}"
          while taken.include?(XmlDataBindingGuard.class_key(candidate))
            candidate = "#{RENAMED_TYPE_PREFIX}#{candidate}"
          end
          taken << XmlDataBindingGuard.class_key(candidate)
          candidate
        end

        # Names the compiler would resolve to something other than the
        # schema's own component: built-in data types and every type the
        # default registry already holds (the XSD model's List, Key, Field).
        def built_in_symbols
          table = ::Lutaml::Model::Schema::XmlCompiler::SupportedDataTypes
          built_in = table.each.flat_map do |name, info|
            symbol = ::Lutaml::Model::Utils.snake_case(name.to_s)
            info[:skippable] ? [symbol, table.primitive_symbol(name)] : [symbol]
          end
          built_in + group_registry.types.keys.map(&:to_s)
        end

        def rename_types(document, shadowing)
          groups = "/*[local-name()='schema']/*[local-name()='group']"
          document.xpath("#{GLOBAL_TYPES} | #{groups}").each do |type|
            next unless shadowing.key?(type["name"])

            type["name"] = shadowing.fetch(type["name"])
          end
          document.xpath("//*").each do |node|
            next unless node.namespace&.href == XSD_NAMESPACE

            rename_references(node, shadowing)
          end
        end

        def rename_references(node, shadowing)
          attributes = TYPE_REFERENCES
          attributes += ["ref"] if node.name == "group"
          attributes.each do |attribute|
            next unless node[attribute]

            node[attribute] = node[attribute].split.map do |reference|
              renamed_reference(node, reference, shadowing)
            end.join(" ")
          end
        end

        def renamed_reference(node, reference, shadowing)
          local, prefix = reference.split(":", 2).reverse
          return reference if declared_namespace(node, prefix) == XSD_NAMESPACE
          return reference unless shadowing.key?(local)

          [prefix, shadowing.fetch(local)].compact.join(":")
        end

        def declared_namespace(node, prefix)
          XmlDataBindingGuard.declared_namespace(node, prefix)
        end

        def relocate_references(document, files)
          document.xpath(REFERENCES).each do |reference|
            next unless reference["schemaLocation"]

            reference["schemaLocation"] =
              files.fetch(reference_path(reference, document))
          end
        end

        def bind(schema, instance, declaration, location)
          token = SecureRandom.hex(12)
          module_name = "LutamlXmlData#{token}"
          register_id = :"lutaml_xml_data_#{token}"
          compiler = compile(schema, instance, location, module_name,
                             register_id)
          model = hydrate(compiler, instance, declaration, module_name,
                          register_id)
          bound_names(model, instance).to_h { |name| [name, model] }
        ensure
          cleanup(module_name, register_id)
        end

        # The model is bound under its root element's name and, when the
        # derived class is named differently, under that class's name as
        # well: documents written against the first XML binding (through
        # 0.7.98) reach the model by the derived class, as in
        # catalogue.CTS100FCFeatureCatalogue.
        def bound_names(model, instance)
          class_name = model.class.name.to_s.split("::").last
          [instance.root.name, class_name].reject(&:empty?).uniq
        end

        def compile(schema, instance, location, module_name, register_id)
          compiler = ::Lutaml::Model::Schema::XmlCompiler
          compiler.to_models(
            schema.to_xml, module_namespace: module_name,
                           register_id: register_id, location: location,
                           namespace: instance.root.namespace&.href,
                           prefix: instance.root.namespace&.prefix,
                           load_classes: true
          )
          compiler
        end

        def hydrate(compiler, instance, declaration, module_name, register_id)
          klass = root_class(compiler, declaration, module_name)
          unless klass.is_a?(Class) && klass < ::Lutaml::Model::Serializable
            raise Error,
                  "Root #{instance.root.name} does not compile to an XML model"
          end

          expose_to_liquid(module_name)
          # Hydrating through the compiled model is the validation: the
          # derived mappings carry the schema's element structure, required
          # cardinality and enumerations, and from_xml raises on content
          # the schema does not allow. Generated-model recursive validation
          # does not preserve private register contexts, so the parse runs
          # against the private register.
          model = klass.from_xml(single_namespace_xml(instance),
                                 register: register_id)
          validate_model(model, register_id)
          XmlDataValueCheck.new(instance, register: register_id).check(model)
          model
        end

        # The compiled model carries the schema's element structure,
        # required cardinality, required attributes and enumeration
        # facets; validating the hydrated root against it replaces the
        # schema validator (no libxml2 under the moxml stack). Nested
        # models validate through the framework's zero-arity recursion,
        # which reads the default register, so the private register is
        # the default for the duration (the caller holds the compiler
        # mutex).
        def validate_model(model, register_id)
          previous = ::Lutaml::Model::Config.default_register
          ::Lutaml::Model::Config.default_register = register_id
          errors = model.validate(register: register_id)
          return if errors.empty?

          raise Error, errors.map(&:message).join("; ")
        ensure
          ::Lutaml::Model::Config.default_register = previous
        end

        def expose_to_liquid(module_name)
          container = Object.const_get(module_name)
          container.constants.map { |name| container.const_get(name, false) }
            .select { |type| type.is_a?(Class) && type < ::Lutaml::Model::Serializable }
            .each { |type| type.prepend(XmlDataView::Model) }
        end

        # Compiled mappings carry one namespace, so validated elements from
        # imported namespaces move onto the root's before hydration. The
        # leptris adapter cannot rebind an element's namespace in place,
        # so the instance is rebuilt under the root's prefix. Rebuilding
        # also flattens text: a comment, processing instruction or CDATA
        # section splits an element's text into nodes, and the binding
        # keeps none of them.
        def single_namespace_xml(instance)
          root = instance.root
          namespace = root.namespace
          reject_unmappable_tree(instance, namespace)

          rebuilt = moxml_context.create_document
          rebuilt.root = rebuild_element(rebuilt, root, namespace)
          declare_namespaces(rebuilt.root, instance)
          rebuilt.to_xml
        end

        def reject_unmappable_tree(instance, namespace)
          instance.xpath("//*").each do |node|
            reject_unmappable(node, namespace)
          end
        end

        def rebuild_element(document, node, namespace)
          prefix = namespace&.prefix
          name = prefix ? "#{prefix}:#{node.name}" : node.name
          element = document.create_element(name)
          copy_attributes(element, node)
          copy_children(document, element, node, namespace)
          element
        end

        def copy_attributes(element, node)
          node.attributes.each do |attribute|
            name = attribute.qualified_name
            name = attribute.name if name.nil? || name.empty?
            element[name] = attribute.value
          end
        end

        def copy_children(document, element, node, namespace)
          node.children.each do |child|
            if child.element?
              element.add_child(rebuild_element(document, child, namespace))
            elsif child.text? || child.cdata?
              element.add_child(document.create_text(child.content))
            end
          end
        end

        # Every namespace the instance declares, so prefixed attributes
        # (xsi:type, xml:lang) keep their bindings on the rebuilt tree.
        def declare_namespaces(root, instance)
          namespace_declarations(instance).each do |prefix, href|
            root.add_namespace(prefix, href)
          end
        end

        def namespace_declarations(instance)
          declarations = instance.xpath("//*").flat_map do |node|
            node.namespace_definitions.map do |definition|
              [definition.prefix, definition.href]
            end
          end
          declarations.uniq.reject { |prefix, _| prefix.nil? }
        end

        def reject_unmappable(node, namespace)
          reject_mixed_children(node)
          attribute = node.attributes.find do |item|
            foreign_attribute?(item, namespace)
          end
          return unless attribute

          raise Error, "Attribute #{attribute.name} is in an imported namespace"
        end

        def reject_mixed_children(node)
          clash = node.element_children.group_by(&:name).find do |_, children|
            children.map { |child| child.namespace&.href }.uniq.size > 1
          end
          return unless clash

          raise Error, "Element #{clash.first} is in several namespaces"
        end

        def foreign_attribute?(attribute, namespace)
          href = attribute.namespace&.href
          return false if href.nil? || href == namespace&.href

          !PRESERVED_ATTRIBUTE_NAMESPACES.include?(href)
        end

        def root_class(compiler, declaration, module_name)
          type = root_type(compiler, declaration)
          name = compiler.builder.all_models.keys.find do |key|
            ::Lutaml::Model::Utils.snake_case(key) == type.to_s
          end
          return unless name

          name = ::Lutaml::Model::Utils.camel_case(name)
          Object.const_get(module_name).const_get(name, false)
        end

        def root_type(compiler, declaration)
          if declaration["type"]
            ::Lutaml::Model::Utils.snake_case(declaration["type"].split(":").last)
          else
            compiler.builder.elements.fetch(declaration["name"]).type.value
          end
        end

        def cleanup(module_name, register_id)
          ::Lutaml::Model::GlobalRegister.remove(register_id) if register_id
          if module_name && Object.const_defined?(module_name, false)
            Object.send(:remove_const, module_name)
          end
          clear_generated_paths(module_name) if module_name
        end

        # ClassLoader requires temporary files; models retain their classes.
        def clear_generated_paths(module_name)
          basename = module_name.downcase
          $LOADED_FEATURES.reject! do |path|
            path.include?("/#{basename}/") ||
              path.end_with?("/#{basename}_registry.rb")
          end
        end
      end
    end
  end
end
