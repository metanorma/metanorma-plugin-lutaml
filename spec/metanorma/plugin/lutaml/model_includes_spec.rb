# frozen_string_literal: true

require_relative "../../../spec_helper"
require "fileutils"
require "tmpdir"

# The model front end preprocesses the document and each included file as
# separate source texts through one shared document context. The express
# index the document header declares and the AsciiDoc include directives
# in a directive block body (the legacy reader expanded them before the
# preprocessor read the block) both have to carry across that boundary.
RSpec.describe "Metanorma::Plugin::Lutaml::Model front end includes" do
  let(:index) { fixtures_path("lutaml_exp_arm_svgmap_index.yaml") }
  let(:header) do
    "= Document title\n" \
      ":lutaml-express-index: express_index; #{index}\n\nHeader.\n"
  end
  let(:template) do
    "{% for schema in context.schemas %}{{ schema.id }}{% endfor %}"
  end

  def preprocess(document, text)
    Metanorma::Plugin::Lutaml::Model::Source.new(document).process(text)
  end

  it "serves a block in an included file from the document header's express index" do
    Dir.mktmpdir do |dir|
      document = model_document
      document.current_dir = dir
      preprocess(document, header)
      included = <<~ADOC
        [lutaml_express_liquid,express_index,context]
        ----
        #{template}
        ----
      ADOC

      out = preprocess(document, included)

      expect(out).to include("Activity_method_assignment_arm")
    end
  end

  it "expands an AsciiDoc include in a block body against the included file's directory" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "partial.liquid"), "#{template}\n")
      document = model_document
      document.current_dir = dir
      preprocess(document, header)
      included = <<~ADOC
        [lutaml_express_liquid,express_index,context]
        ---
        include::partial.liquid[]
        ---
      ADOC

      out = preprocess(document, included)

      expect(out).to include("Activity_method_assignment_arm")
      expect(out).not_to include("include::partial.liquid")
    end
  end

  it "does not load a declared index when the source has no directive" do
    Dir.mktmpdir do |dir|
      missing_index = File.join(dir, "missing_index.yaml")
      document = model_document
      document.current_dir = dir
      text = "= Document title\n" \
             ":lutaml-express-index: express_index; #{missing_index}\n\n" \
             "Body.\n"

      expect { preprocess(document, text) }.not_to raise_error
      expect(preprocess(document, text)).to include("Body.")
    end
  end

  it "loads the declared express index when a directive block requests it" do
    Dir.mktmpdir do |dir|
      document = model_document
      document.current_dir = dir
      text = <<~ADOC
        = Document title
        :lutaml-express-index: express_index; #{index}

        [lutaml_express_liquid,express_index,context]
        ----
        #{template}
        ----
      ADOC

      out = preprocess(document, text)

      expect(out).to include("Activity_method_assignment_arm")
    end
  end

  it "normalizes whitespace-only rendered lines to empty lines" do
    expect(Metanorma::Plugin::Lutaml::Utils.blank_whitespace_lines(
             ["a", "  ", "\t", "b"],
           )).to eq(["a", "", "", "b"])
  end

  it "ignores another hook's document object in the shared source context" do
    Dir.mktmpdir do |dir|
      foreign = Object.new
      attributes = { "lutaml_model_document" => foreign }
      text = "= Document title\n\nHeader.\n"

      out = Metanorma::Document::Builder::Source.with_document_context(
        base_dir: dir, docfile: File.join(dir, "document.adoc"),
        attributes: attributes,
      ) { Metanorma::Plugin::Lutaml::ModelHook.call(text, :asciidoc) }

      expect(out).to eq(text)
      expect(attributes["lutaml_model_document"]).to equal(foreign)
    end
  end

  it "sets the current source directory on its own model document" do
    Dir.mktmpdir do |dir|
      attributes = {}

      Metanorma::Document::Builder::Source.with_document_context(
        base_dir: dir, docfile: File.join(dir, "document.adoc"),
        attributes: attributes,
      ) { Metanorma::Plugin::Lutaml::ModelHook.call("= Title\n\nBody.\n", :asciidoc) }

      document = attributes["lutaml_model_document"]
      expect(document).to be_a(Metanorma::Plugin::Lutaml::Model::Document)
      expect(document.current_dir).to eq(File.expand_path(dir))
    end
  end
end
