# frozen_string_literal: true

require "spec_helper"
require_relative "../../../../lib/metanorma/plugin/lutaml/model/document"
require_relative "../../../../lib/metanorma/plugin/lutaml/model/entity_reference"

RSpec.describe Metanorma::Plugin::Lutaml::Model::EntityReference do
  subject(:expander) { described_class.new(document) }

  let(:document) do
    Metanorma::Plugin::Lutaml::Model::Document.new(base_dir: Dir.pwd)
  end

  before do
    document.attributes["lutaml_entity_id"] = {
      "Core" => "EAPK_1",
      "class:X:P" => "EAID_2",
      "enum:X:E" => "EAID_3",
      "data_type:X:T" => "EAID_4",
    }
  end

  it "replaces package, class, enum and data type references with xrefs" do
    core = Ceradoc::AsciiDoc.parse_to_core(<<~ADOC)
      = Doc

      See lutaml_table::[package="Core"], lutaml_table::[class="P", package="X"],
      lutaml_table::[enum="E", package="X"] and
      lutaml_table::[data_type="T", package="X"].
    ADOC
    paragraph = core.children.last
    expect(paragraph.children.map(&:class))
      .to eq([Ceradoc::CoreModel::TextContent])

    expander.expand(core)

    targets = []
    walk = lambda do |node|
      if node.is_a?(Ceradoc::CoreModel::CrossReferenceElement)
        targets << node.target
      elsif node.is_a?(Ceradoc::CoreModel::StructuralElement) ||
            node.is_a?(Ceradoc::CoreModel::ChildrenContent) ||
            node.is_a?(Ceradoc::CoreModel::Term)
        Array(node.children).each(&walk)
      end
    end
    walk.call(core)
    expect(targets).to eq(%w[section-EAPK_1 section-EAID_2 section-EAID_3
                              section-EAID_4])
  end

  it "drops references whose entity id is unknown, like the legacy macro" do
    core = Ceradoc::AsciiDoc.parse_to_core(<<~ADOC)
      = Doc

      A lutaml_table::[package="Missing"] B.
    ADOC
    expander.expand(core)
    paragraph = core.children.last
    expect(paragraph.children.grep(Ceradoc::CoreModel::CrossReferenceElement))
      .to be_empty
    texts = paragraph.children.grep(Ceradoc::CoreModel::TextContent)
    expect(texts.map(&:text).join).to eq("A  B.")
  end

  it "expands references inside list items and table cells" do
    core = Ceradoc::AsciiDoc.parse_to_core(<<~ADOC)
      = Doc

      * item lutaml_table::[package="Core"]

      [cols="a"]
      |===
      |cell lutaml_table::[package="Core"]
      |===
    ADOC
    expander.expand(core)
    targets = []
    walk = lambda do |node|
      if node.is_a?(Ceradoc::CoreModel::CrossReferenceElement)
        targets << node.target
      elsif node.is_a?(Ceradoc::CoreModel::StructuralElement) ||
            node.is_a?(Ceradoc::CoreModel::ChildrenContent) ||
            node.is_a?(Ceradoc::CoreModel::Term)
        Array(node.children).each(&walk)
        Array(node.items).each(&walk) if
          node.is_a?(Ceradoc::CoreModel::ListBlock)
      elsif node.is_a?(Ceradoc::CoreModel::ListBlock)
        node.items.each { |item| walk.call(item) }
      elsif node.is_a?(Ceradoc::CoreModel::Table)
        node.rows.each do |row|
          row.cells.each { |cell| walk.call(cell) }
        end
      end
    end
    walk.call(core)
    expect(targets).to eq(%w[section-EAPK_1 section-EAPK_1])
  end

  context "with a model anchor inventory" do
    before do
      document.attributes["lutaml_model_anchors"] = {
        "EAID_known" => "Known",
        "EAID_attr" => nil,
      }
      document.attributes["lutaml_model_anchorable"] = ["EAID_known"]
    end

    it "keeps declared model links and degrades never-defined ids" do
      core = Ceradoc::AsciiDoc.parse_to_core(<<~ADOC)
        = Doc

        [[section-EAID_rendered]]
        == Rendered

        See <<section-EAID_known,Known>>, <<section-EAID_attr,CharacterString>> and <<section-EAID_rendered,Rendered>>.
      ADOC
      expander.expand(core)

      targets = []
      texts = []
      walk = lambda do |node|
        if node.is_a?(Ceradoc::CoreModel::CrossReferenceElement)
          targets << node.target
        elsif node.is_a?(Ceradoc::CoreModel::TextContent)
          texts << node.text
        elsif node.is_a?(Ceradoc::CoreModel::StructuralElement) ||
              node.is_a?(Ceradoc::CoreModel::ChildrenContent) ||
              node.is_a?(Ceradoc::CoreModel::Term)
          Array(node.children).each(&walk)
        end
      end
      walk.call(core)

      expect(targets).to eq(%w[section-EAID_known section-EAID_rendered])
      expect(texts.join).to include("CharacterString")
    end

    it "degrades the same references in source text, sparing literals" do
      source = <<~ADOC
        [[section-EAID_rendered]]
        == Rendered

        See <<section-EAID_known,Known>>, <<section-EAID_attr,CharacterString>>
        and <<section-EAID_rendered,Rendered>>, \\<<section-EAID_attr,Literal>>.

        [source]
        ----
        <<section-EAID_attr,Code>>
        ----
      ADOC
      expanded = expander.expand_source(source)

      expect(expanded).to include("<<section-EAID_known,Known>>")
      expect(expanded).to include("<<section-EAID_rendered,Rendered>>")
      expect(expanded).not_to include("<<section-EAID_attr,CharacterString>>")
      expect(expanded).to include("CharacterString")
      expect(expanded).to include("\\<<section-EAID_attr,Literal>>")
      expect(expanded).to include("<<section-EAID_attr,Code>>")
    end
  end
end
