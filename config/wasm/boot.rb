# frozen_string_literal: true

# Boots Redmine inside ruby.wasm. wasm/src/vm.js evaluates this file after the
# JavaScript side has registered globalThis.redminePGlite.

require 'js'

ENV['RAILS_ENV'] = 'wasm'

# Run in the application directory, as a server does, so that paths relative
# to it, such as the migrations, are found.
Dir.chdir('/rails')

# https://github.com/ruby/ruby.wasm/issues/556
require 'fileutils'
FileUtils.mkdir_p('/dev')
File.write('/dev/null', '') unless File.exist?('/dev/null')

# The file system of WASI reports no permissions, so Dir.tmpdir finds no
# usable directory.
require 'tmpdir'
FileUtils.mkdir_p('/tmp')
def Dir.tmpdir = '/tmp'

# For the same reason, files written at run time, such as attachments, are
# neither readable nor writable to File.readable? and File.writable?.
module RedmineWasmFileAccess
  def readable?(path) = super || exist?(path)
  def writable?(path) = super || exist?(path)
end
File.singleton_class.prepend(RedmineWasmFileAccess)

require 'wasmify/rails/shim'

# The shim puts the stubs of wasmify-rails on the load path, which hide the
# real Nokogiri (built into redmine.wasm, see wasm/build_ruby.rb), IPAddr and
# rails-html-sanitizer. Use only the stubs of the libraries that are not in
# redmine.wasm, from a copy of them.
wasmify_shims_path = $LOAD_PATH.find {|path| path.end_with?('/wasmify/rails/shims')}
$LOAD_PATH.delete(wasmify_shims_path)
shims_path = '/tmp/redmine-wasm-shims'
%w[socket.rb nio.rb io/console.rb io/console/size.rb io/wait.rb].each do |name|
  FileUtils.mkdir_p(File.dirname(File.join(shims_path, name)))
  FileUtils.cp(File.join(wasmify_shims_path, name), File.join(shims_path, name))
end
$LOAD_PATH.push(shims_path)

# The shim of wasmify-rails requires only the gems in the "wasm" group, but
# Redmine's Gemfile does not use one: require the gems of the default group,
# leaving out those that the build left out. The gems are on the load path
# already, set up by /bundle/setup.
def Bundler.require(*_groups)
  Bundler.definition.dependencies_for([:default]).each do |dependency|
    next if dependency.autorequire == []

    Array(dependency.autorequire || dependency.name).each do |feature|
      Kernel.require(feature)
    rescue LoadError => e
      raise unless e.path == feature

      begin
        Kernel.require(feature.tr('-', '/'))
      rescue LoadError
        warn "Skipped gem #{dependency.name}: #{e.message}"
      end
    end
  end
end

require_relative '../application'
require_relative 'pglite'
require_relative 'handler'

Rails.application.initialize!
