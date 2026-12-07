# frozen_string_literal: true

require "lutaml/model"
require "set"

module Metanorma
  module Plugin
    module Lutaml
      # Finds schema shapes the XML compiler would bind to the wrong class or
      # attribute. The compiler keys generated names by local name only, so
      # only components reachable from the root may share a generated name.
      class XmlDataBindingGuard
        XSD = "http://www.w3.org/2001/XMLSchema"
        # Prefix-independent xpaths (a schema may declare the XSD namespace
        # under any prefix); the XSD-namespace restriction of the former
        # xs:* forms is applied in Ruby, where it is exact.
        SCHEMA_CHILDREN = "/*[local-name()='schema']/*"
        GLOBALS = "#{SCHEMA_CHILDREN}[local-name()='complexType' or " \
                  "local-name()='simpleType' or local-name()='element' or " \
                  "local-name()='attribute' or local-name()='group' or " \
                  "local-name()='attributeGroup']".freeze
        TYPE_REFERENCES = %w[type base itemType memberTypes].freeze
        TYPE_KINDS = %w[complexType simpleType].freeze
        CLASS_KINDS = %i[type group].freeze
        LOCAL_KINDS = %i[element attribute attributeGroup].freeze
        INHERITING = %w[group attributeGroup extension restriction].freeze
        ANONYMOUS_PREFIXES = { "complexType" => "CT",
                               "simpleType" => "ST" }.freeze
        # The parser drops these when they declare a namespace prefix.
        # A union of these accepts any text, so the value survives even though
        # the compiler ignores the union's anonymous members.
        TEXT_TYPES = %w[string token].freeze
        REDEFINED = "/*[local-name()='schema']/*[local-name()='redefine']/*" \
                    "[local-name()='group' or local-name()='attributeGroup']"
        NAMESPACE_DROPPED = %w[element attribute attributeGroup complexType
                               simpleType complexContent simpleContent
                               extension sequence group].freeze

        RESERVED_MEMBERS = (
          Object.public_instance_methods.map(&:to_s) +
          %w[initialize record_mutation value_set_for to_liquid]
        ).to_set.freeze

        def initialize(documents, declaration, namespace)
          @documents = documents
          @declaration = declaration
          @namespace = namespace
          # moxml documents carry no URL; the loader's schema wrappers
          # do. The lookup keys on the root element, whose wrapper is
          # stable where a node's +document+ wrapper is minted afresh.
          @urls = {}
          @urls = documents.to_h { |document, _| [document.root, document.url] }
          @index = build_index
          @reachable = reachable_keys
        end

        def check
          reject_namespace_clashes
          reject_class_clashes
          reject_untyped_elements
          reject_member_clashes
          reject_declared_namespaces
          reject_derived_simple_content
          reject_all_groups
          reject_open_content
          reject_anonymous_unions
          reject_redefined_groups
          reject_content_attributes
          reject_reserved_members
        end

        # Removes global components the root never uses, so that an unused
        # type cannot replace a used one of the same name. Returns whether
        # anything was removed.
        def prune
          kept = reachable_nodes.to_set { |node, _| location(node) }
          removed = @documents.flat_map do |document, _|
            document.xpath(GLOBALS).reject do |node|
              kept.include?(location(node))
            end
          end
          removed.each(&:remove)
          removed.any?
        end

        # Rewrites every accepted union — members that are all text, named or
        # anonymous — to name the text builtin directly, the one shape the
        # compiler keeps the value through. Mutates the parsed documents in
        # place, before they are compiled or written out.
        def normalize_text_unions
          each_reachable("union").each do |union, owner|
            next if union.xpath("*[local-name()='simpleType']").empty?
            next unless text_union?(union, owner)

            union.xpath("*[local-name()='simpleType']").each(&:remove)
            union["memberTypes"] = text_reference(union)
          end
        end

        # The namespace a prefix (nil for none) names where +node+ is: the
        # in-scope declarations, inherited ones included.
        def self.declared_namespace(node, prefix)
          node.in_scope_namespaces.find { |space| space.prefix == prefix }&.href
        end

        def self.class_key(name)
          utils = ::Lutaml::Model::Utils
          utils.snake_case(utils.camel_case(name))
        end

        private

        def location(node)
          [@urls[node.document.root], node.path]
        end

        def build_index
          @documents.each_with_object({}) do |(document, namespace), index|
            document.xpath(GLOBALS).each do |node|
              kind = TYPE_KINDS.include?(node.name) ? :type : node.name.to_sym
              (index[[kind, namespace, node["name"]]] ||= []) <<
                [node, namespace]
            end
          end
        end

        def root_key
          [:element, @namespace, @declaration["name"]]
        end

        def reachable_keys
          seen = { root_key => true }
          pending = [[@declaration, @namespace]]
          until pending.empty?
            node, owner = pending.pop
            fresh = references(node, owner).uniq.reject { |key| seen[key] }
            fresh.each { |key| seen[key] = true }
            pending.concat(fresh.flat_map { |key| @index.fetch(key, []) })
          end
          @referenced = seen
          seen.keys.select { |key| @index.key?(key) }
        end

        def reachable_nodes
          @reachable_nodes ||= @reachable.flat_map { |key| @index.fetch(key) }
        end

        def references(node, owner)
          schema_elements(node, "descendant-or-self").flat_map do |item|
            keys = TYPE_REFERENCES.flat_map { |name| item[name].to_s.split }
              .map { |reference| reference_key(item, :type, reference, owner) }
            next keys unless item["ref"]

            keys << reference_key(item, item.name.to_sym, item["ref"], owner)
          end
        end

        # An unprefixed reference with no default namespace names no
        # namespace, except inside a chameleon include, which adopts one.
        def reference_key(node, kind, reference, owner)
          local, prefix = reference.split(":", 2).reverse
          declared = self.class.declared_namespace(node, prefix)
          [kind, declared || unqualified(node, owner), local]
        end

        def unqualified(node, owner)
          node.document.root["targetNamespace"] ? "" : owner
        end

        def reject_namespace_clashes
          types = @reachable.select { |kind, _, _| kind == :type }
          clashes = names_in_several_namespaces(types)
          unless clashes.empty?
            raise XmlDataLoader::Error,
                  "Types in several namespaces: #{clashes.join(', ')}"
          end

          locals = @reachable.select { |kind, _, _| LOCAL_KINDS.include?(kind) }
          clashes = names_in_several_namespaces(locals)
          return if clashes.empty?

          raise XmlDataLoader::Error,
                "Declarations in several namespaces: #{clashes.join(', ')}"
        end

        def names_in_several_namespaces(keys)
          keys.group_by { |kind, _, name| [kind, name] }
            .select { |_, group| group.size > 1 }
            .map { |(_, name), _| name }
        end

        def reject_class_clashes
          clash = generated_names.group_by(&:first).find do |_, entries|
            entries.map(&:last).uniq.size > 1
          end
          return unless clash

          raise XmlDataLoader::Error,
                "Schema components generate one class: #{clash.first}"
        end

        def generated_names
          global_names + anonymous_names
        end

        def global_names
          @reachable.filter_map do |kind, namespace, name|
            next unless CLASS_KINDS.include?(kind)

            [self.class.class_key(name), [kind, namespace, name]]
          end
        end

        def anonymous_names
          each_reachable("element", "attribute").flat_map do |node, owner|
            node.element_children.filter_map do |child|
              prefix = ANONYMOUS_PREFIXES[child.name]
              next unless prefix

              [self.class.class_key("#{prefix}_#{node['name']}"),
               [owner, child.to_xml]]
            end
          end
        end

        def each_reachable(*names)
          locals = names.map { |name| "local-name()='#{name}'" }.join(" or ")
          path = "descendant-or-self::*[(#{locals}) and " \
                 "not(ancestor::*[local-name()='annotation'])]"
          roots = [[@declaration, @namespace], *reachable_nodes].uniq
          roots.flat_map do |node, owner|
            node.xpath(path).map { |item| [item, owner] }
          end
        end

        def reject_untyped_elements
          untyped = each_reachable("element").map(&:first).find do |node|
            !node["type"] && !node["ref"] &&
              node.xpath("*[local-name()='complexType' or " \
                         "local-name()='simpleType']").empty?
          end
          return unless untyped

          raise XmlDataLoader::Error,
                "Element #{untyped['name']} has no type, so its content " \
                "cannot bind"
        end

        def reject_member_clashes
          each_reachable("complexType").each do |type, owner|
            members = collect_members(type, owner, {}).uniq
            clash = members.group_by { |_, _, name, _| snake(name) }
              .find { |_, group| group.size > 1 }
            raise_member_clash(*clash) if clash
          end
        end

        def raise_member_clash(attribute, group)
          names = group.map { |_, _, name, _| name }
          if group.all? { |kind, *| kind == "element" } &&
              names.uniq.one? && group.map { |_, space, *| space }.uniq.size > 1
            raise XmlDataLoader::Error,
                  "Element #{names.first} is in several namespaces"
          end

          raise XmlDataLoader::Error,
                "Members map to one attribute #{attribute}: " \
                "#{names.join(', ')}"
        end

        # The XSD parser discards a component that declares a namespace
        # (xmlns or xmlns:p) on itself, and its content goes unbound.
        def reject_declared_namespaces
          reachable_nodes.map(&:first).uniq.each do |node|
            axis = node == @declaration ? "descendant" : "descendant-or-self"
            predicate = "[not(ancestor-or-self::*[local-name()='annotation'])]"
            dropped = schema_elements(node, axis, predicate)
                             .find { |item| namespace_dropped?(item) }
            raise_dropped(dropped) if dropped
          end
        end

        def namespace_dropped?(node)
          NAMESPACE_DROPPED.include?(node.name) &&
            node.namespace_definitions.any?
        end

        def raise_dropped(node)
          raise XmlDataLoader::Error,
                "Schema #{node.name} #{node['name'] || node['ref']} " \
                "declares a namespace, so its content cannot bind"
        end

        # The compiler treats a complex base type of simpleContent as a
        # value type, so the attributes the base declares are not bound.
        def reject_derived_simple_content
          each_reachable("extension", "restriction").each do |node, owner|
            next unless node.parent.name == "simpleContent"

            key = reference_key(node, :type, node["base"], owner)
            next unless attributes_below?(key, {})

            raise XmlDataLoader::Error,
                  "Type derived from complex type #{key.last} drops its " \
                  "attributes, so they cannot bind"
          end
        end

        def attributes_below?(key, seen)
          return false if seen[key]

          seen[key] = true
          @index.fetch(key, []).any? do |target, owner|
            target.name == "complexType" &&
              derivation_carries_attributes?(target, owner, seen)
          end
        end

        def derivation_carries_attributes?(type, owner, seen)
          derivation = type.at_xpath("*[local-name()='simpleContent']/*")
          return false unless derivation

          derivation.xpath("*[local-name()='attribute' or " \
                           "local-name()='attributeGroup' or " \
                           "local-name()='anyAttribute']").any? ||
            attributes_below?(reference_key(derivation, :type,
                                            derivation["base"], owner), seen)
        end

        # The compiler binds no element of an xs:all, so every child is lost.
        def reject_all_groups
          return if each_reachable("all").empty?

          raise XmlDataLoader::Error,
                "Schema uses xs:all, whose children cannot bind"
        end

        # Wildcards, substitution groups and mixed content cannot bind —
        # but only where the root reaches them: unreferenced globals carry
        # nothing the instance could bind and are pruned before compilation.
        # Substitution clusters are materialized into explicit choices before
        # this guard runs (XmlDataSubstitution); a cluster it could not
        # materialize keeps the attribute, and a reachable head or member
        # then refuses here. The root declaration is exempt: the loader
        # binds that element by name.
        def reject_open_content
          heads = substitution_heads
          each_reachable("any", "anyAttribute").each do |node, _|
            raise unbindable_content_error(node)
          end
          each_reachable("element").each do |node, owner|
            # Unresolved read: the substitution pass removes the attribute
            # through a wrapper whose cached read the element may not share.
            raise unbindable_content_error(node) if
              node.attribute("substitutionGroup")
            next if node.equal?(@declaration)
            next unless heads.include?([:element, owner, node["name"]])

            raise unbindable_content_error(node)
          end
          each_reachable("complexType").each do |type, _|
            next unless %w[true 1].include?(type["mixed"].to_s)

            raise unbindable_content_error(type)
          end
        end

        def substitution_heads
          @documents.flat_map do |document, namespace|
            document
              .xpath("//*[local-name()='element' and @substitutionGroup]")
              .map do |node|
                reference_key(node, :element, node["substitutionGroup"],
                              namespace)
              end
          end.to_set
        end

        def unbindable_content_error(node)
          XmlDataLoader::Error.new(
            "Schema #{File.basename(@urls[node.document.root].to_s)} uses " \
            "wildcard or mixed content or substitution groups, which cannot bind",
          )
        end

        # The compiler skips a union's anonymous member types. A union whose
        # members are all text binds its value as text — it is rewritten to
        # carry the text builtin as its named member before compilation
        # (normalize_text_unions); any other anonymous member would keep the
        # value from binding and is refused.
        def reject_anonymous_unions
          each_reachable("union").each do |union, owner|
            next if union.xpath("*[local-name()='simpleType']").empty?
            next if text_union?(union, owner)

            raise XmlDataLoader::Error,
                  "Union with anonymous member types cannot bind its values"
          end
        end

        def text_union?(union, owner)
          text_union_members?(union, owner, {})
        end

        def text_union_members?(union, owner, seen)
          anonymous = union.xpath("*[local-name()='simpleType']")
          named = union["memberTypes"].to_s.split
          anonymous.all? { |member| text_anonymous_member?(member, owner, seen) } &&
            named.all? { |reference| text_type?(union, reference, owner, seen) }
        end

        def text_anonymous_member?(member, owner, seen)
          restriction = member.at_xpath("*[local-name()='restriction']")
          return false unless restriction

          text_type?(restriction, restriction["base"].to_s, owner, seen)
        end

        # Follows named simpleTypes through their restrictions until a text
        # builtin; a cycle, a dangling reference or a non-text builtin is
        # not text.
        def text_type?(node, reference, owner, seen)
          _, namespace, local = reference_key(node, :type, reference, owner)
          return TEXT_TYPES.include?(local) if namespace == XSD
          return false if seen[[namespace, local]]

          seen[[namespace, local]] = true
          types = @index.fetch([:type, namespace, local], [])
          return false if types.empty?

          types.all? do |type, type_owner|
            text_type_node?(type, type_owner, seen)
          end
        end

        def text_type_node?(type, owner, seen)
          union = type.at_xpath("*[local-name()='union']")
          return text_union_members?(union, owner, seen) if union

          restriction = type.at_xpath("*[local-name()='restriction']")
          return false unless restriction

          text_type?(restriction, restriction["base"].to_s, owner, seen)
        end

        # The XSD namespace may be declared under any prefix; memberTypes
        # must use the spelling this document resolves.
        def text_reference(union)
          prefix = union.in_scope_namespaces
                        .find { |space| space.href == XSD }&.prefix
          prefix ? "#{prefix}:string" : "string"
        end

        # The loader does not follow xs:redefine, so the redefined group's
        # members never reach the model.
        def reject_redefined_groups
          @documents.each do |document, namespace|
            document.xpath(REDEFINED).each do |node|
              key = [node.name.to_sym, namespace, node["name"]]
              next unless @referenced[key]

              raise XmlDataLoader::Error,
                    "Schema redefines #{node.name} #{node['name']}, so its " \
                    "members cannot bind"
            end
          end
        end

        # An attribute named content takes the slot the value is bound to.
        def reject_content_attributes
          each_reachable("complexType").each do |type, owner|
            next unless type.at_xpath("*[local-name()='simpleContent']")

            clash = collect_members(type, owner, {}).find do |kind, _, name, _|
              kind == "attribute" && snake(name) == "content"
            end
            next unless clash

            raise XmlDataLoader::Error,
                  "Attribute content collides with the value of a type " \
                  "with simple content"
          end
        end

        # A member named like a method every object has would replace it on
        # the generated model (hash, send, freeze, dup, initialize ...).
        def reject_reserved_members
          each_reachable("complexType").each do |type, owner|
            clash = collect_members(type, owner, {}).find do |_, _, name, _|
              RESERVED_MEMBERS.include?(snake(name))
            end
            next unless clash

            raise XmlDataLoader::Error,
                  "Member #{clash[2]} is named like a method of every " \
                  "Ruby object, so it cannot bind"
          end
        end

        def snake(name)
          ::Lutaml::Model::Utils.snake_case(name)
        end

        def collect_members(node, owner, seen)
          node.element_children.flat_map do |child|
            next [] unless child.namespace&.href == XSD

            case child.name
            when "element", "attribute" then [member(child, owner)]
            when "simpleType", "annotation" then []
            when "restriction" then inherited_members(child, owner, seen)
            when *INHERITING
              inherited_members(child, owner, seen) +
                collect_members(child, owner, seen)
            else collect_members(child, owner, seen)
            end
          end
        end

        def member(node, owner)
          unless node["ref"]
            return [node.name, owner, node["name"], declared_type(node)]
          end

          _, namespace, local = reference_key(node, node.name.to_sym,
                                              node["ref"], owner)
          [node.name, namespace, local, :ref]
        end

        # Repeats of one declaration share a type, so they stay one member.
        # A local and a global of one name do not, and must not merge.
        def declared_type(node)
          inline = "*[local-name()='complexType' or local-name()='simpleType']"
          node["type"] || node.xpath(inline).map(&:to_xml).join
        end

        def inherited_members(node, owner, seen)
          reference = node["ref"] || node["base"]
          return [] unless reference

          kind = node["ref"] ? node.name.to_sym : :type
          key = reference_key(node, kind, reference, owner)
          return [] if seen[key]

          seen[key] = true
          @index.fetch(key, []).flat_map do |target, target_owner|
            collect_members(target, target_owner, seen)
          end
        end

        # The elements of the XSD namespace along +axis+ of +node+ (a
        # chameleon include's content is in no namespace and is not
        # offered). +predicate+ narrows the axis in xpath.
        def schema_elements(node, axis, predicate = "")
          node.xpath("#{axis}::*#{predicate}")
            .select { |item| item.namespace&.href == XSD }
        end
      end
    end
  end
end
