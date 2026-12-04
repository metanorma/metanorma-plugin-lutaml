# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe Metanorma::Plugin::Lutaml::TemplateI18n do
  describe ".available_languages" do
    it "ships English and Chinese bundled locales" do
      expect(described_class.available_languages).to include("en", "zh")
    end
  end

  describe ".labels_for" do
    it "defaults to English labels" do
      labels = described_class.labels_for
      expect(labels["name"]).to eq("Name")
      expect(labels["definition"]).to eq("Definition")
      expect(labels["stereotype"]).to eq("Stereotype")
      expect(labels["metadata_of"]).to eq("Metadata of %name% %stereotype%")
    end

    it "loads Chinese labels when language is zh" do
      labels = described_class.labels_for(language: "zh")
      expect(labels["name"]).to eq("名称")
      expect(labels["definition"]).to eq("定义")
      expect(labels["stereotype"]).to eq("构造型")
      expect(labels["subclass_of"]).to eq("是谁的子类")
      expect(labels["metadata_of"]).to eq("%name% %stereotype%的元数据")
    end

    it "falls back from regional subtags like zh-CN and zh_Hans to zh" do
      expect(described_class.labels_for(language: "zh-CN")["name"]).to eq("名称")
      expect(described_class.labels_for(language: "zh_Hans")["definition"])
        .to eq("定义")
    end

    it "falls back to English for unknown languages" do
      labels = described_class.labels_for(language: "zz")
      expect(labels["name"]).to eq("Name")
    end

    it "reads the document :language: attribute by default" do
      doc = Asciidoctor::Document.new([], attributes: { "language" => "zh" })
      expect(described_class.labels_for(document: doc)["name"]).to eq("名称")
    end

    it "prefers explicit language over the document :language: attribute" do
      doc = Asciidoctor::Document.new([], attributes: { "language" => "zh" })
      expect(described_class.labels_for(document: doc, language: "en")["name"])
        .to eq("Name")
    end

    it "merges custom i18n_file overrides on top of the resolved locale" do
      Dir.mktmpdir do |dir|
        override = File.join(dir, "custom.yml")
        File.write(override, "name: 实体名称\nstereotype: 刻板印象\n")
        labels = described_class.labels_for(
          language: "zh",
          i18n_file: override,
        )
        expect(labels["name"]).to eq("实体名称")
        expect(labels["stereotype"]).to eq("刻板印象")
        expect(labels["definition"]).to eq("定义")
      end
    end
  end

  describe "document language capture" do
    let(:regexp) do
      Metanorma::Plugin::Lutaml::LutamlEaXmiBase::LANGUAGE_ATTR_REGEXP
    end

    it "captures the language of a padded attribute line" do
      expect(":language:   zh  ".match(regexp)[1].strip).to eq("zh")
    end

    it "ignores attribute lines other than :language:" do
      expect(":language!:".match(regexp)).to be_nil
      expect(":lutaml-xmi-index: a;b".match(regexp)).to be_nil
      expect("//:language: zh".match(regexp)).to be_nil
    end
  end

  describe "end-to-end template localization" do
    let(:sample_xmi) { fixtures_path("large_test.xmi") }
    let(:union_xmi) { fixtures_path("parentless_union.xmi") }

    def convert(body, extra_headers = "")
      input = <<~ADOC
        = Document title
        Author
        :docfile: test.adoc
        :nodoc:
        :novalid:
        :no-isobib:
        #{extra_headers}

        #{body}
      ADOC
      metanorma_convert(input)
    end

    it "renders lutaml_ea_xmi in English by default and Chinese for zh" do
      Dir.mktmpdir do |dir|
        cfg = File.join(dir, "config.yml")
        File.write(cfg, "packages:\n  - Another\n")
        body = <<~ADOC
          [lutaml_ea_xmi,#{sample_xmi},#{cfg}]
          --
          --
        ADOC

        english = convert(body)
        expect(english).to include(">Name<", ">Definition<", ">Stereotype<")
        expect(english).not_to include("名称", "构造型")

        chinese = convert(body, ":language: zh")
        expect(chinese).to include(">名称<", ">定义<", ">构造型<")
      end
    end

    it "renders data_dictionary in Chinese when YAML sets language: zh" do
      Dir.mktmpdir do |dir|
        cfg = File.join(dir, "config.yml")
        File.write(
          cfg,
          "packages:\n  - Another\nrender_style: data_dictionary\n" \
          "language: zh\n",
        )

        output = convert(<<~ADOC)
          [lutaml_uml_datamodel_description,#{sample_xmi},#{cfg}]
          --
          --
        ADOC

        expect(output).to include("的元数据", "描述:", "父包:", "构造型:")
      end
    end

    it "renders entity_list style in Chinese when :language: zh is set" do
      Dir.mktmpdir do |dir|
        cfg = File.join(dir, "config.yml")
        File.write(cfg, "packages:\n  - Another\nrender_style: entity_list\n")

        output = convert(<<~ADOC, ":language: zh")
          [lutaml_uml_datamodel_description,#{sample_xmi},#{cfg}]
          --
          --
        ADOC

        expect(output).to include("中定义的类")
      end
    end

    it "renders lutaml_klass_table with language and i18n_file attributes" do
      Dir.mktmpdir do |dir|
        override = File.join(dir, "labels.yml")
        File.write(override, "upper_type: 自定义父类型\n")

        output = convert(<<~ADOC)
          lutaml_klass_table::#{union_xmi}[name="SampleUnion",language="zh",i18n_file="#{override}"]
        ADOC

        expect(output).to include("类型定义", "自定义父类型", "构造型", "自定义属性")
      end
    end
  end
end
