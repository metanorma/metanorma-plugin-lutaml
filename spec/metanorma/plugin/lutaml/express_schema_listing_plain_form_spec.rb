# frozen_string_literal: true

require "spec_helper"
require "expressir"
require "expressir/express/parser"
require "metanorma/plugin/lutaml/express_remark_adapter"
require "metanorma/plugin/lutaml/express_schema_listing"

# The schema listing is the plain schema: the EXPRESS source with its plain
# remarks, and no remark tag of the annotation part after END_SCHEMA. suma's
# schema pages (SchemaTemplate::Plain and ::Document) print this listing;
# the remark tags print in the document clauses instead.
#
# The sample carries every kind of remark tag the decorated faces print:
# the schema description and its __ items, enumeration items, ARRAY
# element keys, an attribute element key, an informal proposition (which
# the decorated faces print as a `--IP1:` line) and keys whose target the
# schema does not declare.
RSpec.describe Metanorma::Plugin::Lutaml::ExpressSchemaListing,
               "plain form of the schema listing" do
  let(:fixtures) do
    File.expand_path("../../../fixtures/express_schema_listing_plain", __dir__)
  end
  let(:schema_a) { File.join(fixtures, "toy_listing_a.exp") }
  let(:schema_b) { File.join(fixtures, "toy_listing_b.exp") }

  def listing(files, id)
    repository =
      if files.size == 1
        Expressir::Express::Parser.from_file(files.first)
      else
        Expressir::Express::Parser.from_files(files)
      end
    described_class.apply
    Metanorma::Plugin::Lutaml::ExpressRemarkAdapter
      .for(repository).decorate_remarks({})
    repository.schemas.find { |schema| schema.id == id }
      .to_liquid.formatted_hyperlinked_adoc_listing
  end

  def source_inside_fences(listing)
    lines = listing.split("\n")
    closing = lines.rindex(lines[1])
    lines[2...closing].join("\n")
  end

  shared_examples "a plain schema listing" do
    it "prints no remark tag of any kind" do
      expect(listing_a).not_to include('(*"')
    end

    it "keeps the plain remark inside the FUNCTION body" do
      expect(listing_a).to include("(* toy plain remark *)")
    end

    it "keeps the declarations and their hyperlinks" do
      expect(source_inside_fences(listing_a)).to include("END_SCHEMA;")
      expect(listing_a)
        .to include("kind : <<toy_listing_a.toy_kind,toy_kind>>;")
    end

    it "prints no informal proposition" do
      expect(listing_a).not_to include("IP1")
    end

    it "keeps the WHERE rule expression" do
      expect(listing_a.lines).to include("  WR1: SELF.x + 1 > (0);\n")
    end

    it "keeps the AsciiDoc escapes of the listing face" do
      expect(listing_a).to include("+++(+++")
      expect(listing_a).to include("pass:[+]1")
      expect(listing_a).to include("stem:\\[x]")
    end
  end

  context "with the schema parsed alone" do
    let(:listing_a) { listing([schema_a], "toy_listing_a") }

    it_behaves_like "a plain schema listing"
  end

  context "with both schemas parsed together" do
    let(:listing_a) { listing([schema_a, schema_b], "toy_listing_a") }

    it_behaves_like "a plain schema listing"

    # The fixture is the listing the unpatched plugin printed, except
    # its last line: expressir's plain form ends at `END_SCHEMA;`, so the
    # `-- toy_listing_b` remark after it is not printed.
    it "prints a schema without remark tags as before, up to END_SCHEMA" do
      expect(listing([schema_a, schema_b], "toy_listing_b"))
        .to eq(File.read(File.join(fixtures, "toy_listing_b.listing.adoc")))
    end
  end
end
