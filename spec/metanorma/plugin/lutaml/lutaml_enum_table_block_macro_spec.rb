require "spec_helper"

RSpec.describe Metanorma::Plugin::Lutaml::LutamlEnumTableBlockMacro do
  describe "#process" do
    subject(:output) { metanorma_convert(input) }

    # Runs the block with stderr captured; returns [result, stderr].
    def with_stderr
      buffer = StringIO.new
      original = $stderr
      $stderr = buffer
      result = yield
      [result, buffer.string]
    ensure
      $stderr = original
    end

    context "specify xmi file by path" do
      let(:example_file) { fixtures_path("minimal_test.xmi") }

      context "with built-in templates" do
        let(:input) do
          <<~TEXT
            = Document title
            Author
            :nodoc:
            :novalid:
            :no-isobib:
            :imagesdir: spec/assets

            ObligationType

            lutaml_enum_table::#{example_file}[name="ObligationType"]
          TEXT
        end

        it "renders table" do
          expect(output).to have_tag("table") do
            with_tag "th", text: "Enumeration: ObligationType"
            with_tag "td", text: "Stereotypes: «enumeration»"
            with_tag "td", text: "requirement"
            with_tag "td", text: "recommendation"
            with_tag "td", text: "premission"
          end
        end
      end

      context "with a package path" do
        let(:input) do
          <<~TEXT
            = Document title
            Author
            :nodoc:
            :novalid:
            :no-isobib:
            :imagesdir: spec/assets

            lutaml_enum_table::#{example_file}[package="requirement type class diagram",name="ObligationType"]
          TEXT
        end

        it "selects the enumeration in that package" do
          expect(output).to have_tag("table") do
            with_tag "th", text: "Enumeration: ObligationType"
            with_tag "td", text: "requirement"
          end
        end

        it "reports a path that matches no enumeration" do
          wrong = input.sub('package="requirement type class diagram"',
                            'package="nowhere"')

          _, stderr = with_stderr { metanorma_convert(wrong) }

          expect(stderr).to include(
            "Enumeration not found for name: nowhere::ObligationType",
          )
        end
      end

      context "with user-specific template" do
        let(:input) do
          <<~TEXT
            = Document title
            Author
            :nodoc:
            :novalid:
            :no-isobib:
            :imagesdir: spec/assets

            ObligationType

            lutaml_enum_table::#{example_file}[name="ObligationType",template="spec/fixtures/lutaml/liquid_templates/_enum_table.liquid"]
          TEXT
        end

        it "renders table" do
          expect(output).to have_tag("table") do
            with_tag "th", text: "NewClass: ObligationType"
            with_tag "td", text: /Package:/
            with_tag "td", text: "Stereotypes: «enumeration»"
            with_tag "td", text: "requirement"
            with_tag "td", text: "recommendation"
            with_tag "td", text: "premission"
          end
        end
      end

      context "with user-specific template and external_data" do
        let(:input) do
          <<~TEXT
            = Document title
            Author
            :nodoc:
            :novalid:
            :no-isobib:
            :imagesdir: spec/assets

            ObligationType

            lutaml_enum_table::#{example_file}[name="ObligationType",template="spec/fixtures/lutaml/liquid_templates_external_data/_enum_table.liquid",external_data="my_data:spec/fixtures/lutaml/external_data/my_data.yaml;second_data:spec/fixtures/lutaml/external_data/my_second_data.yaml"]
          TEXT
        end

        it "renders table" do
          expect(output).to have_tag("table") do
            with_tag "th", text: "NewClass: ObligationType"
            with_tag "td", text: /Package:/
            with_tag "td", text: "Stereotypes: «enumeration»"
            with_tag "td", text: "requirement"
            with_tag "td", text: "recommendation"
            with_tag "td", text: "premission"
          end

          expect(output).to have_tag("tr") do
            with_tag "td", text: /External Data:\sAdministration-test/
          end
        end
      end
    end
  end
end
