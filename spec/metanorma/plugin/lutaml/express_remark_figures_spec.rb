# frozen_string_literal: true

require "spec_helper"
require "asciidoctor"
require "expressir"
require "expressir/express/parser"
require "metanorma/plugin/lutaml/express_remark_adapter"
require "metanorma/plugin/lutaml/express_remark_figures"
require "metanorma/plugin/lutaml/express_schema_listing"

RSpec.describe Metanorma::Plugin::Lutaml::ExpressRemarkFigures do
  # The drop-class patch must exist before the first liquefaction of a
  # remark item: Liquid memoizes a drop class's invokable methods on
  # first render.
  before { described_class.apply }

  # The schema's imagesdir is its source directory resolved the way the
  # document resolves referenced paths.
  def path_resolver
    Class.new do
      def system_path(path, base) = File.expand_path(path, base)
    end.new
  end

  def document_class
    Class.new do
      attr_reader :attributes, :path_resolver

      def initialize(attributes, path_resolver)
        @attributes = attributes
        @path_resolver = path_resolver
      end
    end
  end

  let(:document) do
    document_class.new(
      { "docfile" => File.join(docfile_directory, "test.adoc"),
        "imagesdir" => imagesdir }.compact,
      path_resolver,
    )
  end

  let(:docfile_directory) { File.join(corpus_root, "documents", "part") }
  let(:imagesdir) { nil }
  let(:corpus_root) { Dir.mktmpdir }
  let(:schema_directory) { File.join(corpus_root, "schemas", "gizmo") }

  let(:diagram_name) { "gizmo_armexpg1.svg" }

  let(:schema_file) do
    FileUtils.mkdir_p(schema_directory)
    file = File.join(schema_directory, "gizmo_arm.exp")
    File.write(file, <<~EXP)
      SCHEMA gizmo_arm;
      ENTITY thing;
        name : STRING;
      END_ENTITY;
      (*"gizmo_arm.__expressg"
      [[gizmo_arm_expg1]]
      [.svgmap]
      ====
      image::#{diagram_name}[]

      * <<express:gizmo>>; 1
      ====
      *)

      (*"gizmo_arm.thing.__expressg2"
      A glued construct joins the prose:

      image::#{glued_diagram_name}[]+
      and the following prose continues.
      *)

      (*"gizmo_arm.thing.__expressg3"
      Notation:

      * distance
      +
      image::#{attached_diagram_name}[]
      *)
      END_SCHEMA;
    EXP
    FileUtils.touch(File.join(schema_directory, diagram_name))
    FileUtils.touch(File.join(schema_directory, glued_diagram_name))
    FileUtils.touch(File.join(schema_directory, attached_diagram_name))
    file
  end

  let(:glued_diagram_name) { "gizmo_armexpg2.svg" }
  let(:attached_diagram_name) { "gizmo_armexpg3.svg" }

  let(:repository) { Expressir::Express::Parser.from_file(schema_file) }

  def decorate
    Metanorma::Plugin::Lutaml::ExpressRemarkAdapter.for(repository)
      .decorate_remarks({ "document" => document })
  end

  def decorated_schema
    decorate
    repository.schemas.first
  end

  def drop_facing_remarks(schema)
    items = Array(schema.remark_items) +
      schema.entities.flat_map { |entity| Array(entity.remark_items) }
    items.flat_map(&:to_liquid).map(&:remarks).join("\n")
  end

  def drop_string(schema, item_id)
    items = Array(schema.remark_items) +
      schema.entities.flat_map { |entity| Array(entity.remark_items) }
    item = items.find { |ri| ri.id == item_id }
    expect(item).not_to be_nil
    item.to_liquid.to_s
  end

  describe "drop-facing remark figures" do
    # A document that sets no imagesdir resolves every bare image
    # target against the docfile directory itself (asciidoctor's
    # default imagesdir is empty), so the staged copy must sit next to
    # the docfile -- the location the compile's image-existence check
    # scans (metanorma-plugin-lutaml#371 follow-up: the suma-generated
    # schema documents set no imagesdir, and a docdir/images staging
    # left every figure macro unresolvable, FATALing the build).
    it "keeps bare figure macros as written and stages beside the docfile" do
      schema = decorated_schema

      expect(drop_facing_remarks(schema)).to include(
        "image::#{diagram_name}[]",
      )
      expect(File.file?(File.join(docfile_directory, diagram_name)))
        .to be(true)
    end

    # The glued continuation form (iso-10303#862): the figure stages
    # like any other and the construct re-emits as an image block plus
    # a standalone continuation line - the form asciidoctor parses as
    # an image joining the next line, never as literal macro text.
    it "splits the glued continuation off the macro and stages it" do
      schema = decorated_schema
      remarks = drop_facing_remarks(schema)

      expect(remarks).to include("image::#{glued_diagram_name}[]\n+\n")
      expect(remarks).not_to include("[]+")
      expect(File.file?(File.join(docfile_directory, glued_diagram_name)))
        .to be(true)
    end

    # The bare-`+` attachment form (iso-10303#862): the blank-line
    # separation keeps its distance from everything else but must not
    # cut a directly-preceding continuation off its figure.
    it "keeps a directly-preceding continuation attached to its figure" do
      schema = decorated_schema

      expect(drop_string(schema, "__expressg3"))
        .to include("+\nimage::#{attached_diagram_name}[]")
    end

    # Decoration itself stages: templates that print the remark item
    # verbatim ("{{ remark }}") never call the resolved accessor, so
    # the staged copy must exist by the time decoration completes.
    it "stages the figure eagerly, at decoration" do
      decorated_schema

      expect(File.file?(File.join(docfile_directory, diagram_name)))
        .to be(true)
    end

    it "composes targets through the document's imagesdir directory" do
      document.attributes["imagesdir"] = "images"
      schema = decorated_schema

      expect(drop_facing_remarks(schema)).to include(
        "image::#{diagram_name}[]",
      )
      expect(File.file?(File.join(docfile_directory, "images", diagram_name)))
        .to be(true)
    end

    # The load-bearing property: asciidoctor joins an image target with
    # the document's imagesdir before resolution, so the emitted target
    # must land on the figure file once joined and cleaned.
    it "emits targets asciidoctor resolves back to the figure" do
      document.attributes["imagesdir"] = "images"
      schema = decorated_schema
      macro = drop_facing_remarks(schema)
        .each_line.find { |line| line.start_with?("image::") }
      bare = macro[/\Aimage::(.*?)\[\]/, 1]

      resolved = Asciidoctor::PathResolver.new.web_path(bare, "images")
      expect(File.expand_path(resolved, docfile_directory))
        .to eq(File.expand_path(File.join(docfile_directory, "images",
                                          diagram_name)))
    end

    # The no-imagesdir mirror of the roundtrip above: an empty default
    # imagesdir leaves the bare target as-is, and the target then
    # resolves against the docfile directory -- where the staging put
    # the figure.
    it "emits targets the default no-imagesdir resolution resolves back to the figure" do
      schema = decorated_schema
      macro = drop_facing_remarks(schema)
        .each_line.find { |line| line.start_with?("image::") }
      bare = macro[/\Aimage::(.*?)\[\]/, 1]

      resolved = Asciidoctor::PathResolver.new.web_path(bare, "")
      expect(File.expand_path(resolved, docfile_directory))
        .to eq(File.expand_path(
                 File.join(docfile_directory, diagram_name),
               ))
    end

    it "keeps the printed source listing free of rewritten paths" do
      schema = decorated_schema

      expect(schema.formatted_hyperlinked_adoc)
        .to include("image::#{diagram_name}[]")
    end

    it "keeps the model remarks untouched" do
      schema = decorated_schema
      item = schema.remark_items.find { |ri| ri.id == "__expressg" }

      expect(item.remarks.join("\n")).to include("image::#{diagram_name}[]")
    end

    it "reports a missing figure in place instead of crashing the build" do
      schema_file
      FileUtils.rm(File.join(schema_directory, diagram_name))
      schema = decorated_schema

      output = drop_facing_remarks(schema)
      expect(output).not_to include("image::#{diagram_name}[]")
      expect(output).to include("[EXPRESS-G figure error]")
      expect(output).to include("'#{diagram_name}' not found beside the schema")
    end

    it "leaves absolute targets as written" do
      absolute = File.join(schema_directory, diagram_name)
      schema = rewrite_remarks_with("image::#{absolute}[]")

      expect(drop_facing_remarks(schema)).to include(
        "image::#{absolute}[]",
      )
    end

    it "leaves URL targets as written" do
      schema = rewrite_remarks_with("image::https://example.invalid/a.svg[]")

      expect(drop_facing_remarks(schema)).to include(
        "image::https://example.invalid/a.svg[]",
      )
    end

    it "passes undecorated remark items through unchanged" do
      undecorated = Expressir::Model::Declarations::RemarkItem.new(
        id: "plain", remarks: ["image::#{diagram_name}[]"],
      )

      expect(undecorated.to_liquid.remarks)
        .to eq(["image::#{diagram_name}[]"])
    end

    # Attribute entries apply at parse, after preprocessing, so the
    # imagesdir in force at the rendered macro comes from the source
    # lines the preprocessors scan.
    it "composes targets through the source-set imagesdir entry" do
      described_class
        .scan_source_imagesdir(document, [":imagesdir: images", ""])
      schema = decorated_schema

      expect(drop_facing_remarks(schema)).to include(
        "image::#{diagram_name}[]",
      )
      expect(File.file?(File.join(docfile_directory, "images", diagram_name)))
        .to be(true)
    end

    it "prefers the source-set entry over the programmatic attribute" do
      document.attributes["imagesdir"] = "author-images"
      described_class.scan_source_imagesdir(
        document, [":imagesdir: images"]
      )
      schema = decorated_schema

      expect(drop_facing_remarks(schema)).to include(
        "image::#{diagram_name}[]",
      )
      expect(File.file?(File.join(docfile_directory, "images", diagram_name)))
        .to be(true)
    end

    it "anchors targets at the docfile on an explicit source unset" do
      described_class.scan_source_imagesdir(
        document, [":imagesdir: images", "text", ":!imagesdir:"]
      )
      schema = decorated_schema

      expect(drop_facing_remarks(schema)).to include(
        "image::#{diagram_name}[]",
      )
      expect(File.file?(File.join(docfile_directory, diagram_name)))
        .to be(true)
    end
  end

  describe ".scan_source_imagesdir" do
    it "stashes the last entry's value" do
      described_class.scan_source_imagesdir(
        document, [":imagesdir: a", ":imagesdir:  images "]
      )

      expect(document.attributes["lutaml-source-imagesdir"]).to eq("images")
    end

    it "stashes the explicit unset as empty" do
      described_class.scan_source_imagesdir(document, [":!imagesdir:"])

      expect(document.attributes["lutaml-source-imagesdir"]).to eq("")
    end

    it "stashes nothing without an entry" do
      described_class.scan_source_imagesdir(document, ["plain text"])

      expect(document.attributes).not_to have_key("lutaml-source-imagesdir")
    end
  end

  describe ".apply" do
    it "is idempotent" do
      described_class.apply

      expect { described_class.apply }.not_to raise_error
    end
  end

  def rewrite_remarks_with(macro)
    item = decorated_schema.remark_items
      .find { |ri| ri.id == "__expressg" }
    item.remarks = [macro]
    decorated_schema
  end

  # TRThurman, metanorma-plugin-lutaml#388: figures kept in a folder of
  # the schema (`image::images/x.svg[]`) vanish on the SECOND decoration
  # pass over the same model - the first pass rewrote the remark to the
  # flat resolved name, the second resolved that flat name beside the
  # schema, missed, and printed the error line instead of the figure.
  describe "folder figures survive a second decoration pass (#388)" do
    let(:diagram_name) { "images/gizmo_armexpg1.svg" }

    it "resolves identically on every pass" do
      FileUtils.mkdir_p(File.dirname(File.join(schema_directory, diagram_name)))
      schema_file

      Metanorma::Plugin::Lutaml::ExpressRemarkAdapter.for(repository)
        .decorate_remarks({ "document" => document })
      Metanorma::Plugin::Lutaml::ExpressRemarkAdapter.for(repository)
        .decorate_remarks({ "document" => document })

      remarks = repository.schemas.first.remark_items
        .flat_map(&:to_liquid).map(&:remarks).join("\n")
      expect(remarks).not_to include("EXPRESS-G figure error")
      expect(remarks).to include("image::gizmo_armexpg1.svg[]")
      expect(File.file?(File.join(docfile_directory,
                                  File.basename(diagram_name))))
        .to be(true)
    end
  end

  # The digest that disambiguates same-named figures keyed the file's
  # PATH, so the same source tree staged under a different key from
  # another build directory - and a rebuilt document lost its figure
  # (#388, second way to the same loss).
  describe "digest-keyed staging is content-addressed (#388)" do
    let(:diagram_name) { "images/collide.svg" }

    it "stages the same bytes under the same key from any directory" do
      FileUtils.mkdir_p(File.dirname(File.join(schema_directory, diagram_name)))
      schema_file
      # Force the digest branch: a different file already holds the
      # flat staged spot.
      FileUtils.mkdir_p(docfile_directory)
      File.write(File.join(docfile_directory, "collide.svg"),
                 "STALE CONTENT")
      Metanorma::Plugin::Lutaml::ExpressRemarkAdapter.for(repository)
        .decorate_remarks({ "document" => document })
      first_key = Dir[File.join(docfile_directory, "*", "collide.svg")]
        .map { |f| f.split("/")[-2] }.first
      expect(first_key).to be_a(String)

      other_root = Dir.mktmpdir
      other_docfile = File.join(other_root, "documents", "part")
      other_schema_dir = File.join(other_root, "schemas", "gizmo")
      FileUtils.mkdir_p([other_docfile, other_schema_dir,
                         File.join(other_schema_dir, "images")])
      File.write(File.join(other_docfile, "collide.svg"), "STALE CONTENT")
      FileUtils.cp(File.join(schema_directory, diagram_name),
                   File.join(other_schema_dir, diagram_name))
      File.write(File.join(other_schema_dir, "gizmo_arm.exp"),
                 File.read(File.join(schema_directory, "gizmo_arm.exp")))
      other_document = document_class.new(
        { "docfile" => File.join(other_docfile, "test.adoc") },
        path_resolver,
      )
      other_repo = Expressir::Express::Parser.from_file(
        File.join(other_schema_dir, "gizmo_arm.exp"),
      )
      Metanorma::Plugin::Lutaml::ExpressRemarkAdapter.for(other_repo)
        .decorate_remarks({ "document" => other_document })

      second_key = Dir[File.join(other_docfile, "*", "collide.svg")]
        .map { |f| f.split("/")[-2] }.first
      expect(second_key).to eq(first_key)
    end
  end

  # The staged copies serve one compile: the document embeds its figures,
  # so nothing reads the copies afterwards. Left in place they sit in
  # the source tree of the document, untracked (#371, item 2).
  describe "staged copies are removed after the build" do
    let(:imagesdir) { "images" }
    let(:images_directory) { File.join(docfile_directory, "images") }
    let(:staged) { File.join(images_directory, diagram_name) }

    before { FileUtils.mkdir_p(docfile_directory) }
    after { described_class.remove_staged_copies }

    it "removes the copy it staged and keeps the schema's figure" do
      decorated_schema
      expect(File.file?(staged)).to be(true)

      described_class.remove_staged_copies

      expect(File.exist?(staged)).to be(false)
      expect(File.file?(File.join(schema_directory, diagram_name)))
        .to be(true)
    end

    it "removes the folder it created for the copies" do
      decorated_schema

      described_class.remove_staged_copies

      expect(File.exist?(images_directory)).to be(false)
      expect(File.directory?(docfile_directory)).to be(true)
    end

    it "keeps a folder that held other files" do
      FileUtils.mkdir_p(images_directory)
      own = File.join(images_directory, "own-figure.svg")
      File.write(own, "<svg/>")
      decorated_schema

      described_class.remove_staged_copies

      expect(File.file?(own)).to be(true)
      expect(File.exist?(staged)).to be(false)
    end

    it "keeps a figure that was in place before the build" do
      FileUtils.mkdir_p(images_directory)
      FileUtils.touch(staged)
      decorated_schema

      described_class.remove_staged_copies

      expect(File.file?(staged)).to be(true)
    end

    it "removes a copy staged under a digest folder, and the folder" do
      FileUtils.mkdir_p(images_directory)
      File.write(staged, "ANOTHER FIGURE OF THE SAME NAME")
      decorated_schema
      unique = Dir[File.join(images_directory, "*", diagram_name)]
      expect(unique.length).to eq(1)

      described_class.remove_staged_copies

      expect(File.exist?(unique.first)).to be(false)
      expect(File.exist?(File.dirname(unique.first))).to be(false)
      expect(File.read(staged)).to eq("ANOTHER FIGURE OF THE SAME NAME")
    end

    it "leaves the copies of another process alone" do
      decorated_schema
      allow(Process).to receive(:pid).and_return(Process.pid + 1)

      described_class.remove_staged_copies

      expect(File.file?(staged)).to be(true)
    end

    it "removes nothing on a second call" do
      decorated_schema
      described_class.remove_staged_copies
      FileUtils.mkdir_p(images_directory)
      FileUtils.touch(staged)

      described_class.remove_staged_copies

      expect(File.file?(staged)).to be(true)
    end
  end

  # A staged collection build compiles each document in a process of its
  # own and renders the pages afterwards, in the parent, from the copies
  # on disk. The compiling process must then leave its copies in place
  # and hand their record to the parent, which removes them when the
  # site is assembled.
  describe "removal deferred to another process" do
    let(:imagesdir) { "images" }
    let(:images_directory) { File.join(docfile_directory, "images") }
    let(:staged) { File.join(images_directory, diagram_name) }
    let(:manifest) { File.join(docfile_directory, "staged-figures.jsonl") }
    let(:variable) { described_class::STAGED_FIGURES_MANIFEST_ENV }

    around do |example|
      FileUtils.mkdir_p(docfile_directory)
      previous = ENV.fetch(variable, nil)
      ENV[variable] = manifest
      example.run
    ensure
      ENV[variable] = previous
      described_class.remove_staged_copies(manifest: manifest)
    end

    it "leaves the copy in place when the staging process ends" do
      decorated_schema

      described_class.remove_staged_copies

      expect(File.file?(staged)).to be(true)
    end

    it "removes the recorded copy, its folder and the record on request" do
      decorated_schema

      described_class.remove_staged_copies(manifest: manifest)

      expect(File.exist?(staged)).to be(false)
      expect(File.exist?(images_directory)).to be(false)
      expect(File.exist?(manifest)).to be(false)
      expect(File.file?(File.join(schema_directory, diagram_name)))
        .to be(true)
    end

    it "keeps a figure that was in place before the build" do
      FileUtils.mkdir_p(images_directory)
      FileUtils.touch(staged)
      decorated_schema

      described_class.remove_staged_copies(manifest: manifest)

      expect(File.file?(staged)).to be(true)
    end

    it "accepts a record that no process wrote" do
      expect { described_class.remove_staged_copies(manifest: manifest) }
        .not_to raise_error
    end

    it "removes in the parent what a child process staged and left" do
      source = File.join(schema_directory, diagram_name)
      library = File.expand_path("../../../../lib", __dir__)
      script = <<~RUBY
        require "metanorma/plugin/lutaml/express_remark_figures"
        Metanorma::Plugin::Lutaml::ExpressRemarkFigures
          .stage(ARGV.fetch(0), ARGV.fetch(1))
      RUBY
      decorated_schema
      FileUtils.rm_rf(images_directory)
      FileUtils.rm_f(manifest)

      finished = system({ variable => manifest }, RbConfig.ruby,
                        "-I", library, "-e", script, source, staged)

      expect(finished).to be(true)
      expect(File.file?(staged)).to be(true)

      described_class.remove_staged_copies(manifest: manifest)

      expect(File.exist?(staged)).to be(false)
      expect(File.exist?(images_directory)).to be(false)
    end
  end
end
