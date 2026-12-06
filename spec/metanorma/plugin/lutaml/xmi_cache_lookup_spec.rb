# frozen_string_literal: true

require "spec_helper"

module XmiCacheLookupSpecSupport
  Record = Struct.new(:id, :name, :type, keyword_init: true)

  # A packaged-element index over plain records, answering the three reads
  # the lookups make: elements by type, a record's parent, a name lookup.
  class Index
    def initialize(rows)
      @records = rows.to_h do |id, name, type, _parent|
        [id, Record.new(id: id, name: name, type: type)]
      end
      @parents = rows.to_h do |id, _name, _type, parent|
        [id, @records[parent]]
      end
    end

    def record(id)
      @records[id]
    end

    def packaged_elements_of_type(type)
      @records.values.select { |record| record.type == type }
    end

    def find_parent(id)
      @parents[id]
    end

    def find_packaged_by_name_and_types(name, types)
      types.each do |type|
        found = packaged_elements_of_type(type).find { |r| r.name == name }
        return found if found
      end
      nil
    end
  end
end

# The PLATEAU shape: a translated copy of an ISO package beside the original,
# both named "Geometric primitive", the copy first in EA's tree order.
PLATEAU_ROWS = [
  ["m", "Model", "uml:Package", nil],
  ["p1", "3D都市モデル", "uml:Package", "m"],
  ["p2", "空間スキーマ", "uml:Package", "p1"],
  ["p3", "Geometric primitive", "uml:Package", "p2"],
  ["c1", "GM_Point", "uml:Class", "p3"],
  ["p4", "ISO TC211", "uml:Package", "m"],
  ["p5", "ISO 19107", "uml:Package", "p4"],
  ["p6", "Geometric primitive", "uml:Package", "p5"],
  ["c2", "GM_Point", "uml:Class", "p6"],
  ["p7", "Building", "uml:Package", "p1"],
  ["c3", "Building", "uml:Class", "p7"],
  ["p8", "Generics", "uml:Package", "p4"],
  ["d1", "StringAttribute", "uml:DataType", "p8"],
  ["p9", "urf", "uml:Package", "p1"],
  ["d2", "StringAttribute", "uml:DataType", "p9"],
  ["e1", "ObligationType", "uml:Enumeration", "p8"],
  ["e2", "ObligationType", "uml:Enumeration", "p9"],
].freeze

RSpec.describe Metanorma::Plugin::Lutaml::XmiCache do
  let(:index) { XmiCacheLookupSpecSupport::Index.new(PLATEAU_ROWS) }
  let(:lookup) { Object.new.extend(described_class) }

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

  describe "#find_packaged_klass" do
    it "returns the first element whose parent chain matches the path" do
      found, stderr = with_stderr do
        lookup.find_packaged_klass(index, "Building::Building")
      end

      expect(found).to equal(index.record("c3"))
      expect(stderr).to be_empty
    end

    it "warns when more than one element matches the package path" do
      found, stderr = with_stderr do
        lookup.find_packaged_klass(index, "Geometric primitive::GM_Point")
      end
      plateau = "Model::3D都市モデル::空間スキーマ::" \
                "Geometric primitive::GM_Point"
      iso = "Model::ISO TC211::ISO 19107::Geometric primitive::GM_Point"

      expect(found).to equal(index.record("c1"))
      expect(stderr).to include("Geometric primitive::GM_Point: " \
                                "2 elements match")
      expect(stderr).to include(plateau)
      expect(stderr).to include(iso)
      expect(stderr).to include("using #{plateau}, the first in EA's " \
                                "project-tree order")
    end

    it "warns when a bare name matches several elements and takes the first" do
      found, stderr = with_stderr do
        lookup.find_packaged_klass(index, "GM_Point")
      end

      expect(found).to equal(index.record("c1"))
      expect(stderr).to include("GM_Point: 2 elements match")
    end

    it "drops the root model name from the path before matching" do
      found, stderr = with_stderr do
        lookup.find_packaged_klass(index, "Model::Building::Building",
                                   root_model_name: "Model")
      end

      expect(found).to equal(index.record("c3"))
      expect(stderr).to be_empty
    end
  end

  describe "#find_packaged_datatype" do
    it "warns when a bare data type name matches several elements" do
      found, stderr = with_stderr do
        lookup.find_packaged_datatype(index, "StringAttribute")
      end

      expect(found).to equal(index.record("d1"))
      expect(stderr).to include("StringAttribute: 2 elements match")
    end

    it "does not warn when the package path pins the data type" do
      found, stderr = with_stderr do
        lookup.find_packaged_datatype(index, "urf::StringAttribute")
      end

      expect(found).to equal(index.record("d2"))
      expect(stderr).to be_empty
    end
  end

  describe "#find_packaged_enum" do
    it "warns when a bare enumeration name matches several elements" do
      found, stderr = with_stderr do
        lookup.find_packaged_enum(index, "ObligationType")
      end

      expect(found).to equal(index.record("e1"))
      expect(stderr).to include("ObligationType: 2 elements match")
    end

    it "does not warn when the package path pins the enumeration" do
      found, stderr = with_stderr do
        lookup.find_packaged_enum(index, "urf::ObligationType")
      end

      expect(found).to equal(index.record("e2"))
      expect(stderr).to be_empty
    end

    it "returns nothing when the path matches no enumeration" do
      found, stderr = with_stderr do
        lookup.find_packaged_enum(index, "nowhere::ObligationType")
      end

      expect(found).to be_nil
      expect(stderr).to be_empty
    end
  end
end
