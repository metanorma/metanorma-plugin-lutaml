# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "metanorma/plugin/lutaml/xml_data_loader"

RSpec.describe Metanorma::Plugin::Lutaml::XmlDataValueCheck do
  let(:loader) { Metanorma::Plugin::Lutaml::XmlDataLoader.new }
  let(:error) { Metanorma::Plugin::Lutaml::XmlDataLoader::Error }

  def load_value(type, text)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "main.xsd"), schema(type))
      File.write(File.join(dir, "data.xml"),
                 %(<a:Root xmlns:a="urn:a"><a:v>#{text}</a:v></a:Root>))
      loader.load(File.join(dir, "main.xsd"), File.join(dir, "data.xml"))
        .fetch("Root").v
    end
  end

  def schema(type)
    <<~XSD
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"
        targetNamespace="urn:a" elementFormDefault="qualified">
        <xs:element name="Root"><xs:complexType><xs:sequence>
          <xs:element name="v" type="#{type}"/>
        </xs:sequence></xs:complexType></xs:element>
      </xs:schema>
    XSD
  end

  describe "text split by comments, instructions and CDATA" do
    {
      "a comment before the text" => ["<!--c-->text", "text"],
      "a comment inside the text" => ["keep<!--x-->this", "keepthis"],
      "a processing instruction" => ["a<?pi x?>b", "ab"],
      "CDATA between text" => ["a<![CDATA[b]]>c", "abc"],
      "CDATA holding markup" => ["x<![CDATA[<y>]]>z", "x<y>z"],
      "CDATA alone" => ["<![CDATA[only]]>", "only"],
    }.each do |name, (source, expected)|
      it "binds #{name} as one value" do
        expect(load_value("xs:string", source)).to eq(expected)
      end
    end

    it "binds an integer split by a comment" do
      expect(load_value("xs:integer", "1<!--x-->2")).to eq(12)
    end
  end

  describe "values the type layer misreads" do
    {
      "an octal-looking integer" => ["xs:integer", "0100"],
      "a larger octal-looking integer" => ["xs:int", "0777"],
      "an integer beyond float precision" =>
        ["xs:integer", "123456789012345678901234567890"],
      "an infinite float" => ["xs:float", "INF"],
      "a negative infinite double" => ["xs:double", "-INF"],
      "a float that is not a number" => ["xs:float", "NaN"],
      "a date in the calendar reform gap" => ["xs:date", "1582-10-10"],
      "a dateTime in the calendar reform gap" =>
        ["xs:dateTime", "1582-10-10T00:00:00Z"],
      "a time of day" => ["xs:time", "13:20:00"],
      "a time of day with a zone" => ["xs:time", "13:20:00Z"],
    }.each do |name, (type, text)|
      it "raises for #{name}, naming the element and value" do
        expect { load_value(type, text) }
          .to raise_error(error, /Element v value "#{Regexp.escape(text)}"/)
      end
    end
  end

  describe "values that bind exactly" do
    {
      "-010" => ["xs:integer", "-010", -10],
      "08" => ["xs:integer", "08", 8],
      "01" => ["xs:integer", "01", 1],
      "a plus sign" => ["xs:int", "+7", 7],
      "zero" => ["xs:integer", "0", 0],
      "an integer beyond 2**53 that floats keep" =>
        ["xs:long", "9007199254740993", 9_007_199_254_740_993],
      "a double in exponent form" => ["xs:double", "0.125e2", 12.5],
      "a decimal" => ["xs:decimal", "12.50", BigDecimal("12.5")],
      "a float" => ["xs:float", "1.5", 1.5],
      "a boolean" => ["xs:boolean", "1", true],
    }.each do |name, (type, text, expected)|
      it "keeps #{name}" do
        expect(load_value(type, text)).to eq(expected)
      end
    end

    it "keeps a normal date" do
      expect(load_value("xs:date", "2024-02-29").iso8601).to eq("2024-02-29")
    end

    it "keeps a dateTime without a zone" do
      expect(load_value("xs:dateTime", "2024-02-29T10:20:30").strftime("%F %T"))
        .to eq("2024-02-29 10:20:30")
    end

    it "keeps a dateTime with a zone" do
      value = load_value("xs:dateTime", "2024-02-29T10:20:30+02:00")
      expect(value.to_time).to eq(Time.utc(2024, 2, 29, 8, 20, 30))
    end
  end

  describe "numeric lexical forms" do
    def check_value(type, text, value)
      check = described_class.new(Moxml.parse(%(<Root><v>#{text}</v></Root>)))
      model = Class.new(Lutaml::Model::Serializable) do
        attribute :v, type
      end.new(v: value)
      check.check(model)
    end

    [
      [:integer, "7", 7],
      [:integer, "+7", 7],
      [:integer, "-010", -10],
      [:integer, "7.", 7],
      [:integer, "1e3", 1000],
      [:float, "0.125e2", 12.5],
      [:float, "1.5E-2", 0.015],
    ].each do |type, text, value|
      it "pairs #{text.inspect} with the value it denotes" do
        expect { check_value(type, text, value) }.not_to raise_error
      end
    end

    long_run = "#{'9' * 50_000}x"
    rejected = ["1_0", "0x1F", "NaN", "Infinity", "1.2.3", "7e", "7e+", "7..5",
                long_run]
    rejected.each do |text|
      name = text.equal?(long_run) ? "a long digit run" : text.inspect
      it "reports a value bound from #{name}" do
        expect { check_value(:integer, text, 1) }
          .to raise_error(error, /which is not the same value/)
        expect { check_value(:float, text, 1.0) }
          .to raise_error(error, /which is not the same value/)
      end
    end
  end

  describe "schema defaults and unbound values" do
    def load_root(members, attributes, body, root_attributes = "")
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "main.xsd"), <<~XSD)
          <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"
            targetNamespace="urn:a" elementFormDefault="qualified">
            <xs:element name="Root"><xs:complexType>
              <xs:sequence>#{members}</xs:sequence>#{attributes}
            </xs:complexType></xs:element>
          </xs:schema>
        XSD
        File.write(File.join(dir, "data.xml"),
                   %(<a:Root xmlns:a="urn:a"#{root_attributes}>#{body}</a:Root>))
        loader.load(File.join(dir, "main.xsd"), File.join(dir, "data.xml"))
          .fetch("Root")
      end
    end

    let(:text) { %(<xs:element name="v" type="xs:string"/>) }

    it "keeps an absent attribute's schema default" do
      attribute = %(<xs:attribute name="k" type="xs:integer" default="7"/>)
      expect(load_root(text, attribute, "<a:v>1</a:v>").k).to eq(7)
    end

    it "keeps an absent element's schema default out of the comparison" do
      members = %(<xs:element name="w" type="xs:string" minOccurs="0"
        default="D"/>#{text})
      expect(load_root(members, "", "<a:v>1</a:v>").v).to eq("1")
    end

    it "refuses an empty element that should take its default" do
      members = %(<xs:element name="v" type="xs:string" default="D"/>)
      expect { load_root(members, "", "<a:v/>") }
        .to raise_error(error, /does not receive its schema default/)
    end

    [" true ", " false "].each do |literal|
      it "refuses #{literal.inspect}, which would stay a truthy string" do
        expect { load_value("xs:boolean", literal) }
          .to raise_error(error, /does not bind as a boolean/)
      end
    end

    it "reports a source whose name has no bound value at all" do
      check = described_class.new(
        Moxml.parse(%(<Root><v>1</v><lost>2</lost></Root>)),
      )
      model = Class.new(Lutaml::Model::Serializable) do
        attribute :v, :string
      end.new(v: "1")
      expect { check.check(model) }
        .to raise_error(error, /lost.*was not bound/)
    end

    # Times the pairing alone: a compile+parse+hydrate of 8,000 members
    # costs ~2 s of loader overhead on any machine, so including it turned
    # this bound into a machine-speed test. A quadratic pairing would need
    # tens of seconds here, leaving an order of magnitude of headroom for
    # slower runners.
    it "pairs many repeated values in near linear time" do
      values = Array.new(8_000) { |i| "value#{i}" }
      check = described_class.new(
        Moxml.parse("<Root>#{values.map { |v| "<v>#{v}</v>" }.join}</Root>"),
      )
      model = Class.new(Lutaml::Model::Serializable) do
        attribute :v, :string, collection: true
      end.new(v: values)

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      check.check(model)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
        .to be < 2
    end
  end
end
