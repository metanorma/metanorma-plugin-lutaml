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

gem "isodoc", github: "metanorma/isodoc", branch: "main"
gem "metanorma-standoc", "~> 3.5.42"
gem "suma", github: "metanorma/suma", branch: "main"
gem "metanorma-document", github: "metanorma/metanorma-document", branch: "main"
gem "svg_conform", "~> 0.2.6"
