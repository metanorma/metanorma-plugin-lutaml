# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "tmpdir"

RSpec.describe Metanorma::Plugin::Lutaml::LiquidTemplateCache do
  let(:resolver) do
    Class.new do
      def system_path(path, base)
        File.expand_path(path, base)
      end
    end.new
  end

  let(:document_class) do
    Class.new do
      attr_reader :attributes, :path_resolver

      def initialize(docfile, path_resolver)
        @attributes = { "docfile" => docfile }
        @path_resolver = path_resolver
      end
    end
  end

  before do
    described_class.clear
  end

  after do
    described_class.clear
  end

  def count_liquid_parses(&)
    count = 0
    trace = TracePoint.new(:call) do |tp|
      next unless tp.defined_class == Liquid::Template &&
        tp.method_id == :parse

      count += 1
    end
    trace.enable(&)
    count
  end

  def create_shared_partial_fixture(root)
    templates_dir = File.join(root, "templates")
    FileUtils.mkdir_p(templates_dir)
    File.write(File.join(templates_dir, "_item.liquid"), "ITEM={{ name }}")
    docs = (1..4).map do |i|
      dir = File.join(root, "documents", "part_#{i}")
      FileUtils.mkdir_p(dir)
      document_class.new(File.join(dir, "document.adoc"), resolver)
    end
    [templates_dir, docs]
  end

  it "compiles a shared template and partial O(1) times across distinct " \
     "document directories (ELF 5007 PERF-1)" do
    Dir.mktmpdir do |root|
      templates_dir, docs = create_shared_partial_fixture(root)
      outputs = []
      parses = count_liquid_parses do
        docs.each_with_index do |doc, idx|
          out, errors = Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
            contexts: { "title" => "Doc#{idx + 1}" }, document: doc,
            template_string: '{% render "item", name: title %}',
            include_path: templates_dir
          )
          expect(errors).to be_empty
          outputs << out
        end
      end

      expect(outputs).to eq(%w[ITEM=Doc1 ITEM=Doc2 ITEM=Doc3 ITEM=Doc4])
      expect(parses).to eq(2)
      expect(described_class.size).to eq(1)
      expect(described_class.partial_size).to eq(1)
    end
  end

  it "isolates {% assign %} state between renders of a cached template" do
    Dir.mktmpdir do |root|
      doc = document_class.new(File.join(root, "doc.adoc"), resolver)
      source = "{% if set_it %}{% assign leaked = 'YES' %}{% endif %}" \
               "VAL=[{{ leaked }}]"

      first, = Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
        contexts: { "set_it" => true },
        document: doc,
        template_string: source,
      )
      second, = Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
        contexts: { "set_it" => false },
        document: doc,
        template_string: source,
      )

      expect(first).to eq("VAL=[YES]")
      expect(second).to eq("VAL=[]")
    end
  end

  it "never collides when different documents resolve the same partial name " \
     "to different files" do
    Dir.mktmpdir do |root|
      dir_a = File.join(root, "doc_a")
      dir_b = File.join(root, "doc_b")
      FileUtils.mkdir_p([dir_a, dir_b])
      File.write(File.join(dir_a, "_banner.liquid"), "FROM_A={{ v }}")
      File.write(File.join(dir_b, "_banner.liquid"), "FROM_B={{ v }}")

      doc_a = document_class.new(File.join(dir_a, "document.adoc"), resolver)
      doc_b = document_class.new(File.join(dir_b, "document.adoc"), resolver)
      source = '{% render "banner", v: v %}'

      out_a, = Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
        contexts: { "v" => "1" }, document: doc_a, template_string: source,
      )
      out_b, = Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
        contexts: { "v" => "2" }, document: doc_b, template_string: source,
      )

      expect(out_a).to eq("FROM_A=1")
      expect(out_b).to eq("FROM_B=2")
    end
  end

  it "invalidates a cached partial when the partial file changes on disk" do
    Dir.mktmpdir do |root|
      partial = File.join(root, "_greet.liquid")
      File.write(partial, "V1={{ name }}")
      doc = document_class.new(File.join(root, "doc.adoc"), resolver)
      source = '{% render "greet", name: name %}'

      first, = Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
        contexts: { "name" => "Step" }, document: doc, template_string: source,
      )
      expect(first).to eq("V1=Step")

      File.write(partial, "V2_UPDATED={{ name }}")
      future = Time.now + 2
      File.utime(future, future, partial)

      second, = Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
        contexts: { "name" => "Step" }, document: doc, template_string: source,
      )
      expect(second).to eq("V2_UPDATED=Step")
    end
  end

  it "survives CacheRegistry.clear_all across document compiles" do
    Dir.mktmpdir do |root|
      doc = document_class.new(File.join(root, "doc.adoc"), resolver)
      Metanorma::Plugin::Lutaml::Utils.render_liquid_string(
        contexts: { "x" => "ok" },
        document: doc,
        template_string: "{{ x }}",
      )
      expect(described_class.size).to eq(1)

      Metanorma::Plugin::Lutaml::CacheRegistry.clear_all
      expect(described_class.size).to eq(1)
    end
  end
end
