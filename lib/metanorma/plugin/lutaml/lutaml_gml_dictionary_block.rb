# frozen_string_literal: true

module Metanorma
  module Plugin
    module Lutaml
      class LutamlGmlDictionaryBlock < ::Asciidoctor::Extensions::BlockProcessor
        include LutamlGmlDictionaryBase

        use_dsl
        named :lutaml_gml_dictionary
        on_context :open
        parse_content_as :raw

        def process(parent, reader, attrs)
          source = reader.lines.join("\n")
          tmpl = LiquidTemplateCache.fetch_or_store(
            source, owner: self.class.name
          ) { ::Liquid::Template.parse(source) }
          render(tmpl, parent, attrs, attrs[2])
        end
        SealedExtensionConfig.seal!(self)
      end
    end
  end
end
