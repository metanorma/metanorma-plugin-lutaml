# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # Seals an Asciidoctor processor class's static configuration as
      # shareable read-only content.
      #
      # Asciidoctor's Processor.config is +@config ||= {}+, and
      # Processor#initialize reads it (+self.class.config.merge config+)
      # for every macro, block and preprocessor a document activates.
      # metanorma compiles documents in non-main Ractors, where a class
      # instance variable is neither readable when it holds a plain Hash
      # nor writable when it is unset (Ractor::IsolationError): the
      # first processor a worker instantiates would die there.
      #
      # The +use_dsl+ declarations write the configuration while the
      # class body runs, which happens in the main Ractor - every plugin
      # file loads there, before any worker starts. The value is sealed
      # once the body is complete (Metanorma::Plugin::Lutaml.const_added
      # calls this the moment the constant appears), and every Ractor
      # reads it. A class that declares nothing is sealed as an empty
      # Hash, so the worker's +||=+ never writes.
      module SealedExtensionConfig
        class << self
          # Seals +processor_class+'s static configuration and returns
          # the shareable Hash.
          def seal!(processor_class)
            config = processor_class.config
            return config if Ractor.shareable?(config)

            processor_class.instance_variable_set(
              :@config, Ractor.make_shareable(config)
            )
          end
        end
      end
    end
  end
end
