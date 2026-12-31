require "bundler/setup"
require "moxml"
require_relative "../lib/metanorma-plugin-lutaml"
require "rspec-html-matchers"

require "tempfile"
require "rspec/matchers"
require "metanorma-core"
require "metanorma/standoc"
require "metanorma/standoc/version"
require "metanorma-standoc"
require "xml-c14n"
require "canon"
require "ceradoc"
require "ceradoc/asciidoc"

require_relative "../lib/metanorma/plugin/lutaml/model/document"
require_relative "../lib/metanorma/plugin/lutaml/model/source"
require_relative "../lib/metanorma/plugin/lutaml/model/block_macro"
require_relative "../lib/metanorma/plugin/lutaml/model/entity_reference"

Canon::Config.configure do |config|
  config.profile = :metanorma
end

Dir[File.expand_path("./support/**/**/*.rb", __dir__)].each do |f|
  require f
end

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.include RSpecHtmlMatchers

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  config.before(:suite) do
    require "lutaml/uml"
    require "ea/xmi"
  end

  # Cross-group retention is the suite's memory ratchet (#396): the
  # process-global caches (XMI parse graphs, Expressir repositories and
  # their format memos, XSD/JSON-schema models) hold everything the
  # first group parsed for the whole run. Flushing them at file
  # boundaries keeps each family's footprint its own — a per-context
  # flush would re-parse within heavily nested files — and the
  # content-keyed caches re-parse on next touch, so correctness is
  # unaffected.
  spec_file = nil
  config.before do |example|
    file = example.file_path
    next if file == spec_file

    spec_file = file
    Metanorma::Plugin::Lutaml::CacheRegistry.clear_all
    Metanorma::Plugin::Lutaml::ExpressRepositoryCache.clear
    GC.start(full_mark: true)
  end
end

BLANK_HDR = <<~HDR.freeze
  <?xml version="1.0" encoding="UTF-8"?>
  <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="semantic" version="#{Metanorma::Standoc::VERSION}" flavor="standoc">
    <bibdata type="standard">
      <title language="en" type="main">Document title</title>
      <language>en</language>
      <script>Latn</script>
      <status>
        <stage>published</stage>
      </status>
      <copyright>
        <from>#{Date.today.year}</from>
      </copyright>
      <ext>
        <doctype>standard</doctype>
        <flavor>standoc</flavor>
      </ext>
    </bibdata>
    <metanorma-extension>
      <semantic-metadata>
          <stage-published>true</stage-published>
      </semantic-metadata>
      <presentation-metadata>
        <toc-heading-levels>2</toc-heading-levels>
        <html-toc-heading-levels>2</html-toc-heading-levels>
        <doc-toc-heading-levels>2</doc-toc-heading-levels>
        <pdf-toc-heading-levels>2</pdf-toc-heading-levels>
      </presentation-metadata>
    </metanorma-extension>
HDR

