# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "metanorma/plugin/lutaml/xml_data_loader"

RSpec.describe Metanorma::Plugin::Lutaml::XmlDataSubstitution do
  let(:loader) { Metanorma::Plugin::Lutaml::XmlDataLoader.new }
  let(:xs) { "http://www.w3.org/2001/XMLSchema" }

  def schema_xml(body, extra = "")
    <<~XSD.delete("\n")
      <xs:schema xmlns:xs="#{xs}" xmlns:a="urn:a"#{extra}
        targetNamespace="urn:a" elementFormDefault="qualified">#{body}
      </xs:schema>
    XSD
  end

  def load(body, xml, imported: nil, extra: "")
    Dir.mktmpdir("xml-substitution") do |dir|
      File.write(File.join(dir, "root.xsd"), schema_xml(body, extra))
      File.write(File.join(dir, "data.xml"), xml)
      File.write(File.join(dir, "other.xsd"), imported) if imported
      loader.load(File.join(dir, "root.xsd"), File.join(dir, "data.xml"))
        .fetch("Catalog")
    end
  end

  let(:list) do
    '<xs:complexType name="List"><xs:sequence>' \
      '<xs:element ref="a:head" maxOccurs="unbounded"/>' \
      "</xs:sequence></xs:complexType>" \
      '<xs:element name="Catalog" type="a:List"/>'
  end

  it "binds members substituting an abstract head" do
    body = list +
      '<xs:element abstract="true" name="head" type="xs:string"/>' \
      '<xs:element name="member1" substitutionGroup="a:head">' \
      "<xs:complexType><xs:sequence>" \
      '<xs:element name="label" type="xs:string"/></xs:sequence>' \
      "</xs:complexType></xs:element>" \
      '<xs:element name="member2" substitutionGroup="a:head" ' \
      'type="xs:string"/>'
    model = load(
      body,
      '<a:Catalog xmlns:a="urn:a"><a:member1><a:label>L</a:label>' \
      "</a:member1><a:member2>y</a:member2></a:Catalog>",
    )
    expect(model.member1.label).to eq("L")
    expect(model.member2).to eq("y")
  end

  it "binds the head itself when it is not abstract" do
    body = list +
      '<xs:element name="head" type="xs:string"/>' \
      '<xs:element name="member" substitutionGroup="a:head" ' \
      'type="xs:string"/>'
    model = load(
      body, '<a:Catalog xmlns:a="urn:a"><a:head>h</a:head></a:Catalog>'
    )
    expect(model.head).to eq("h")
  end

  it "binds a member in place of a non-abstract head" do
    body = list +
      '<xs:element name="head" type="xs:string"/>' \
      '<xs:element name="member" substitutionGroup="a:head" ' \
      'type="xs:string"/>'
    model = load(
      body, '<a:Catalog xmlns:a="urn:a"><a:member>m</a:member></a:Catalog>'
    )
    expect(model.member).to eq("m")
  end

  it "binds a member declared in an imported namespace" do
    imported = <<~XSD.delete("\n")
      <xs:schema xmlns:xs="#{xs}" xmlns:a="urn:a"
        targetNamespace="urn:b" elementFormDefault="qualified">
        <xs:element name="member" type="xs:string"
          substitutionGroup="a:head"/>
      </xs:schema>
    XSD
    body = list +
      '<xs:element abstract="true" name="head" type="xs:string"/>' \
      '<xs:import namespace="urn:b" schemaLocation="other.xsd"/>'
    model = load(
      body,
      '<a:Catalog xmlns:a="urn:a" xmlns:b="urn:b">' \
      "<b:member>v</b:member></a:Catalog>",
      imported: imported,
      extra: ' xmlns:b="urn:b"',
    )
    expect(model.member).to eq("v")
  end

  it "leaves a cluster unexpanded when a member cannot be named there" do
    imported = <<~XSD.delete("\n")
      <xs:schema xmlns:xs="#{xs}" xmlns:a="urn:a"
        targetNamespace="urn:b" elementFormDefault="qualified">
        <xs:element name="member" type="xs:string"
          substitutionGroup="a:head"/>
      </xs:schema>
    XSD
    body = list +
      '<xs:element abstract="true" name="head" type="xs:string"/>' \
      '<xs:import namespace="urn:b" schemaLocation="other.xsd"/>'
    expect do
      load(
        body,
        '<a:Catalog xmlns:a="urn:a" xmlns:b="urn:b">' \
        "<b:member>v</b:member></a:Catalog>",
        imported: imported,
      )
    end.to raise_error(
      Metanorma::Plugin::Lutaml::XmlDataLoader::Error,
      /wildcard or mixed content or substitution groups/,
    )
  end
end
