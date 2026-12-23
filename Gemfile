Encoding.default_external = Encoding::UTF_8
Encoding.default_internal = Encoding::UTF_8

source "https://rubygems.org"
git_source(:github) { |repo| "https://github.com/#{repo}" }

gemspec glob: "*.gemspec"

begin
  eval_gemfile("Gemfile.devel")
rescue StandardError
  nil
end

gem "canon"
gem "rake"
gem "rspec"
gem "rspec-html-matchers"
gem "rubocop"
gem "rubocop-performance"
gem "rubocop-rake"
gem "rubocop-rspec"
gem "simplecov"
gem "timecop"
gem "vcr"
gem "webmock"

gem "leptris", ">= 1.9.386"

# The host-adapter-pin spec sets Lutaml::Model::Config.xml_adapter_type = :ox
# (a non-default host pin the derivation must survive); the adapter gem must
# be in the test bundle (metanorma 3.6.0 no longer brings it in transitively).
gem "ox"

gem "svg_conform", "~> 0.2.6"
