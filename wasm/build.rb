#!/usr/bin/env ruby
# frozen_string_literal: true

# Builds Redmine on WebAssembly into public/wasm. See wasm/README.md.
#
# Usage: ruby wasm/build.rb [step...]
#
# Steps, run in this order when none is given:
#   ruby    Build ruby.wasm with the gems of Redmine (tmp/wasm/ruby.wasm).
#   assets  Precompile the assets into public/assets.
#   pack    Pack Redmine into ruby.wasm (tmp/wasm/redmine.wasm, compressed into
#           public/wasm/redmine.wasm.xz), and copy the assets
#           (public/wasm/assets).
#   js      Bundle the JavaScript and copy PGlite into public/wasm.
#   db      Create the initial database (public/wasm/redmine-db.tar.gz).

require 'fileutils'
require 'open3'
require 'pathname'

ROOT_PATH = Pathname(__dir__).parent.expand_path
WASM_PATH = ROOT_PATH / 'wasm'
TMP_PATH = ROOT_PATH / 'tmp/wasm'
OUTPUT_PATH = ROOT_PATH / 'public/wasm'
RUBY_WASM_PATH = TMP_PATH / 'ruby.wasm'
REDMINE_WASM_PATH = TMP_PATH / 'redmine.wasm'
STAGE_PATH = TMP_PATH / 'stage'

# The files of Redmine packed into redmine.wasm, under /rails: those in git
# (including new files not ignored by git) under these paths, and the manifest
# of the precompiled assets, with which Rails writes their URLs. The service
# worker serves the assets themselves from public/wasm/assets.
SOURCE_PATHS = %w[app config db lib public Gemfile Rakefile config.ru].freeze
ASSETS_PATH = Pathname('public/assets')
ASSETS_MANIFEST_PATH = ASSETS_PATH / '.manifest.json'

DATABASE_YML = <<~YAML
  wasm:
    adapter: pglite
    js_interface: redminePGlite
    database: redmine
YAML

CONFIGURATION_YML = <<~YAML
  wasm:
    # The browser keeps the files in its Origin Private File System, see
    # wasm/src/file_store.js.
    attachments_storage_path: /files
YAML

def run(*command, env: {}, chdir: ROOT_PATH)
  puts "+ #{command.join(' ')}"
  system(env, *command, chdir: chdir.to_s, exception: true)
end

def build_ruby
  # commonmarker is built with cargo, see wasm/build_ruby.rb.
  unless system(*%w[rustup which --toolchain stable cargo], out: File::NULL, err: File::NULL) &&
         Open3.capture2(*%w[rustup target list --installed]).first.include?('wasm32-wasip1')
    abort 'Install Rust with rustup, and its wasm32-wasip1 target: rustup target add wasm32-wasip1'
  end

  # Build only the gems that Redmine needs at run time.
  env = {'BUNDLE_GEMFILE' => (WASM_PATH / 'Gemfile').to_s, 'BUNDLE_WITHOUT' => 'development:test'}
  run('bundle install', env: env)
  # The extconf.rb of some gems, run by ruby.wasm with a Ruby of its own,
  # requires gems such as mini_portile2: let it find the gems of the bundle.
  stdout, status = Open3.capture2(env, *%w[bundle exec ruby -e print(Bundler.bundle_path)], chdir: ROOT_PATH.to_s)
  raise 'Failed to find the bundle path' unless status.success?

  run(*%W[bundle exec ruby #{WASM_PATH / 'build_ruby.rb'} #{RUBY_WASM_PATH}], env: env.merge('GEM_PATH' => stdout))
end

def precompile_assets
  run('bin/rails assets:precompile', env: {'RAILS_ENV' => 'production', 'SECRET_KEY_BASE_DUMMY' => '1'})
end

def source_files
  stdout, status = Open3.capture2(*%w[git ls-files -z --cached --others --exclude-standard --], *SOURCE_PATHS,
                                  chdir: ROOT_PATH.to_s)
  raise 'git ls-files failed' unless status.success?

  stdout.split("\0").map {|s| Pathname(s)}.select {|path| (ROOT_PATH / path).file?}
end

# Copies the packed files to STAGE_PATH, leaving out the files that git does
# not know, such as the configuration of the Dev Container, and writes the
# configuration for the browser.
def stage
  FileUtils.rm_rf(STAGE_PATH)
  [*source_files, ASSETS_MANIFEST_PATH].each do |path|
    (STAGE_PATH / path).parent.mkpath
    FileUtils.cp(ROOT_PATH / path, STAGE_PATH / path)
  end
  (STAGE_PATH / 'config/database.yml').write(DATABASE_YML)
  (STAGE_PATH / 'config/configuration.yml').write(CONFIGURATION_YML)
end

def pack
  stage
  run(*%W[wasi-vfs pack #{RUBY_WASM_PATH} --dir #{STAGE_PATH}::/rails -o #{REDMINE_WASM_PATH}])
  # Compressed with xz to about a quarter, which browsers cannot decompress by
  # themselves, nor accept as a Content-Encoding: wasm/src/worker.js does.
  # xz-embedded, which it uses, supports CRC32 but not all integrity checks.
  OUTPUT_PATH.mkpath
  %w[redmine.wasm redmine.wasm.gz].each {|name| (OUTPUT_PATH / name).delete if (OUTPUT_PATH / name).exist?}
  (OUTPUT_PATH / 'redmine.wasm.xz').open('wb') do |file|
    system(*%W[xz -9e -T0 --check=crc32 -c #{REDMINE_WASM_PATH}], out: file, exception: true)
  end
  FileUtils.rm_rf(OUTPUT_PATH / 'assets')
  FileUtils.cp_r(ROOT_PATH / ASSETS_PATH, OUTPUT_PATH / 'assets')
end

def build_js
  run('npm ci', chdir: WASM_PATH)
  run('node build.mjs', chdir: WASM_PATH)
end

def prepare_db
  run(*%W[node prepare-db.mjs #{REDMINE_WASM_PATH}], chdir: WASM_PATH)
end

STEPS = {
  'ruby' => method(:build_ruby),
  'assets' => method(:precompile_assets),
  'pack' => method(:pack),
  'js' => method(:build_js),
  'db' => method(:prepare_db)
}.freeze

steps = ARGV.empty? ? STEPS.keys : ARGV
unknown_steps = steps - STEPS.keys
abort "Unknown steps: #{unknown_steps.join(', ')}" unless unknown_steps.empty?

steps.each {|step| STEPS.fetch(step).call}
