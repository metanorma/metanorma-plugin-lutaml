# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      # Renders LutaML data instances through a Liquid template.
      #
      # Data definitions and instances in separate files:
      #
      #   [lutaml_data,<definitions.lml>,<instances.lml|yaml|json>,<context>]
      #   ----
      #   {% for check in context.S158Checks.checks %}
      #   {{ check.dev_id }}
      #   {% endfor %}
      #   ----
      #
      # Data definitions and instances in the same file:
      #
      #   [lutaml_data,<definitions.lml>,<context>]
      #
      # XML instances bound through an XSD definition:
      #
      #   [lutaml_data,<definition.xsd>,<instances.xml>,<context>]
      #
      # Options can be supplied as a JSON object:
      #
      #   [lutaml_data,models.lml,store,options={"include_path":"templates"}]
      #
      # Data from a registered provider (see DataProviders), with the
      # query's keyword arguments under `arguments`:
      #
      #   [lutaml_data,provider:ituob.edition,edition,
      #    options={"arguments":{"register":"e212-mnc","as_of":1170}}]
      #
      # (written on one line in a document)
      #
      # XML Schema definitions with XML instance documents — the schema
      # (XSD) derives the model classes in-memory and the instance document
      # parses against them (needs lutaml-model >= 0.8.176):
      #
      #   [lutaml_data,<schema.xsd>,<instance.xml>,<context>]
      #   ----
      #   {% for ft in context.CTS100FCFeatureCatalogue.s100_fc_feature_types %}
      #   {{ ft.name }}
      #   {% endfor %}
      #   ----
      class LutamlDataPreprocessor < BasePreprocessor
        DATA_FILE_EXTENSIONS = %w[.lml .yaml .yml .json .xml].freeze
        DEFAULT_CONTEXT_NAME = "lutaml_data"
        PROVIDER_SOURCE = /\Aprovider:(?<name>[^.]+)\.(?<query>.+)\z/

        DATA_BLOCK_REGEX = %r{
          ^
          \[
          \blutaml_data\b
          ,(?<definition_file>[^,\[\]]+)
          (?<rest>.*)
          \]
        }x

        protected

        def lutaml_liquid?(line)
          line.match(DATA_BLOCK_REGEX)
        end

        def index_type_name
          "LutaML data"
        end

        def load_lutaml_file(_document, file_path, _options)
          require "lutaml/lml"
          ::Lutaml::Lml.parse_document(File.new(file_path, encoding: "UTF-8"))
        end

        private

        def process_text_blocks(document, input_lines, _express_indexes)
          line = input_lines.next
          block_header_match = lutaml_liquid?(line)
          return [line] unless block_header_match

          definition_file, instance_file, context_name, options =
            parse_header_logged(block_header_match)

          end_mark = input_lines.next
          lines = extract_block_lines(input_lines, end_mark)

          render_block(
            document: document,
            lines: lines,
            definition_file: definition_file,
            instance_file: instance_file,
            context_name: context_name,
            options: options,
          )
        end

        def parse_header_logged(match)
          parse_header(match)
        rescue StandardError => e
          log_block_failure(e)
          raise e
        end

        def parse_header(match)
          definition_file = match[:definition_file].strip
          options, segments = split_options(match[:rest])

          data_segments, name_segments = segments
            .reject(&:empty?).partition { |segment| data_file?(segment) }

          [definition_file, data_segments.last,
           name_segments.last || DEFAULT_CONTEXT_NAME, options]
        end

        def split_options(rest)
          object_options = rest.match(/,\s*options=(\{.*\})\s*,?\s*\z/)
          if object_options
            require "json"
            return [JSON.parse(object_options[1]),
                    rest[0...object_options.begin(0)].split(",").map(&:strip)]
          end

          split_inline_options(rest.split(",").map(&:strip))
        end

        def split_inline_options(segments)
          options_start = segments.index { |segment| segment.include?("=") }
          return [{}, segments] unless options_start

          options = parse_options(",#{segments[options_start..].join(',')}")
          [options, segments[0...options_start]]
        end

        def data_file?(segment)
          DATA_FILE_EXTENSIONS.include?(File.extname(segment).downcase)
        end

        def render_data_template(document:, lines:, # rubocop:disable Metrics/ParameterLists,Metrics/MethodLength
                                 definition_file:, instance_file:,
                                 context_name:, options:)
          xml_binding = xml_binding?(definition_file, instance_file)
          definition_path, instances_path = resolve_data_paths(
            document, definition_file, instance_file
          )
          if xml_binding
            instances = XmlDataLoader.new.load(definition_path, instances_path,
                                               location: options["location"])
            return [render_xml_liquid(lines, document, options, context_name,
                                      instances)]
          end

          instances = load_model_instances(definition_path, instances_path)
          [render_liquid(lines, document, options, context_name, instances)]
        rescue StandardError => e
          log_block_failure(e)
          raise e
        end

        def xml_binding?(definition_file, instance_file)
          xsd = File.extname(definition_file).downcase == ".xsd"
          xml = instance_file &&
            File.extname(instance_file).downcase == ".xml"
          if xsd && !xml
            raise StandardError, "XSD definitions require an XML instance file"
          elsif xml && !xsd
            raise StandardError, "XML instances require an XSD definition file"
          end

          xsd
        end

        def load_model_instances(definition_path, instances_path)
          compiler = ::Lutaml::Lml::ModelCompiler.new
          compiler.compile(File.new(definition_path, encoding: "UTF-8"))
          deep_stringify(load_instances(instances_path, compiler).to_h)
        end

        def render_block(document:, lines:, definition_file:, **rest)
          provider = definition_file.match(PROVIDER_SOURCE)
          unless provider
            return render_data_template(document: document, lines: lines,
                                        definition_file: definition_file,
                                        **rest)
          end

          render_provider_template(document, lines, provider,
                                   rest[:context_name], rest[:options])
        end

        def render_provider_template(document, lines, provider, # rubocop:disable Metrics/ParameterLists
                                     context_name, options)
          arguments, clean_options = provider_arguments(options)
          data = DataProviders.query(provider[:name], provider[:query],
                                     arguments)
          parsed_template = prepared_template(document, lines, clean_options)
          [parsed_template.render(context_name => data)]
        rescue StandardError => e
          log_block_failure(e)
          raise e
        end

        def prepared_template(document, lines, options)
          file_system = build_file_system(document, options)
          parsed_template = LiquidTemplateCache.fetch_or_store(
            lines.join("\n"), owner: self.class.name
          ) { template(lines) }
          LiquidTemplateCache.prepare_for_render(
            parsed_template, file_system: file_system
          )
        end

        def provider_arguments(options)
          arguments = options.fetch("arguments", {})
          unless arguments.is_a?(Hash)
            raise StandardError, "lutaml_data provider `arguments` must " \
                                 "be a JSON object"
          end

          [arguments, options.except("arguments")]
        end

        def log_block_failure(error)
          ::Metanorma::Util.log(
            "[#{self.class.name}] Failed to parse LutaML data block: " \
            "#{error.message}",
            :error,
          )
        end

        def render_liquid(lines, document, options, context_name, instances)
          parsed_template = prepared_template(document, lines, options)
          parsed_template.render(context_name => instances)
        end

        # A template that names a field the schema lacks, uses an unknown
        # filter or tag, or prints a structure fails the block; the error
        # text is never written into the document.
        def render_xml_liquid(lines, document, options, context_name,
                              instances)
          file_system = build_file_system(document, options)
          source = lines.join("\n")
          parsed_template = LiquidTemplateCache.fetch_or_store(
            source,
            owner: "#{self.class.name}#render_xml_liquid",
            parse_options: { error_mode: :strict },
          ) { ::Liquid::Template.parse(source, error_mode: :strict) }
          LiquidTemplateCache.prepare_for_render(
            parsed_template, file_system: file_system
          )
          parsed_template.render!({ context_name => instances },
                                  strict_variables: true,
                                  strict_filters: true)
        end

        # Liquid resolves variable lookups by string keys; the compiled
        # LML models hash with symbols
        def deep_stringify(value)
          case value
          when Hash
            value.transform_keys(&:to_s)
              .transform_values { |v| deep_stringify(v) }
          when Array
            value.map { |v| deep_stringify(v) }
          else
            value
          end
        end

        def resolve_data_paths(document, definition_file, instance_file)
          definition_path = Utils.relative_file_path(document, definition_file)
          unless File.file?(definition_path)
            raise StandardError, index_missing_message(definition_file)
          end

          instances_path = instance_file &&
            Utils.relative_file_path(document, instance_file)
          if instances_path && !File.file?(instances_path)
            raise StandardError, index_missing_message(instance_file)
          end

          [definition_path, instances_path || definition_path]
        end

        # Schema-driven reading: the XSD is the schema of record. Derive
        # the model classes in-memory (no generated files) and parse the
        # XML instance document against them; liquid sees the parsed
        # model keyed by its root class name, matching the LML flow.

        def load_instances(path, compiler)
          case File.extname(path).downcase
          when ".lml" then load_lml_instances(path, compiler)
          when ".json" then load_structured_instances(path, compiler,
                                                      :parse_json_data)
          else load_structured_instances(path, compiler, :parse_yaml_data)
          end
        end

        def load_lml_instances(path, compiler)
          doc = load_lutaml_file(nil, path, {})
          root = doc.instance
          return [] unless root

          [[root.type.to_s, compiler.hydrate(doc)]]
        rescue StandardError => e
          raise StandardError, "Failed to parse LutaML instances in " \
                               "`#{path}`: #{e.message}"
        end

        def load_structured_instances(path, compiler, parser)
          data = send(parser, path)
          entries = data.is_a?(Array) ? data : [data]
          entries.map { |entry| build_structured_entry(path, compiler, entry) }
        rescue StandardError => e
          raise e if e.message.start_with?("Instance", "Unknown type")

          raise StandardError, "Failed to load data instances in " \
                               "`#{path}`: #{e.message}"
        end

        def build_structured_entry(path, compiler, entry)
          type = entry.delete("type")
          unless type
            raise StandardError, "Instance in `#{path}` is missing the " \
                                 "`type` key"
          end

          klass = compiler.compiled_classes[demodulize(type)]
          unless klass
            raise StandardError,
                  "Unknown type `#{type}` in `#{path}`"
          end

          [demodulize(type), klass.from_hash(entry)]
        end

        def parse_yaml_data(path)
          require "yaml"
          YAML.safe_load(File.read(path, encoding: "UTF-8"))
        end

        def parse_json_data(path)
          require "json"
          JSON.parse(File.read(path, encoding: "UTF-8"))
        end

        def demodulize(name)
          name.to_s.split("::").last
        end
        SealedExtensionConfig.seal!(self)
      end
    end
  end
end
