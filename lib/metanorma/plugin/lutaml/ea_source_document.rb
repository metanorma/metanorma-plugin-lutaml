# frozen_string_literal: true

require "delegate"
require "ea/xmi"

module Metanorma
  module Plugin
    module Lutaml
      # The Liquid-drop document the datamodel-description macros
      # (lutaml_uml_datamodel_description, lutaml_ea_xmi) render from,
      # routed by the source's extension (#488): an XMI export parses
      # into the Sparx graph those drops were written against, while a
      # .qea database feeds them straight from its rows — the EA-native
      # lazy rendering of lutaml/ea#278, with no XMI materialization in
      # between.
      module EaSourceDocument
        # @param full_path [String] path to the model source
        # @param guidance [Hash, nil] the invocation's guidance, as the
        #   config's `guidance` file loads it
        # @return [Ea::Xmi::LiquidDrops::RootDrop]
        def self.liquid_drops(full_path, guidance)
          unless File.extname(full_path).downcase == ".qea"
            return ::Ea::Xmi::Parser.serialize_to_liquid(full_path, guidance)
          end

          require "metanorma/plugin/lutaml/ea_qea_drops_compat"

          parsed = ::Ea::Qea::LazyDrops.parsed_graph(full_path,
                                                     guidance: guidance)
          # The XMI-parser drop options this macro renders under omit
          # with_assoc: association end attributes stay out of the
          # class/data-type attribute tables and render from the
          # associations tables alone.
          options = guided_drop_options(parsed, guidance).merge(with_assoc: false)
          ::Ea::Xmi::LiquidDrops::RootDrop.new(
            parsed.uml_document, guidance, options
          )
        end

        # The XMI route hands the drops a lookup carrying the invocation's
        # guidance — Ea::Xmi::Parser#serialize_to_liquid builds its
        # LookupService with it — and KlassDrop resolves guidance through
        # options[:lookup] (#409). The QEA lookup is built at parse time,
        # before any guidance exists, so it answers every cross-reference
        # the drops ask for except that one: keep it for the
        # cross-references it reads off the database, and serve the
        # guidance read from a guidance-carrying service over the same
        # parser facade.
        #
        # @param parsed [Ea::Qea::LazyDrops::LazyGraph]
        # @param guidance [Hash, nil]
        # @return [Hash] the drop options of the parse, guidance-aware
        def self.guided_drop_options(parsed, guidance)
          return parsed.drop_options unless guidance

          parsed.drop_options.merge(
            lookup: QeaGuidedLookup.new(
              parsed.drop_options[:lookup],
              ::Ea::Xmi::LookupService.new(parsed.parser, guidance),
            ),
          )
        end

        # The QEA cross-reference surface with the guidance read of a
        # LookupService: everything the drops look up stays on the
        # database indexes, only klass_guidance_for reaches the
        # guidance-carrying service.
        class QeaGuidedLookup < SimpleDelegator
          def initialize(lookup, guidance_lookup)
            super(lookup)
            @guidance_lookup = guidance_lookup
          end

          def klass_guidance_for(name, absolute_path)
            @guidance_lookup.klass_guidance_for(name, absolute_path)
          end
        end
        private_constant :QeaGuidedLookup
      end
    end
  end
end
