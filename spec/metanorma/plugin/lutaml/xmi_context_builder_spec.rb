# frozen_string_literal: true

require "asciidoctor"
require "asciidoctor/extensions"
require "liquid"
require "metanorma/plugin/lutaml/xmi_context_builder"
require "metanorma/plugin/lutaml/xmi_model_reference"
require "metanorma/plugin/lutaml/xmi_package_filter"

RSpec.describe Metanorma::Plugin::Lutaml::XmiContextBuilder do
  def render_override(target, label = "Hidden")
    builder = Object.new.extend(described_class)
    options = Struct.new(:external_classes, :skip_unrecognized_connector)
      .new({ "Hidden" => target }, false)
    package = Struct.new(:name).new("Package")
    contexts = builder.create_default_context_object(
      "context", package, {}, options
    )
    Liquid::Template.parse(
      "<<{{ context.additional_context.external_classes.Hidden }},#{label}>>",
    ).render!(contexts)
  end

  def convert(source)
    registry = Asciidoctor::Extensions.create
    registry.preprocessor do
      process do |document, reader|
        Metanorma::Plugin::Lutaml::XmiModelReference.register(
          document, { "hidden" => "Hidden" }
        )
        reader
      end
    end
    Asciidoctor.convert(source, extension_registry: registry, safe: :safe)
  end

  it "visits each nested package once even with flattened descendants" do
    package_type = Struct.new(:xmi_id, :name, :children, :visits) do
      def packages
        self.visits += 1
        children
      end

      def children_packages
        children.flat_map { |child| [child, *child.children_packages] }
      end
    end
    packages = Array.new(12) do |index|
      package_type.new(index.to_s, "Package #{index}", [], 0)
    end
    packages.each_cons(2) { |parent, child| parent.children << child }
    builder = Object.new.extend(described_class)
    expect(builder.model_packages(packages.first)).to eq(packages)
    expect(packages.map(&:visits)).to eq([1] * packages.size)
  end

  it "preserves an explicit override to an absent internal model anchor" do
    output = convert(render_override("section-hidden"))
    expect(output).to include('href="#section-hidden">Hidden</a>')
  end

  it "preserves internal anchors containing dots" do
    output = convert(render_override("glossary.hidden"))
    expect(output).to include('href="#glossary.hidden">Hidden</a>')
  end

  it "preserves labels containing equals signs and square brackets" do
    output = convert(render_override("glossary-hidden", "Mode = Hidden [x]"))
    expect(output).to include(
      'href="#glossary-hidden">Mode = Hidden [x]</a>',
    )
  end

  it "preserves references to another document's fragment" do
    output = convert(render_override("other.adoc#hidden"))
    expect(output).to include('href="other.html#hidden">Hidden</a>')
  end

  it "preserves natural references to a section title" do
    output = convert(<<~ADOC)
      #{render_override('Human title')}

      == Human title

      Text.
    ADOC
    expect(output).to include('href="#_human_title">Hidden</a>')
  end

  it "preserves natural section-title references starting with section-" do
    output = convert(<<~ADOC)
      #{render_override('section-Reference types')}

      == section-Reference types

      Text.
    ADOC
    expect(output).to include('href="#_section_reference_types">Hidden</a>')
  end

  it "keeps overrides local to each macro's Liquid context" do
    source = [render_override("section-first"),
              render_override("section-second")].join("\n\n")
    output = convert(source)
    expect(output).to include('href="#section-first">Hidden</a>')
    expect(output).to include('href="#section-second">Hidden</a>')
  end

  it "preserves disabled and non-string mapping values" do
    original = { "Disabled" => nil, "Off" => false, "Numeric" => 123 }
    actual = Object.new.extend(described_class)
      .external_model_targets(original)
    expect(actual).to eq(original)
  end

  it "does not mutate the caller's external mapping" do
    original = { "Hidden" => "section-hidden" }
    Object.new.extend(described_class).external_model_targets(original)
    expect(original).to eq("Hidden" => "section-hidden")
  end

  it "leaves literal and escaped examples unchanged with overrides" do
    source = <<~'ADOC'
      \<<section-hidden,Hidden>>

      ----
      <<section-hidden,Hidden>>
      ----
    ADOC
    output = convert("#{render_override('section-hidden')}\n\n#{source}")
    expect(output.scan("&lt;&lt;section-hidden,Hidden&gt;&gt;").length).to eq(2)
    expect(output).to include('href="#section-hidden">Hidden</a>')
  end

  describe "dictionary scope at a configured model root" do
    let(:entity) do
      Struct.new(:name, :xmi_id)
    end

    let(:package_type) do
      Struct.new(:name, :xmi_id, :packages, :classes, :enums, :data_types,
                 :diagrams) do
        def children_packages
          packages.flat_map { |child| [child, *child.children_packages] }
        end
      end
    end

    def tree_package(name, xmi_id, children: [], classes: [], diagrams: [])
      package_type.new(name, xmi_id, children, classes, [], [], diagrams)
    end

    # The .qea database holds the whole harmonized model under its Model
    # root: Model -> CityGML -> Core, plus sibling package ISO with its
    # own classes. The document scope is CityGML (package_root_level 2).
    let(:core) do
      tree_package("Core", "EAID_core",
                   classes: [entity.new("Thing", "EAID_thing")],
                   diagrams: [entity.new("CoreDiagram", "EAID_diag")])
    end
    let(:citygml) { tree_package("CityGML", "EAID_cg", children: [core]) }
    let(:iso) do
      tree_package("ISO", "EAID_iso",
                   classes: [entity.new("Outside", "EAID_outside")])
    end
    let(:model) { tree_package("Model", "EAID_model",
                              children: [citygml, iso]) }
    let(:document_drop) do
      Struct.new(:packages) do
        def to_liquid
          self
        end
      end.new([model])
    end
    let(:builder) do
      Object.new.extend(described_class)
        .extend(Metanorma::Plugin::Lutaml::XmiPackageFilter)
    end
    let(:asdoc) { Struct.new(:attributes).new({}) }

    it "builds the entity dictionary from the configured model root only" do
      options = Struct.new(:package_root_level).new(2)
      builder.fill_in_entities_refs_attributes(asdoc, document_drop, options)

      dictionary = asdoc.attributes["lutaml_entity_id"]
      expect(dictionary).to include("class:Core:Thing" => "EAID_thing")
      expect(dictionary).not_to include("class:ISO:Outside")
    end

    it "keeps the document's own top level when no root level is set" do
      builder.fill_in_entities_refs_attributes(
        asdoc, document_drop, Struct.new(:package_root_level).new(nil)
      )

      dictionary = asdoc.attributes["lutaml_entity_id"]
      expect(dictionary).to include("class:Core:Thing" => "EAID_thing")
      expect(dictionary).to include("class:ISO:Outside" => "EAID_outside")
    end

    it "builds the diagram dictionary from the configured model root only" do
      options = Struct.new(:package_root_level).new(2)
      builder.fill_in_diagrams_attributes(asdoc, document_drop, options)

      expect(asdoc.attributes["lutaml_figure_id"])
        .to eq("Core:CoreDiagram" => "EAID_diag")
    end
  end
end
