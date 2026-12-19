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
  spec.add_dependency "ceradoc", "~> 3.0.1"
  spec.add_dependency "ceradoc-adoc", "~> 2.0.38"
  spec.add_dependency "ceradoc-html", "~> 1.1.24"
  spec.add_dependency "ea", "~> 0.6.190"
  # 2.5.17 is the first release with the Expressir::Cache facade that
  # Utils.load_express_repositories reads, invalidates and stores through.
  spec.add_dependency "expressir", "~> 2.5.17"
  spec.add_dependency "metanorma", "~> 3.5.54"
  spec.add_dependency "liquid", "~> 5.14"
  spec.add_dependency "lutaml-graphviz"
  spec.add_dependency "lutaml-jsonschema", "~> 0.1", ">= 0.1.29"
  spec.add_dependency "lutaml", "~> 0.12.20"
  spec.add_dependency "lutaml-uml", "~> 1.0", ">= 1.0.4"
  spec.add_dependency "moxml", "~> 0.6.55"
  spec.add_dependency "ogc-gml", "~> 1.1"
  spec.metadata["rubygems_mfa_required"] = "true"
end
