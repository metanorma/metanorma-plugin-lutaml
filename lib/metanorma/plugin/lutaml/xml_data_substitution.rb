# frozen_string_literal: true

require "set"

module Metanorma
  module Plugin
    module Lutaml
      # Materializes XSD substitution groups before the schema is compiled:
      # the compiler knows only the head element's name, so an element
      # reference to a head becomes a choice of the substituting members
      # declared in the loaded documents, and the substitution attributes
      # are dropped with the mechanism they describe.
      #
      # Nothing an instance can carry is lost: every member keeps its own
      # element name and type, the head stays a branch when it is not
      # abstract, and a cluster whose every member cannot be spelled in the
      # referencing document is left untouched — the binding guard then
      # refuses it where the root reaches it.
      class XmlDataSubstitution
        XSD = "http://www.w3.org/2001/XMLSchema"
        OCCURRENCE = %w[minOccurs maxOccurs].freeze

        def initialize(documents)
          @documents = documents
          @failed = Set.new
          @heads = substitution_heads
        end

        def expand
          @documents.each do |document, namespace|
            document.xpath("//*[local-name()='element' and @ref]").each do |ref|
              next unless ref.xpath("ancestor::*[local-name()='annotation']")
                           .empty?

              expand_ref(ref, namespace)
            end
          end
          drop_mechanism
        end

        private

        def expand_ref(ref, namespace)
          key = resolve(ref, ref["ref"], namespace)
          head = @heads[key]
          return unless head

          branches = branch_references(ref, key, head)
          unless branches
            @failed << key
            return
          end

          choice = ref.document.create_element(xsd_name(ref, "choice"))
          OCCURRENCE.each do |name|
            choice[name] = ref[name] if ref[name]
          end
          branches.each do |reference|
            element = ref.document.create_element(xsd_name(ref, "element"))
            element["ref"] = reference
            choice.add_child(element)
          end
          ref.replace(choice)
        end

        # The head's own spelling for its branches, then a spelling for
        # every member; nil when a member cannot be named where the
        # reference lives.
        def branch_references(ref, key, head)
          references = []
          references << ref["ref"] unless head[:abstract]
          spellings = head[:members].map do |member, namespace|
            spelling(ref, namespace, member["name"], key[1])
          end
          return nil if spellings.any?(&:nil?)

          (references + spellings).uniq
        end

        def spelling(ref, namespace, local, head_namespace)
          if namespace == head_namespace
            prefix = ref["ref"].to_s.include?(":") &&
              ref["ref"].split(":", 2).first
            prefix ? "#{prefix}:#{local}" : local
          else
            space = ref.in_scope_namespaces.find do |declared|
              declared.href == namespace && declared.prefix
            end
            space && "#{space.prefix}:#{local}"
          end
        end

        # The substitution attribute is the mechanism this class rewrites;
        # a cluster that could not be materialized keeps it, so the guard
        # still refuses it where reachable.
        def drop_mechanism
          @heads.each do |key, head|
            next if @failed.include?(key)

            head[:members].each do |member, _|
              member.remove_attribute("substitutionGroup")
            end
          end
        end

        def substitution_heads
          globals = {}
          @documents.each do |document, namespace|
            document
              .xpath("/*[local-name()='schema']/*[local-name()='element' and @name]")
              .each do |node|
                globals[[:element, namespace, node["name"]]] ||= [node, namespace]
              end
          end
          heads = {}
          @documents.each do |document, namespace|
            document
              .xpath("/*[local-name()='schema']/*[local-name()='element' and @substitutionGroup]")
              .each do |member|
                key = resolve(member, member["substitutionGroup"], namespace)
                (heads[key] ||= { members: [], abstract: false })[:members] <<
                  [member, namespace]
              end
          end
          heads.each do |key, head|
            node, = globals[key]
            head[:abstract] = %w[true 1].include?(node && node["abstract"].to_s)
          end
          heads
        end

        # The QName rules the guard applies to references: a prefix names
        # its declaration, an unprefixed reference the default namespace,
        # and with none the reference names no namespace (a chameleon
        # include adopts its includer's).
        def resolve(node, qname, owner)
          local, prefix = qname.to_s.split(":", 2).reverse
          declared = node.in_scope_namespaces
                         .find { |space| space.prefix == prefix }&.href
          namespace = declared ||
            (node.document.root["targetNamespace"] ? "" : owner)
          [:element, namespace.to_s, local]
        end

        def xsd_name(node, local)
          prefix = node.in_scope_namespaces
                       .find { |space| space.href == XSD }&.prefix
          prefix ? "#{prefix}:#{local}" : local
        end
      end
    end
  end
end
