lib = File.expand_path("lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require_relative "lib/metanorma/plugin/lutaml/version"

Gem::Specification.new do |spec|
  spec.name          = "metanorma-plugin-lutaml"
  spec.version       = Metanorma::Plugin::Lutaml::VERSION
  spec.authors       = ["Ribose Inc."]
  spec.email         = ["open.source@ribose.com"]

  spec.summary       = "Metanorma plugin for LutaML"
  spec.description   = "Metanorma plugin for LutaML"

  spec.homepage      = "https://github.com/metanorma/metanorma-plugin-lutaml"
  spec.license       = "BSD-2-Clause"

  # Specify which files should be added to the gem when it is released.
  # The `git ls-files -z` loads the files in the RubyGem that have been
  # added into git.
  spec.files         = Dir.chdir(File.expand_path(__dir__)) do
    `git ls-files -z`.split("\x0").reject do |f|
      f.match(%r{^(test|spec|features)/})
    end
  end
  spec.bindir        = "exe"
  spec.executables   = spec.files.grep(%r{^exe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.required_ruby_version = Gem::Requirement.new(">= 3.3.0")

  spec.add_dependency "asciidoctor"
  # ceradoc-adoc >= 2.0.38 widened its parsanol floor to >= 1.3.123, < 2
  # (ceradoc#365), so the expressir 2.4.x chain co-resolves again.
  # Floors at the published latest lines of the family.
  spec.add_dependency "ceradoc", "~> 3.0.1"
  spec.add_dependency "ceradoc-adoc", "~> 2.0.38"
  spec.add_dependency "ceradoc-html", "~> 1.1.24"
  # >= 0.6.157: first release with the Qea::Rules layer and the shipped
  # ea/qea/rules/generalization.rb (0.6.149-0.6.156 are broken for the
  # diagram/Liquid-drops path — lutaml/ea#234, #246). Ea::Xmi.load/load_graph
  # (lutaml/ea#86): the partial-load API this gem calls. >= 0.6.167: the
  # .qea klass-table routing resolves Ea::Qea::LazyDrops.parsed_graph
  # (lutaml/ea#278; 0.6.166 lacks it). >= 0.6.176: the deferred-table
  # lazy path, LRU-capped class graph and instantiate-based hydration
  # shipped across 0.6.167-0.6.176 (#278). >= 0.6.184: the QEA lazy path
  # keeps the model's attribute order, lists same-named elements in EA's
  # project-tree order, and gives data types their generalization and
  # association-end roles (0.6.177-0.6.184). >= 0.6.190: an association
  # names its roles the same way whichever route built it — the role the
  # templates print is the classifier's property on the XMI route too,
  # with the connector's note as the definition and the UML end's bounds
  # (lutaml/ea#334, with the lazy-vs-XMI parity spec at full strength,
  # #326/#328); the floor tracks the line we test against.
  spec.add_dependency "ea", "~> 0.6.190"
  spec.add_dependency "expressir", "~> 2.5.0"
  spec.add_dependency "isodoc", ">= 3.5.0"
  spec.add_dependency "liquid", "~> 5.14"
  spec.add_dependency "lutaml-graphviz"
  spec.add_dependency "lutaml-jsonschema", "~> 0.1", ">= 0.1.29"
  # The LML language core ships inside lutaml-model (>= 0.8.188, the
  # lutaml-lml subsume); the retired lutaml-lml shim dependency drops.
  # `lutaml/lml` resolves from lutaml-model's tree with the same
  # require path. >= 0.8.204: the XML data binding validates through the
  # compiled model, where xs:attribute use="required" compiles to a
  # required attribute and an omitted optional element passes sequence
  # validation (lutaml-model#1321).
  spec.add_dependency "lutaml-model", "~> 0.8.204"
  # >= 1.0.4: Lutaml::Uml::Value#initial (enum literal codes) — required by
  # ea >= 0.6.151+ which writes initial values during XMI parsing.
  spec.add_dependency "lutaml-uml", "~> 1.0", ">= 1.0.4"
  # >= 0.6.35: the line the XML data binding is verified against (leptris
  # adapter: namespace inspection and the single-namespace tree rebuild).
  spec.add_dependency "moxml", "~> 0.6.35"
  spec.add_dependency "ogc-gml", "~> 1.1"
  spec.metadata["rubygems_mfa_required"] = "true"
end
