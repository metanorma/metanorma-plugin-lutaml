# frozen_string_literal: true

require "spec_helper"
require_relative "../../../../lib/metanorma/plugin/lutaml/slice_graph_cache"

# slice name => XML bytes the production registry would report
SLICE_CACHE_HINTS = {
  "a" => 100, "b" => 200, "c" => 300, "d" => 400, "e" => 500,
  "uro" => 800, "huge" => 900, "mega" => 5000
}.freeze

RSpec.describe Metanorma::Plugin::Lutaml::SliceGraphCache do
  subject(:cache) do
    described_class.new(budget_bytes: budget, size_hint: size_hint)
  end

  let(:budget) { 1000 }
  let(:size_hint) { ->(token) { SLICE_CACHE_HINTS.fetch(token[1]) } }
  let(:loads) { Hash.new(0) }
  let(:parsed_stub_class) { Struct.new(:name, keyword_init: true) }

  def fetch(name)
    cache.fetch(["path", name]) do
      loads[name] += 1
      parsed_stub_class.new(name: name)
    end
  end

  it "caches a parse so the loader runs once per slice" do
    fetch("uro")
    fetch("uro")
    fetch("uro")

    expect(loads["uro"]).to eq(1)
  end

  it "evicts the coldest entry when the byte budget is exceeded" do
    fetch("a")   # total 100
    fetch("b")   # total 300
    fetch("uro") # total 1100 > 1000: "a" (coldest) evicted, total 300

    expect(loads["a"]).to eq(1)
    fetch("a") # was evicted: parsed again
    expect(loads["a"]).to eq(2)
    expect(cache.total_bytes).to be_between(1, 1100)
    expect(cache.entry_count).to eq(2)
  end

  it "keeps the most recently used entry warm under pressure" do
    fetch("a")
    fetch("b")
    fetch("c")
    fetch("d")
    fetch("a") # "a" is now hotter than b, c, d
    fetch("e") # total 1500: evicts b, then c, then d

    fetch("a")
    expect(loads["a"]).to eq(1)
  end

  it "always keeps at least one entry even when one slice busts the budget" do
    fetch("huge")
    fetch("mega") # 5900 bytes alone: over budget, still the only entry

    expect(cache.entry_count).to eq(1)
    fetch("mega")
    expect(loads["mega"]).to eq(1)
  end

  it "clear drops every entry and resets the accounting" do
    fetch("a")
    fetch("b")
    cache.clear

    expect(cache.entry_count).to eq(0)
    expect(cache.total_bytes).to eq(0)
    fetch("a")
    expect(loads["a"]).to eq(2)
  end

  context "with a size hint of zero" do
    let(:size_hint) { ->(_token) { 0 } }

    it "never evicts" do
      10.times { |i| fetch("s#{i}") }

      expect(cache.entry_count).to eq(10)
    end
  end
end
