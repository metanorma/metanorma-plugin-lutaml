require "spec_helper"

# metanorma compiles documents in Ractor workers, where neither a module
# instance variable nor an unshareable constant can be read. The
# environment every plugin render parses with is therefore built and
# sealed once in the main Ractor; these examples run real renders in a
# worker against it.
RSpec.describe Metanorma::Plugin::Lutaml::LiquidEnvironment do
  let(:environment) { described_class.environment }

  it "publishes one shareable environment" do
    expect(environment).to be_a(Liquid::Environment)
    expect(Ractor.shareable?(environment)).to be(true)
  end

  it "carries the plugin's tag and filters" do
    expect(environment.tags["keyiterator"])
      .to be(Metanorma::Plugin::Lutaml::Liquid::CustomBlocks::KeyIterator)
    expect(environment.filter_method_names)
      .to include("lutaml_join_index", "replace_regex", "values")
  end

  it "seals the strainer template's filter methods" do
    strainer_template = environment.instance_variable_get(:@strainer_template)
    filter_methods = strainer_template.instance_variable_get(:@filter_methods)
    expect(Ractor.shareable?(filter_methods)).to be(true)
    expect(filter_methods).to include("replace_regex")
  end

  it "returns the same environment on every call" do
    expect(described_class.environment).to equal(environment)
  end

  describe "in a worker Ractor" do
    next unless RactorSpecHelper.ractor_examples?

    # A full Liquid parse in a worker needs Liquid's own globals sealed,
    # which belongs to the core RactorSeal; the helper stands in for it.
    it "renders a template a worker parses through it" do
      rendered = RactorSpecHelper.with_shareable_liquid_default do
        RactorSpecHelper.in_worker(environment) do |port, env|
          RactorSpecHelper.report(port) do
            template = Liquid::Template.parse(
              "hello {{ person | upcase }}", environment: env
            )
            template.render({ "person" => "worker" })
          end
        end
      end
      expect(rendered).to eq("hello WORKER")
    end

    it "gives a worker the environment the main Ractor sealed" do
      shared = RactorSpecHelper.in_worker(described_class) do |port, klass|
        RactorSpecHelper.report(port) { klass.environment }
      end
      expect(shared).to equal(environment)
    end
  end
end
