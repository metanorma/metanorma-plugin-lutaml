# frozen_string_literal: true

require "spec_helper"

RSpec.describe Metanorma::Plugin::Lutaml::Liquid::CustomFilters do
  let(:mapping_keys) do
    <<~KEYS
      dateAttribute=>gen|gen:dateAttribute,
      measureAttribute=>gen|gen:measureAttribute,
      bldg|AbstractBuilding|bldgDataQualityAttribute=>uro|uro:DataQualityAttribute,
      bldg|AbstractBuilding|bldgDmAttribute=>uro|uro:DmAttribute,
      frn|CityFurniture|cityFurnitureDetailAttribute=>uro|uro:CityFurnitureDetailAttribute,
    KEYS
  end

  let(:index) { join_index(mapping_keys) }

  let(:frn_three_key) do
    <<~KEY.chomp
      frn::cityFurnitureDetailAttribute::uro:CityFurnitureDetailAttribute
    KEY
  end

  def join_index(source)
    Object.new.extend(Metanorma::Plugin::Lutaml::Liquid::CustomFilters)
      .lutaml_join_index(source)
  end

  def lookup(index, map, key)
    expr = "{%- assign k = '#{key}' -%}{{ ji['#{map}'][k] }}"
    Liquid::Template
      .parse(expr, environment: Metanorma::Plugin::Lutaml::Utils.create_liquid_environment)
      .render("ji" => index)
  end

  it "indexes one-part entries by attribute and target class" do
    expect(lookup(index, "one",
                  "dateAttribute::gen:dateAttribute")).to eq("gen")
    expect(lookup(index, "one",
                  "measureAttribute::gen:measureAttribute")).to eq("gen")
  end

  it "indexes three-part entries by package, attribute and target class" do
    expect(lookup(index, "three", frn_three_key)).to eq("uro")
    expect(lookup(index, "three",
                  "bldg::bldgDataQualityAttribute::uro:DataQualityAttribute"))
      .to eq("uro")
  end

  it "leaves the other form empty when only one form exists" do
    # A missing key renders as the empty string, which the row emission
    # treats as "no mapping — keep the computed default".
    expect(lookup(index, "three",
                  "bldg::dateAttribute::gen:dateAttribute")).to eq("")
    expect(lookup(index, "one", "nope::Nope")).to eq("")
  end

  it "keeps the first occurrence of a duplicated key" do
    duped = mapping_keys.sub("measureAttribute=>gen|gen:measureAttribute",
                             "measureAttribute=>gen|gen:measureAttribute\n" \
                             "measureAttribute=>other|other:MeasureAttribute")
    key = "measureAttribute::gen:measureAttribute"

    expect(join_index(duped)["one"][key]).to eq("gen")
  end

  it "drops malformed entries" do
    malformed = <<~KEYS
      noTargetAttribute,
      two|partKey=>gen|gen:TwoPart,
      validAttribute=>gen|gen:ValidAttribute,
    KEYS
    index = join_index(malformed)

    expect(index["one"]["validAttribute::gen:ValidAttribute"]).to eq("gen")
    expect(index["one"]).not_to have_key("noTargetAttribute")
    expect(index["one"]).not_to have_key("partKey::TwoPart")
  end

  it "renders through the plugin's liquid environment" do
    rendered = Liquid::Template
      .parse("{%- assign ji = mapping_keys_source | lutaml_join_index -%}" \
             "{{ ji['one']['dateAttribute::gen:dateAttribute'] }}",
             environment: Metanorma::Plugin::Lutaml::Utils.create_liquid_environment)
      .render("mapping_keys_source" => mapping_keys)

    expect(rendered).to eq("gen")
  end
end
