require "spec_helper"

RSpec.describe Metanorma::Plugin::Lutaml::LutamlEaXmiBase do
  %w[
    lutaml_ea_uml
    lutaml_ea_xmi
    lutaml_uml_datamodel_description
    lutaml_xmi_uml
  ].each do |macro|
    it "leaves a commented-out or quoted [#{macro}] alone" do
      input = <<~TEXT
        = Document title
        Author
        :nodoc:
        :novalid:
        :no-isobib:

        //[#{macro},index=undefined-index]
        //--
        //{{ context.name }}
        //--

        Write `[#{macro},index=undefined-index]` to render a model.
      TEXT

      output = metanorma_process(input)

      expect(output).to include("index=undefined-index")
      expect(output).not_to include("context.name")
    end
  end
end