def strip_guid(xml)
  xml
    .gsub(%r{ id="_[^"]+"}, ' id="_"')
    .gsub(%r{ target="_[^"]+"}, ' target="_"')
    .gsub(%r{<fetched>[^<]+</fetched>}, "<fetched/>")
    .gsub(%r{ schema-version="[^"]+"}, "")
end

def remove_xml_whitespaces(xml)
  xml.gsub("\\n", "").gsub(/>\s*/, ">").gsub(/\s*</, "<")
end

def xml_string_content(xml)
  require "moxml"
  # Leptris serializes empty elements expanded (<xref ...></xref>);
  # the suite's expectations carry the self-closing form asciidoctor
  # emits, so the normalization canonicalizes adjacent open/close
  # pairs (an empty element is the only legal adjacent pair).
  strip_guid(
    Moxml.parse(xml).to_xml
      .gsub(%r{(<[A-Za-z][^>]*?)></[A-Za-z][^>]*>}, '\1/>'),
  )
end

# The document context the plugin's model front end reads: the working
# directory is the document directory (docfile "test.adoc").
def model_document(attributes = {})
  document = Metanorma::Plugin::Lutaml::Model::Document.new(
    base_dir: Dir.pwd, docfile: File.join(Dir.pwd, "test.adoc"),
  )
  attributes.each do |name, value|
    document.attributes[name.to_s] = value.to_s
  end
  document
end

# Runs +input+ through the plugin's model front end: source preprocessing
# (the line preprocessors), the block macros expanded at source level and
# the inline entity references expanded in the CoreModel, and returns the
# expanded AsciiDoc text.
def expand_model_frontend(input, attributes = {})
  document = model_document(attributes)
  expanded = Metanorma::Plugin::Lutaml::Model::Source
    .new(document).process(inline_includes(input))
  if block_macro?(expanded)
    expanded = Metanorma::Plugin::Lutaml::Model::BlockMacro
      .expand_text(document, expanded)
  end
  if inline_macro?(expanded)
    core = Ceradoc::AsciiDoc.parse_to_core(expanded)
    Metanorma::Plugin::Lutaml::Model::EntityReference.new(document).expand(core)
    serialized = Ceradoc::AsciiDoc.serialize(core)
      .lines.reject { |line| AUTO_SECTION_ANCHOR.match?(line) }.join
    return restore_header(expanded, serialized)
  end
  Metanorma::Plugin::Lutaml::Model::EntityReference.new(document)
    .expand_source(expanded)
end

# Ceradoc's serializer collapses the document attribute entries onto the
# author line; the source's header carries them one per line (the
# `:novalid:` and `:docfile:` attributes among them), so put the original
# header back before the serialized body.
def restore_header(original, serialized)
  return serialized unless original.lines.first.to_s.start_with?("= ")

  original_header = original.split("\n\n", 2).first
  serialized_body = serialized.split("\n\n", 2)[1]
  return serialized unless serialized_body

  "#{original_header}\n\n#{serialized_body}"
end

# The Asciidoctor preprocessor reader resolves include:: directives while
# preprocessing, so the preprocessors saw included content. Inline them here
# before the model front end's source preprocessing runs.
def inline_includes(text, dir = Dir.pwd, seen = [])
  text.each_line.map do |line|
    match = /\Ainclude::([^\[]+)\[\]\s*\z/.match(line)
    next line unless match

    path = File.expand_path(match[1], dir)
    next line if !File.file?(path) || seen.include?(path)

    inline_includes(File.read(path), File.dirname(path), seen + [path])
  end.join
end

# The block macros expand at source level; the inline macros expand in
# the parsed CoreModel.
def block_macro?(text)
  %w[
    lutaml_klass_table:: lutaml_enum_table:: lutaml_gml_dictionary::
  ].any? { |macro| text.include?(macro) }
end

def inline_macro?(text)
  %w[lutaml_table:: lutaml_figure::].any? { |macro| text.include?(macro) }
end

# Ceradoc's serializer emits the auto-generated section anchors its
# parser assigns (leading underscore); the legacy Asciidoctor input path
# did not carry them as explicit anchors.
AUTO_SECTION_ANCHOR = /^\[\[_[^\]\s]+\]\]\s*$/

def metanorma_convert(input, attributes = {})
  Asciidoctor.convert(expand_model_frontend(input, attributes),
                      backend: :standoc,
                      header_footer: true,
                      agree_to_terms: true,
                      to_file: false,
                      safe: :safe,
                      attributes: [
                        "nodoc", "stem",
                        "xrefstyle=short",
                        "docfile=test.adoc",
                        "output_dir="
                      ])
end

def metanorma_process(input, attributes = {})
  expanded = expand_model_frontend(input, attributes)
  if defined?(Metanorma::Input::Document)
    Metanorma::Input::Document.new.process(
      expanded, "test.adoc", :standoc, type: :standoc
    )
  else
    Metanorma::Input::Asciidoc.new.process(expanded, "test.adoc", :standoc)
  end
end

def fixtures_path(path)
  File.join(File.expand_path("./fixtures/lutaml", __dir__), path)
end

# Decorated image paths are emitted docfile-relative (#325): specs convert
# with the docfile directory at the repository root, so the emitted form
# is the fixtures path relative to it.
def relative_fixtures_path(path)
  Pathname.new(fixtures_path(path))
    .relative_path_from(Pathname.new(Dir.pwd)).to_s
end

def datastruct_fixtures_path(path)
  File.join(
    File.expand_path("../spec/fixtures/lutaml/datastruct", __dir__), path
  )
end

def strip_src(xml)
  xml.gsub(/\ssrc="[^"]+"/, ' src="_"').gsub(/\sfilename="[^"]+"/,
                                             ' filename="_"')
end
