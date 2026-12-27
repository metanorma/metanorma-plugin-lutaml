# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # Registry of Ruby data providers that `lutaml_data` blocks can query.
      #
      # A provider gem registers a factory under a name:
      #
      #   Metanorma::Plugin::Lutaml::DataProviders.register("ituob") do
      #     Ituob::Provider.new
      #   end
      #
      # and ships that call in
      # `lib/metanorma/plugin/lutaml/data_providers/<name>.rb`, which is
      # required on first use of an unregistered name.
      #
      # The provider object lists the queries a document may call in
      # `lutaml_data_queries`; each query takes keyword arguments and
      # returns lutaml-model objects, which reach Liquid unconverted.
      #
      # The registries are per Ractor: factory blocks and provider
      # instances are unshareable, so they cannot cross a Ractor
      # boundary. A worker Ractor resolves a provider by re-loading the
      # provider file published by publish_ractor_state! and registering
      # into its own registry; a factory registered directly at runtime
      # is only reachable from the Ractor that registered it.
      module DataProviders
        class Error < StandardError; end

        NAME_PATTERN = /\A[a-z0-9_]+\z/
        DISCOVERY_PATH = "metanorma/plugin/lutaml/data_providers"

        class << self
          def register(name, &factory)
            name = validate_name(name)
            unless factory
              raise ArgumentError, "provider `#{name}` needs a factory"
            end

            factories[name] = factory
            providers.delete(name)
          end

          def unregister(name)
            factories.delete(name.to_s)
            providers.delete(name.to_s)
          end

          def query(name, query_name, arguments = {})
            provider = fetch(name)
            query_name = query_name.to_s
            unless allowed_queries(provider).include?(query_name)
              raise Error, "provider `#{name}` has no query `#{query_name}`"
            end

            provider.public_send(query_name,
                                 **arguments.transform_keys(&:to_sym))
          end

          def fetch(name)
            name = validate_name(name)
            discover(name) unless factories.key?(name)
            factory = factories.fetch(name) do
              raise Error, "no LutaML data provider named `#{name}`"
            end
            providers[name] ||= factory.call
          end

          # Discovers every provider file and publishes the map from
          # provider name to file path as a shareable snapshot, which
          # the worker Ractors read. Call in the main Ractor before the
          # workers start: a worker cannot run the RubyGems lookup, and
          # `require` is a no-op for a file the main Ractor loaded.
          def publish_ractor_state!
            return unless Ractor.current == Ractor.main

            files = provider_files
            files.each_value { |path| require path }
            @provider_files = Ractor.make_shareable(files)
            nil
          end

          private

          def validate_name(name)
            name = name.to_s
            return name if NAME_PATTERN.match?(name)

            raise Error, "invalid LutaML data provider name `#{name}`"
          end

          def factories
            RactorStore.fetch(:lutaml_plugin_data_provider_factories) { {} }
          end

          def providers
            RactorStore.fetch(:lutaml_plugin_data_provider_instances) { {} }
          end

          def provider_files
            Gem.find_files("#{DISCOVERY_PATH}/*.rb").to_h do |path|
              [File.basename(path, ".rb"), File.expand_path(path)]
            end
          end

          def discover(name)
            if Ractor.current == Ractor.main
              Gem.find_files("#{DISCOVERY_PATH}/#{name}.rb").each do |path|
                require path
              end
            else
              path = @provider_files&.fetch(name, nil)
              unless path
                raise Error, "LutaML data provider `#{name}` was not " \
                             "discovered before worker Ractors started; " \
                             "call DataProviders.publish_ractor_state! " \
                             "in the main Ractor"
              end

              evaluate_in_worker(path)
            end
          end

          # `load` evaluates the file in the main Ractor on Ruby 4.1, so the
          # registration lands in the main Ractor's registry and the worker
          # never sees it. Evaluating the source on a module the worker
          # itself creates keeps the file in the worker's context on every
          # Ruby, and keeps the provider's own constants in a namespace the
          # worker owns: Ruby 4.1 refuses constant writes to a module another
          # Ractor created.
          def evaluate_in_worker(path)
            namespace = Module.new
            namespace.class_eval(File.read(path), path) # rubocop:todo Security/Eval
            namespaces << namespace
            nil
          end

          def namespaces
            RactorStore.fetch(:lutaml_plugin_data_provider_namespaces) { [] }
          end

          def allowed_queries(provider)
            unless provider.respond_to?(:lutaml_data_queries)
              raise Error, "provider #{provider.class} does not declare " \
                           "`lutaml_data_queries`"
            end

            provider.lutaml_data_queries.map(&:to_s)
          end
        end
      end
    end
  end
end
