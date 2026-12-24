# frozen_string_literal: true

require "liquid"

# Reports a worker Ractor's outcome to its port: [:ok, value] or
# [:error, class, message].
module RactorSpecHelper
  # The Ractor worker path of metanorma targets Ruby 4.
  def self.ractor_examples?
    defined?(Ractor) &&
      Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("4.0")
  end

  def self.report(port)
    port.send([:ok, yield])
  rescue Exception => e # rubocop:disable Lint/RescueException
    port.send([:error, e.class.name, e.message])
  end

  # The document the plugin's render path reads: its attributes and its
  # path resolver. asciidoctor 2.0.26 cannot build a real
  # Asciidoctor::Document outside the main Ractor (its converter factory
  # keeps a class variable and its extension groups unshareable blocks),
  # and Utils.render_liquid_string reads nothing else from it.
  def self.document(docfile)
    Struct
      .new(:attributes, :path_resolver)
      .new({ "docfile" => docfile }, ::Asciidoctor::PathResolver.new)
  end

  # The render-error signatures this Ractor has already reported.
  def self.seen_liquid_errors
    Metanorma::Plugin::Lutaml::RactorStore.fetch(
      Metanorma::Plugin::Lutaml::Utils::SEEN_LIQUID_ERRORS_KEY,
    ) { Set.new }
  end

  # Runs the block in a worker Ractor and returns what it reports.
  def self.in_worker(...)
    port = Ractor::Port.new
    Ractor.new(port, ...)
    result = port.receive
    raise "worker failed: #{result[1]}: #{result[2]}" unless result.first == :ok

    result[1]
  end

  # Liquid evaluates Liquid::Environment.default eagerly in
  # ParseContext#initialize (+options.fetch(:environment, Environment.default)+
  # evaluates the fallback before choosing), so every Liquid parse reads that
  # global - even one that passes its own environment, as the plugin does. The
  # value is discarded, but it still has to be *readable* from a worker, and
  # the real default is not: it is unshareable, and IsoDoc::I18n#liquid_init
  # registers filters into it at runtime, so the plugin cannot seal it for
  # good. This stands in for the seal metanorma core performs in the main
  # Ractor before workers start (Metanorma::Compile::RactorSeal), which the
  # released metanorma does not carry yet: a shareable environment sits in for
  # the default for the duration, and the default is restored afterwards.
  def self.with_shareable_liquid_default
    seal_liquid_constants
    liquid_class = ::Liquid::Environment
    original = liquid_class.instance_variable_get(:@default)
    begin
      liquid_class.instance_variable_set(
        :@default, shareable_default_environment
      )
      yield
    ensure
      liquid_class.instance_variable_set(:@default, original)
    end
  end

  # Liquid's own read-only constants are not frozen (I18n::DEFAULT_LOCALE
  # and friends), so a worker cannot read them. Sealing them in the main
  # Ractor is the other half of the stand-in described above; the values
  # are immutable, so nothing else in the process observes the seal.
  def self.seal_liquid_constants(root = ::Liquid, seen = {})
    return if root.name.nil? || seen[root.name]

    seen[root.name] = true
    constants_of(root).each do |name, value|
      seal_constant(root, name, value)
      seal_liquid_constants(value, seen) if value.is_a?(Module)
    end
  end

  def self.constants_of(root)
    root.constants(false).map do |name|
      [name, root.const_get(name, false)]
    end
  rescue StandardError
    []
  end

  def self.seal_constant(owner, name, value)
    return if value.is_a?(Module) || Ractor.shareable?(value)

    owner.const_set(name, Ractor.make_shareable(value))
  rescue StandardError
    nil
  end

  # A Liquid environment that reads from a worker. Liquid's own default
  # exception renderer is a lambda whose self is the environment being
  # sealed, which make_shareable rejects; a shareable identity renderer
  # in its place is the only substitution needed (the plugin's own
  # LiquidEnvironment makes the same one). Defined on this module so the
  # lambda's self is a shareable object.
  IDENTITY_RENDERER = ->(exception) { exception }

  def self.shareable_default_environment
    ::Liquid::Environment.new.tap do |environment|
      environment.exception_renderer = IDENTITY_RENDERER
    end.then { |environment| Ractor.make_shareable(environment) }
  end
end
