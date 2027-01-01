# frozen_string_literal: true

require_relative "../../../spec_helper"
require "fileutils"
require "tmpdir"

RSpec.describe Metanorma::Plugin::Lutaml::ExpressIndexTable do
  let(:index_path) { fixtures_path("lutaml_exp_arm_svgmap_index.yaml") }
  let(:folder) { fixtures_path("expressir_index_1") }
  let(:utils) { Metanorma::Plugin::Lutaml::Utils }

  def parse_header(document, lines)
    utils.parse_document_express_indexes(document, lines.to_enum)
  end

  describe "header declarations" do
    it "records the header's index without loading it" do
      Dir.mktmpdir do |dir|
        missing = File.join(dir, "missing_index.yaml")
        table = parse_header(
          model_document,
          [":lutaml-express-index: express_index; #{missing}", ""],
        )

        expect(table.key?("express_index")).to be(true)
        expect { table["express_index"] }
          .to raise_error(StandardError, /#{Regexp.escape(missing)}/)
      end
    end

    it "keeps the declaration across source texts through the shared table" do
      document = model_document
      table = parse_header(
        document,
        [":lutaml-express-index: express_index; #{index_path}", ""],
      )

      expect(parse_header(document, ["= Included title", ""]))
        .to equal(table)
      row = parse_header(
        document,
        [":lutaml-express-index: express_index; #{index_path}", ""],
      )
      expect(row["express_index"][:model].schemas.map(&:id))
        .to include("Activity_method_assignment_arm")
    end
  end

  describe "cache-backed declarations" do
    it "decorates the cache-file copy, leaving the parsed repository " \
       "dumpable" do
      Dir.mktmpdir do |dir|
        folder_copy = File.join(dir, "schemas")
        FileUtils.cp_r(folder, folder_copy)
        document = model_document
        cache_path = File.join(dir, "index.cache")
        lines = [
          ":lutaml-express-index: express_index; #{folder_copy}; " \
          "cache=#{cache_path}",
          "",
        ]
        model = parse_header(document, lines)["express_index"][:model]
        Metanorma::Plugin::Lutaml::ExpressRemarkAdapter.for(model)
          .decorate_remarks({})

        expect do
          utils.save_express_repo_to_cache(
            File.join(dir, "second.cache"),
            utils.load_express_from_folder(folder_copy),
            document,
          )
        end.not_to raise_error
      end
    end
  end
end
