# frozen_string_literal: true

require "digest"

module Metanorma
  module Plugin
    module Lutaml
      # Per-Ractor cache of compiled Liquid templates and partials
      # (ELF 5007 PERF-1, metanorma/metanorma-plugin-lutaml#489). A
      # compiled template is unshareable, so every Ractor that compiles
      # documents keeps its own; the documents one worker compiles share it.
      #
      # A corpus build renders the same template family for every member
      # document; each compile used to re-parse the block source and,
      # through {% render %}/{% include %}, re-read and re-parse every
      # partial file behind it — O(N) compilations for N documents.
      #
      # Two cache layers provide true O(1) compilations across documents
      # even when each document has its own docfile directory in
      # file_system.roots:
      #
      # 1. Top-level compiled templates keyed by (source SHA-256, owner,
      #    parse options). The AST has no file-system state baked in;
      #    #prepare_for_render clears Liquid's persisted assigns and
      #    instance_assigns and binds the render's file_system + partial
      #    cache before each render.
      # 2. Per-Ractor compiled partials (PartialStore, supplied as
      #    registers[:cached_partials]) keyed by the partial's resolved
      #    canonical path + mtime + size + error_mode. Two documents in
      #    different directories that resolve a shared partial to the
      #    same file share one compiled partial; two documents with
      #    different local overrides resolve to different paths and never
      #    collide; editing a file on disk invalidates automatically.
      #
      # Deliberately NOT registered in CacheRegistry: the toolchain
      # flushes CacheRegistry after every document compile, and a flush
      # here would restore the per-document re-parse this cache exists
      # to remove (the ExpressRepositoryCache rationale, #341).
      class LiquidTemplateCache
        KEY_VERSION = "metanorma-plugin-lutaml/liquid-template-cache/v1"

        MAX_TEMPLATES = 256
        MAX_PARTIALS = 512

        # Hash-like adapter for Liquid::PartialCache
        # (registers[:cached_partials]). Translates Liquid's
        # `"<template_name>:<error_mode>"` lookup into a disk-validated
        # key over the current render's LocalFileSystem.
        class PartialStore
          def initialize(file_system, store)
            @file_system = file_system
            @store = store
          end

          def [](cache_key)
            disk_key = resolve_disk_key(cache_key)
            return nil unless disk_key

            @store.fetch(disk_key)
          end

          def []=(cache_key, partial)
            disk_key = resolve_disk_key(cache_key)
            return unless disk_key

            @store.store(disk_key, partial)
            partial
          end

          private

          def resolve_disk_key(cache_key)
            template_name, error_mode = split_cache_key(cache_key)
            path = @file_system.full_path(template_name)
            return nil unless path && File.file?(path)

            [
              KEY_VERSION,
              File.expand_path(path),
              File.mtime(path).to_f,
              File.size(path),
              error_mode,
            ]
          rescue ::Liquid::FileSystemError, SystemCallError
            nil
          end

          def split_cache_key(cache_key)
            str = cache_key.to_s
            idx = str.rindex(":")
            return [str, ""] unless idx

            [str[0...idx], str[(idx + 1)..]]
          end
        end

        class << self
          def fetch_or_store(source, owner:, parse_options: {}, &)
            key = [
              KEY_VERSION,
              Digest::SHA256.hexdigest(source.to_s),
              owner.to_s,
              parse_options.sort.to_h,
            ]
            template_store.fetch_or_store(key, &)
          end

          def fetch_or_store_file(path, owner:, parse_options: {}, &)
            expanded = File.expand_path(path)
            key = [
              KEY_VERSION,
              :file,
              expanded,
              File.mtime(expanded).to_f,
              File.size(expanded),
              owner.to_s,
              parse_options.sort.to_h,
            ]
            template_store.fetch_or_store(key, &)
          end

          # Reset render state Liquid persists on a reused Template and
          # attach the render's file_system + shared partial cache.
          def prepare_for_render(template, file_system: nil)
            template.assigns.clear
            template.instance_assigns.clear
            if file_system
              template.registers[:file_system] = file_system
              template.registers[:cached_partials] = partial_cache(file_system)
            else
              template.registers.delete(:file_system)
              template.registers.delete(:cached_partials)
            end
            template
          end

          def partial_cache(file_system)
            PartialStore.new(file_system, partial_store)
          end

          def clear
            template_store.clear
            partial_store.clear
          end

          def size
            template_store.size
          end

          def partial_size
            partial_store.size
          end

          private

          def template_store
            RactorStore.fetch(:lutaml_plugin_template_store) do
              CacheStore.new(max_size: MAX_TEMPLATES)
            end
          end

          def partial_store
            RactorStore.fetch(:lutaml_plugin_partial_store) do
              CacheStore.new(max_size: MAX_PARTIALS)
            end
          end
        end
      end
    end
  end
end
