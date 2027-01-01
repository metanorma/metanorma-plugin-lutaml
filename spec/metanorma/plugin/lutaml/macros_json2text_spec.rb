require "spec_helper"
require_relative "../../../../lib/metanorma/plugin/lutaml/json2_text_preprocessor"

RSpec.describe Metanorma::Plugin::Lutaml::Model::Json2TextPreprocessor do
  it_behaves_like "structured data 2 text preprocessor" do
    let(:extension) { "json" }

    def transform_to_type(data)
      data.to_json
    end
  end
end
