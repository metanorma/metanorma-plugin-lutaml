# frozen_string_literal: true

require "liquid"

module Metanorma
  module Plugin
    module Lutaml
      # The plugin's Liquid environment, built once in the main Ractor
      # and published as shareable read-only content.
      #
      # Liquid::Environment.new can only run in the main Ractor: it
      # materializes a strainer class per environment, and
      # Liquid::StrainerTemplate.inherited sets an instance variable on
      # that class - Ruby forbids setting a class's instance variables
      # from a non-main Ractor, even for a class the worker itself just
      # created (Ractor::IsolationError). The environment a worker
      # renders with therefore cannot be built there: the main Ractor
      # builds it, Ractor.make_shareable seals it, and every Ractor
      # reads {ENVIRONMENT}.
      #
      # The seal needs one substitution: see {EXCEPTION_RENDERER}.
      #
      # Nothing on the plugin's render path mutates the sealed
      # environment: it registers no per-render filters, so Liquid's
      # strainer-template class cache (#create_strainer) is never
      # written.
      class LiquidEnvironment
        # Liquid's identity exception renderer. Liquid's own is a lambda
        # defined inside Environment#initialize, whose +self+ is the
        # environment being sealed - a self-referential proc, which
        # make_shareable rejects ("Proc's self is not shareable"). This
        # one's self is this class, so sealing the environment seals it.
        EXCEPTION_RENDERER = ->(exception) { exception }

        # Liquid records every registered filter in the strainer
        # template class's +@filter_methods+ set, which each filter call
        # reads (StrainerTemplate#invoke). Ractor.make_shareable reports
        # the environment shareable without reaching into that class's
        # instance variable, so it is sealed here as well: a worker
        # reading the plain Set dies on its first filter.
        def self.seal_strainer_filter_methods(liquid_env)
          strainer_template =
            liquid_env.instance_variable_get(:@strainer_template)
          filter_methods =
            strainer_template.instance_variable_get(:@filter_methods)
          return filter_methods if Ractor.shareable?(filter_methods)

          strainer_template.instance_variable_set(
            :@filter_methods, Ractor.make_shareable(filter_methods)
          )
        end

        # The environment every Ractor renders with: the plugin's
        # custom tag and filters, registered before the seal.
        ENVIRONMENT = Ractor.make_shareable(
          ::Liquid::Environment.new.tap do |liquid_env|
            liquid_env.register_tag(
              "keyiterator",
              ::Metanorma::Plugin::Lutaml::Liquid::CustomBlocks::KeyIterator,
            )
            liquid_env.register_filter(
              ::Metanorma::Plugin::Lutaml::Liquid::CustomFilters,
            )
            liquid_env.exception_renderer = EXCEPTION_RENDERER
            seal_strainer_filter_methods(liquid_env)
          end,
        )

        private_constant :EXCEPTION_RENDERER

        class << self
          # The sealed Liquid environment, shared read-only with every
          # Ractor. Nothing registers into it afterwards: the seal makes
          # that raise, which is the point.
          def environment
            ENVIRONMENT
          end
        end
      end
    end
  end
end
