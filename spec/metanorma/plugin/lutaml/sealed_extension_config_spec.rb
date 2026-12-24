require "spec_helper"

# Asciidoctor's registry activates a processor through
# Processor#initialize, which merges +self.class.config+ - the class
# instance variable each +use_dsl+ declaration writes, and the one an
# unset preprocessor would write on first read. metanorma compiles
# documents in Ractor workers, where that read and that write both
# raise Ractor::IsolationError, so the configuration is sealed as
# shareable read-only content where the class body ran.
RSpec.describe Metanorma::Plugin::Lutaml::SealedExtensionConfig do
  let(:processor_class) do
    Metanorma::Plugin::Lutaml::LutamlFigureInlineMacro
  end

  # Every Asciidoctor processor the plugin defines, with the name its
  # configuration declares (nil for the preprocessors that use no DSL).
  let(:processor_names) do
    {
      BasePreprocessor: nil,
      BaseStructuredTextPreprocessor: nil,
      Data2TextPreprocessor: nil,
      Json2TextPreprocessor: nil,
      LutamlDataPreprocessor: nil,
      LutamlDiagramBlock: :lutaml_diagram,
      LutamlDiagramBlockMacro: :lutaml_diagram,
      LutamlEaDiagramBlockMacro: :lutaml_ea_diagram,
      LutamlEaUmlPreprocessor: nil,
      LutamlEaXmiPreprocessor: nil,
      LutamlEnumTableBlockMacro: :lutaml_enum_table,
      LutamlFigureInlineMacro: :lutaml_figure,
      LutamlGmlDictionaryBlock: :lutaml_gml_dictionary,
      LutamlGmlDictionaryBlockMacro: :lutaml_gml_dictionary,
      LutamlJsonschemaPreprocessor: nil,
      LutamlKlassTableBlockMacro: :lutaml_klass_table,
      LutamlPreprocessor: nil,
      LutamlTableInlineMacro: :lutaml_table,
      LutamlUmlDatamodelDescriptionPreprocessor: nil,
      LutamlXmiUmlPreprocessor: nil,
      LutamlXsdPreprocessor: nil,
      XmiModelReference: :lutaml_model_reference,
      XmiPartialLoadPreprocessor: nil,
      Yaml2TextPreprocessor: nil,
    }.freeze
  end

  describe ".seal!" do
    it "returns the configuration it sealed" do
      expect(described_class.seal!(processor_class))
        .to be(processor_class.config)
    end

    it "is idempotent" do
      sealed = described_class.seal!(processor_class)
      expect(described_class.seal!(processor_class)).to equal(sealed)
    end

    it "keeps every declared configuration readable" do
      processor_names.each do |name, declared|
        processor = Metanorma::Plugin::Lutaml.const_get(name)
        expect(processor.config[:name]).to eq(declared)
      end
    end
  end

  # What a worker Ractor does when asciidoctor activates the registry:
  # instantiate the processor, which reads the sealed configuration.
  describe "in a worker Ractor" do
    next unless RactorSpecHelper.ractor_examples?

    it "instantiates every processor and reads its configuration" do
      configured = RactorSpecHelper.in_worker(processor_names) do |port, names|
        RactorSpecHelper.report(port) do
          names.map do |name, declared|
            klass = Metanorma::Plugin::Lutaml.const_get(name)
            processor = klass.new
            [processor.config[:name], declared,
             Ractor.shareable?(klass.config)]
          end
        end
      end
      expect(configured.map(&:last)).to all be(true)
      expect(configured.map(&:first)).to eq(configured.map { |c| c[1] })
    end

    it "keeps each instance's configuration its own" do
      names = RactorSpecHelper.in_worker do |port|
        RactorSpecHelper.report(port) do
          klass = Metanorma::Plugin::Lutaml::LutamlFigureInlineMacro
          processor = klass.new
          processor.config[:name] = :changed
          other = klass.new
          [processor.config[:name], other.config[:name]]
        end
      end
      expect(names).to eq(%i[changed lutaml_figure])
    end
  end
end
