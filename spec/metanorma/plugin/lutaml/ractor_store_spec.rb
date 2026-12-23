# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

# Reports a worker Ractor's outcome to its port: [:ok, value] or
# [:error, class, message].
module RactorSpecHelper
  def self.report(port)
    port.send([:ok, yield])
  rescue Exception => e # rubocop:disable Lint/RescueException
    port.send([:error, e.class.name, e.message])
  end
end

RSpec.describe Metanorma::Plugin::Lutaml::RactorStore do
  # Conformance examples for non-main Ractors (metanorma compiles
  # documents in Ractor workers): every plugin cache and registry must be
  # usable from a worker without touching a module instance variable or a
  # mutable constant. The examples avoid parsing Liquid, Express and XMI
  # graphs, whose Ractor behavior belongs to those libraries; they pin
  # the plugin's own storage.

  describe ".fetch" do
    it "builds the value once" do
      built = described_class.fetch(:ractor_store_spec_once) { :built }
      expect(described_class.fetch(:ractor_store_spec_once) { :rebuilt })
        .to be(built)
    end
  end

  describe ".reset!" do
    it "drops the value in this Ractor" do
      described_class.fetch(:ractor_store_spec_reset) { :kept }
      described_class.reset!(:ractor_store_spec_reset)
      expect(described_class.fetch(:ractor_store_spec_reset) { :rebuilt })
        .to eq(:rebuilt)
    end
  end

  # The Ractor worker path of metanorma targets Ruby 4.
  next unless defined?(Ractor) &&
    Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("4.0")

  def worker_result(port)
    result = port.receive
    unless result.first == :ok
      raise "worker failed: #{result[1]}: #{result[2]}"
    end

    result[1]
  end

  def write_provider_file(lib, name)
    dir = File.join(
      lib, Metanorma::Plugin::Lutaml::DataProviders::DISCOVERY_PATH
    )
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "#{name}.rb"), <<~RUBY)
      Metanorma::Plugin::Lutaml::DataProviders.register(#{name.inspect}) do
        Class.new do
          def lutaml_data_queries
            %i[answer]
          end

          def answer
            42
          end
        end.new
      end
    RUBY
  end

  it "keeps the compiled-template store per Ractor" do
    cache = Metanorma::Plugin::Lutaml::LiquidTemplateCache
    main_size = cache.size
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        templates = Metanorma::Plugin::Lutaml::LiquidTemplateCache
        templates.fetch_or_store("worker-only-source", owner: "spec") { :w }
        templates.size
      end
    end
    expect(worker_result(port)).to eq(1)
    expect(cache.size).to eq(main_size)
  end

  it "keeps the Express repository store per Ractor" do
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        cache = Metanorma::Plugin::Lutaml::ExpressRepositoryCache
        cache.fetch_or_store(%i[worker_key]) { :worker_repository }
        [cache.fetch(%i[worker_key]), cache.size]
      end
    end
    expect(worker_result(port)).to eq([:worker_repository, 1])
    expect(Metanorma::Plugin::Lutaml::ExpressRepositoryCache.size).to eq(0)
  end

  it "resolves the bundled labels in a worker" do
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        Metanorma::Plugin::Lutaml::TemplateI18n.labels_for(language: "en")
      end
    end
    labels = worker_result(port)
    expect(labels).not_to be_empty
    expect(labels.values).to all(be_a(String))
  end

  it "registers and queries a data provider in a worker" do
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        providers = Metanorma::Plugin::Lutaml::DataProviders
        providers.register("ractor_worker_spec") do
          Class.new do
            def lutaml_data_queries
              %i[greeting]
            end

            def greeting(name:)
              "hello #{name}"
            end
          end.new
        end
        providers.query("ractor_worker_spec", "greeting", "name" => "worker")
      end
    end
    expect(worker_result(port)).to eq("hello worker")
    expect do
      Metanorma::Plugin::Lutaml::DataProviders.fetch("ractor_worker_spec")
    end.to raise_error(Metanorma::Plugin::Lutaml::DataProviders::Error,
                       /no LutaML data provider/)
  end

  it "loads a published provider file in a worker" do
    name = "ractor_file_spec"
    Dir.mktmpdir("provider-lib") do |lib|
      write_provider_file(lib, name)
      $LOAD_PATH.unshift(lib)
      begin
        Metanorma::Plugin::Lutaml::DataProviders.publish_ractor_state!
        port = Ractor::Port.new
        Ractor.new(port) do |p|
          RactorSpecHelper.report(p) do
            Metanorma::Plugin::Lutaml::DataProviders
              .query("ractor_file_spec", "answer")
          end
        end
        expect(worker_result(port)).to eq(42)
      ensure
        $LOAD_PATH.delete(lib)
        Metanorma::Plugin::Lutaml::DataProviders.unregister(name)
      end
    end
  end

  it "keeps the XMI partial-load registry per Ractor" do
    path = "/nowhere/parentless_union.xmi"
    port = Ractor::Port.new
    Ractor.new(port, path) do |p, source|
      RactorSpecHelper.report(p) do
        registry = Metanorma::Plugin::Lutaml::XmiPartialLoadRegistry
        registry.reset!
        engaged = registry.slice?(source)
        registry.reset!
        [engaged, registry.rewrite(source, "Anything")]
      end
    end
    expect(worker_result(port))
      .to eq([false, [path, "Anything", nil]])
    expect(Metanorma::Plugin::Lutaml::XmiPartialLoadRegistry.slice?(path))
      .to be(false)
  end

  it "keeps the staged-copies tracking per Ractor" do
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        Dir.mktmpdir do |dir|
          source = File.join(dir, "figure.png")
          File.write(source, "x")
          destination = File.join(dir, "out", "figure.png")
          copies = Metanorma::Plugin::Lutaml::ExpressRemarkFigures::StagedCopies
          copies.stage(source, destination)
          staged = File.file?(destination)
          copies.remove
          [staged, File.exist?(destination)]
        end
      end
    end
    expect(worker_result(port)).to eq([true, false])
  end

  it "clears this Ractor's caches through the CacheRegistry" do
    registry = Metanorma::Plugin::Lutaml::CacheRegistry
    registry.xsd_cache.store(:main, :entry)
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        Metanorma::Plugin::Lutaml::CacheRegistry.clear_all
        Metanorma::Plugin::Lutaml::CacheRegistry.xsd_cache.size
      end
    end
    expect(worker_result(port)).to eq(0)
    expect(registry.xsd_cache.size).to eq(1)
    registry.clear_all
  end
end
