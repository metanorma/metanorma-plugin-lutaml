# frozen_string_literal: true

require "spec_helper"
require_relative "../../../../lib/metanorma/plugin/lutaml/model/document"
require_relative "../../../../lib/metanorma/plugin/lutaml/model/block_macro"

RSpec.describe Metanorma::Plugin::Lutaml::Model::BlockMacro do
  subject(:expander) { described_class.new(document) }

  let(:document) do
    Metanorma::Plugin::Lutaml::Model::Document.new(base_dir: Dir.pwd)
  end

  it "expands a GML dictionary block macro into the rendered table" do
    core = Ceradoc::AsciiDoc.parse_to_core(<<~ADOC)
      = Doc

      lutaml_gml_dictionary::spec/fixtures/lutaml/Building_class.xml[template="spec/fixtures/lutaml/liquid_templates/_custom_gml_dictionary.liquid",context=dict]
    ADOC
    expect(core.children.any? do |child|
      child.is_a?(Ceradoc::CoreModel::ParagraphBlock)
    end).to be(true)

    expander.expand(core)

    tables = core.children.grep(Ceradoc::CoreModel::Table)
    expect(tables.size).to eq(1)
  end

  it "expands a klass table block macro into the rendered table" do
    core = Ceradoc::AsciiDoc.parse_to_core(<<~ADOC)
      = Doc

      lutaml_klass_table::spec/fixtures/lutaml/parentless_union.xmi[name="NilReason"]
    ADOC

    expander.expand(core)

    tables = core.children.grep(Ceradoc::CoreModel::Table)
    expect(tables.size).to eq(1)
  end

  it "expands block macro lines in source text" do
    text = <<~ADOC
      = Doc

      lutaml_klass_table::spec/fixtures/lutaml/parentless_union.xmi[name="NilReason"]
    ADOC
    expanded = described_class.expand_text(document, text)

    expect(expanded).to include("|===")
    expect(expanded).not_to include("lutaml_klass_table::")
  end
end
