require "spec_helper"

RSpec.describe Metanorma::Plugin::Lutaml::Utils do
  describe ".render_liquid_string" do
    subject(:call) do
      described_class
        .render_liquid_string(template_string: template_string,
                              contexts: contexts,
                              document: Asciidoctor::Document.new)
    end

    context "when `interpolate` filter used" do
      let(:template_string) do
        "{{ context.name }}, {{ context.variable | interpolate }}"
      end
      let(:context_name) { "context" }
      let(:contexts) do
        {
          context_name => {
            "name" => "Test",
            "variable" => "Hi, my name is {{ context.name }}",
          },
        }
      end

      it "renders interpolated string" do
        expect(call).to eq(["Test, Hi, my name is Test", []])
      end
    end

    context "when the document carries a docfile (metanorma#627)" do
      let(:document) do
        doc = Asciidoctor::Document.new
        doc.attributes["docfile"] = "/repo/documents/iso/document.adoc"
        doc
      end

      let(:call) do
        described_class
          .render_liquid_string(template_string: template_string,
                                contexts: contexts,
                                document: document)
      end

      context "when the template reads docfile_directory" do
        let(:template_string) { "{{ docfile_directory }}" }
        let(:contexts) { {} }

        it "exposes the docfile's directory" do
          expect(call.first).to eq("/repo/documents/iso")
        end
      end

      context "when the template overrides docfile_directory" do
        let(:template_string) do
          "{% assign docfile_directory = 'mine' %}{{ docfile_directory }}"
        end
        let(:contexts) { {} }

        it "lets the template's own assignment win" do
          expect(call.first).to eq("mine")
        end
      end
    end
  end

  # metanorma compiles documents in Ractor workers, where a module
  # instance variable can be neither read nor written: the Liquid
  # environment the render path parses with is sealed in the main
  # Ractor, and the render-error signatures are per-Ractor state.
  #
  # A full Asciidoctor::Document cannot be built in a worker yet
  # (asciidoctor 2.0.26 keeps its converter registry in a class variable
  # and its extension groups in unshareable blocks), so the document
  # stands in with the two things this path reads from it - its
  # attributes and its path resolver.
  describe ".render_liquid_string in a worker Ractor" do
    next unless RactorSpecHelper.ractor_examples?

    let(:docfile) { fixtures_path("external_data/doc.adoc") }

    def render_in_worker(template, contexts)
      RactorSpecHelper.with_shareable_liquid_default do
        RactorSpecHelper.in_worker(
          described_class, docfile, template, contexts
        ) do |port, klass, file, tpl, ctx|
          RactorSpecHelper.report(port) do
            klass.render_liquid_string(
              contexts: ctx,
              document: RactorSpecHelper.document(file),
              template_string: tpl,
            )
          end
        end
      end
    end

    it "renders the template" do
      rendered, errors = render_in_worker(
        "{{ ctx.name }} noodles", { "ctx" => { "name" => "9mm" } }
      )
      expect(errors).to be_empty
      expect(rendered).to eq("9mm noodles")
    end

    it "renders through one of the plugin's own filters" do
      rendered, errors = render_in_worker(
        '{{ ctx.name | replace_regex: "spag", "9mm" }}',
        { "ctx" => { "name" => "spaghetti" } },
      )
      expect(errors).to be_empty
      expect(rendered).to eq("9mmhetti")
    end

    it "keeps the compiled template in the worker's own cache" do
      main_size = Metanorma::Plugin::Lutaml::LiquidTemplateCache.size
      worker_size = RactorSpecHelper.with_shareable_liquid_default do
        RactorSpecHelper.in_worker(
          described_class, docfile
        ) do |port, klass, file|
          RactorSpecHelper.report(port) do
            klass.render_liquid_string(
              contexts: {},
              document: RactorSpecHelper.document(file),
              template_string: "worker-only {{ yes }}",
            )
            Metanorma::Plugin::Lutaml::LiquidTemplateCache.size
          end
        end
      end
      expect(worker_size).to eq(1)
      expect(Metanorma::Plugin::Lutaml::LiquidTemplateCache.size)
        .to eq(main_size)
    end
  end

  describe ".notify_render_errors's per-Ractor signatures" do
    next unless RactorSpecHelper.ractor_examples?

    it "keeps what a worker reported out of the main Ractor" do
      worker_seen = RactorSpecHelper.in_worker do |port|
        RactorSpecHelper.report(port) do
          RactorSpecHelper.seen_liquid_errors
            .tap { |seen| seen << "a signature only this worker saw" }
            .size
        end
      end
      expect(worker_seen).to eq(1)
      expect(RactorSpecHelper.seen_liquid_errors).to be_empty
    end
  end
end
