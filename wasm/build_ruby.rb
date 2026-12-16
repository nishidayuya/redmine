# frozen_string_literal: true

# Builds ruby.wasm with the gems of the bundle, using wasmify-rails and the
# settings in config/wasmify.yml. Run by "ruby wasm/build.rb ruby".
#
# Usage: bundle exec ruby wasm/build_ruby.rb <output path>

require 'bundler/setup'
require 'digest'
require 'json'
require 'fileutils'
require 'pathname'
require 'rubygems/package'
require 'yaml'
require 'wasmify/rails/builder'

BUILD_PATH = Pathname(__dir__) / 'build'

def nokogiri_spec
  Bundler.load.specs.find {|s| s.name == 'nokogiri'}
end

# Nokogiri builds libxml2 and libxslt from the archives in ports/archives of
# the gem, but deletes them once it is installed. Restore them from the cached
# gem, so that ruby.wasm can build Nokogiri for WebAssembly without
# downloading them.
def restore_nokogiri_archives
  spec = nokogiri_spec
  return unless spec

  gem_path = Pathname(spec.full_gem_path)
  return if (gem_path / 'ports/archives').exist?

  Gem::Package.new(spec.cache_file).extract_files(gem_path.to_s, 'ports/archives/*')
end

# Builds GNU libiconv for WebAssembly with the toolchain of ruby.wasm, and
# returns its installation path. WASI's libc has no iconv, which libxml2 needs
# and Nokogiri requires. The version and checksum are those that Nokogiri uses
# for its own builds.
def build_libiconv(toolchain)
  dependency = YAML.load_file(Pathname(nokogiri_spec.full_gem_path) / 'dependencies.yml').fetch('libiconv')
  name = "libiconv-#{dependency.fetch('version')}"
  install_path = BUILD_PATH / 'wasm32-unknown-wasip1' / name
  return install_path if (install_path / 'lib/libiconv.a').exist?

  archive_path = BUILD_PATH / 'checkouts' / "#{name}.tar.gz"
  unless archive_path.exist?
    archive_path.parent.mkpath
    system(*%W[curl -fsSL -o #{archive_path} https://ftp.gnu.org/pub/gnu/libiconv/#{name}.tar.gz], exception: true)
  end
  unless Digest::SHA256.file(archive_path).hexdigest == dependency.fetch('sha256')
    archive_path.delete
    raise "Checksum mismatch: #{archive_path}"
  end

  source_path = BUILD_PATH / 'wasm32-unknown-wasip1' / "#{name}-src"
  FileUtils.rm_rf(source_path)
  source_path.mkpath
  system(*%W[tar xzf #{archive_path} -C #{source_path} --strip-components 1], exception: true)
  system(*%W[./configure --host=wasm32-wasi --prefix=#{install_path} --enable-static --disable-shared
             CC=#{toolchain.cc} AR=#{toolchain.ar} RANLIB=#{toolchain.ranlib} CFLAGS=-O2],
         chdir: source_path.to_s, exception: true)
  # Only the libraries, the way the top-level Makefile builds them: the programs
  # do not build for WASI, and are not needed.
  lib_path = source_path / 'lib'
  system(*%W[make -C libcharset all install-lib libdir=#{lib_path} includedir=#{lib_path}],
         chdir: source_path.to_s, exception: true)
  system('make -C libcharset install', chdir: source_path.to_s, exception: true)
  system('make -C lib install', chdir: source_path.to_s, exception: true)
  FileUtils.cp(source_path / 'include/iconv.h.inst', install_path / 'include/iconv.h')
  install_path
end

# Builds the extension of Nokogiri for WebAssembly.
#
# - The extconf.rb of Nokogiri checks libraries by linking test programs with
#   -lruby-static, but ruby.wasm configures the extensions before it builds
#   Ruby. The test programs use nothing of Ruby, so an empty archive lets them
#   link.
# - libiconv, built for WebAssembly by build_libiconv, is linked from the
#   build directory of the extension, which is on the library path of the test
#   programs and of ruby.wasm.
# - ruby.wasm links the archives listed in link.filelist into Ruby, which are
#   only those in the build directory unless the extension lists them. Add the
#   archives of libxml2, libxslt and the others that Nokogiri links to.
# - Nokogiri also installs the headers of libxml2 and libxslt for other gems,
#   which go into the build directory instead of /usr/local of the host.
module NokogiriExtension
  def build(executor, crossruby, extra_mkargs = [])
    return super unless nokogiri?

    objdir_path = Pathname(product_build_dir(crossruby))
    super(executor, crossruby, [*extra_mkargs, "DESTDIR=#{objdir_path / 'destdir'}"])
    makefile = (objdir_path / 'Makefile').read
    archive_paths = makefile.scan(/^(?:LOCAL_LIBS|LIBS) = (.*)$/).flatten.flat_map(&:split).grep(/\.a\z/)
    Pathname(linklist(crossruby)).write([*objdir_path.glob('*.a').map(&:to_s), *archive_paths].uniq.join("\n"))
  end

  def do_install_rb(executor, crossruby)
    return super unless nokogiri?

    objdir_path = Pathname(product_build_dir(crossruby))
    executor.system('make', '-C', objdir_path.to_s, *make_args(crossruby), 'install-rb', "DESTDIR=#{objdir_path / 'destdir'}")
  end

  def do_legacy_extconf(executor, crossruby)
    return super unless nokogiri?

    libiconv_path = build_libiconv(@toolchain)
    objdir_path = Pathname(product_build_dir(crossruby))
    objdir_path.mkpath
    %w[libiconv.a libcharset.a].each {|name| FileUtils.ln_sf(libiconv_path / 'lib' / name, objdir_path / name)}
    libruby_path = objdir_path / 'libruby-static.a'
    libruby_path.write("!<arch>\n")
    compat_env = {
      'CPPFLAGS' => "-include #{Pathname(__dir__) / 'wasi_compat.h'}",
      'CONFIG_SITE' => (Pathname(__dir__) / 'config.site').to_s
    }
    wrapped_executor = executor.dup
    wrapped_executor.define_singleton_method(:system) do |*args, env: nil, **options|
      executor.system(*args, "--with-iconv-dir=#{libiconv_path}", env: env.to_h.merge(compat_env), **options)
    end
    super(wrapped_executor, crossruby)
  ensure
    libruby_path&.delete if libruby_path&.exist?
  end

  private

  def nokogiri?
    @srcdir.include?('/nokogiri-')
  end
end
RubyWasm::CrossRubyExtProduct.prepend(NokogiriExtension)

# Builds the extension of commonmarker, written in Rust, for WebAssembly.
#
# Its extconf.rb uses rb_sys, which builds only shared libraries, but ruby.wasm
# links the extensions statically. Instead, build a static library with cargo
# for the wasm32-wasip1 target, and give ruby.wasm a Makefile with nothing left
# to do. Cargo needs the wasm32-wasip1 target of Rust ("rustup target add
# wasm32-wasip1").
#
# The standard library of Rust in the static library needs functions that the
# libc of ruby.wasm lacks: wasm/pthread_key_stubs.c provides them.
#
# commonmarker uses Oniguruma for syntax highlighting everywhere but on Windows,
# where it uses fancy-regex instead, because the Oniguruma that Ruby links
# statically collides with it. ruby.wasm links Ruby statically too, so use
# fancy-regex for WebAssembly as well.
module CommonmarkerExtension
  def do_legacy_extconf(executor, crossruby)
    return super unless @srcdir.include?('/commonmarker-')

    objdir_path = Pathname(product_build_dir(crossruby))
    cargo_path = objdir_path / 'cargo'
    FileUtils.rm_rf(cargo_path)
    cargo_path.mkpath
    srcdir_path = Pathname(@srcdir)
    %w[Cargo.toml build.rs src].each {|name| FileUtils.cp_r(srcdir_path / name, cargo_path)}
    FileUtils.cp(srcdir_path.parent.parent / 'Cargo.lock', cargo_path)
    cargo_toml_path = cargo_path / 'Cargo.toml'
    cargo_toml = cargo_toml_path.read
    cargo_toml.sub!(%q([target.'cfg(not(windows))'.dependencies]),
                    %q([target.'cfg(not(any(windows, target_family = "wasm")))'.dependencies]))
    cargo_toml.sub!(%q([target.'cfg(windows)'.dependencies]),
                    %q([target.'cfg(any(windows, target_family = "wasm"))'.dependencies]))
    cargo_toml.sub!('crate-type = ["cdylib"]', 'crate-type = ["staticlib"]')
    cargo_toml_path.write(cargo_toml)

    # rb-sys reads RbConfig of the Ruby for WebAssembly through this script.
    ruby_path = objdir_path / 'target-ruby'
    ruby_path.write("#!/bin/sh\nexec #{crossruby.baseruby_path} -I#{crossruby.build_dir} \"$@\"\n")
    ruby_path.chmod(0o755)
    sysroot_path = Pathname(@toolchain.wasi_sdk_path) / 'share/wasi-sysroot'
    env = {
      'RUBY' => ruby_path.to_s,
      'RBCONFIG_rubyhdrdir' => (Pathname(crossruby.source.src_dir) / 'include').to_s,
      'RBCONFIG_rubyarchhdrdir' => (Pathname(crossruby.build_dir) / '.ext/include/wasm32-wasi').to_s,
      'BINDGEN_EXTRA_CLANG_ARGS' => "--sysroot=#{sysroot_path} -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_MMAN " \
                                    '-D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS',
      'CC_wasm32_wasip1' => @toolchain.cc,
      'AR_wasm32_wasip1' => @toolchain.ar,
      'CFLAGS_wasm32_wasip1' => "--sysroot=#{sysroot_path}",
      'CARGO_TARGET_DIR' => (objdir_path / 'target').to_s
    }
    executor.system('cargo', 'build', '--release', '--locked', '--target', 'wasm32-wasip1',
                    '--manifest-path', cargo_toml_path.to_s, env: env)
    # The static library contains the standard library of Rust, as does
    # libwasi_vfs.a of ruby.wasm, and both define rust_eh_personality, which
    # wasm-ld rejects as a duplicate symbol. Rename it throughout the library,
    # to a name of the same length so that no offset changes. It is not called
    # anyway with panic=abort, the only strategy on WebAssembly.
    library = (objdir_path / 'target/wasm32-wasip1/release/libcommonmarker.a').binread
    library.gsub!('rust_eh_personality'.b, 'rust_eh_personalit_'.b)
    (objdir_path / 'libcommonmarker.a').binwrite(library)
    # The standard library of Rust also needs thread-specific data keys, which
    # the libc of ruby.wasm lacks.
    stubs_object_path = objdir_path / 'pthread_key_stubs.o'
    executor.system(@toolchain.cc, '-O2', '-c', (Pathname(__dir__) / 'pthread_key_stubs.c').to_s,
                    '-o', stubs_object_path.to_s)
    executor.system(@toolchain.ar, 'rcs', (objdir_path / 'libpthread_key_stubs.a').to_s, stubs_object_path.to_s)
    (objdir_path / 'rbwasm.metadata.json').write(JSON.dump(target: 'commonmarker/commonmarker'))
    # ruby.wasm lists the archives in the directory unless the file exists.
    Pathname(linklist(crossruby)).delete if Pathname(linklist(crossruby)).exist?
    (objdir_path / 'Makefile').write(<<~MAKEFILE)
      # Written by wasm/build_ruby.rb: cargo has built libcommonmarker.a already.
      clean static install-rb:
    MAKEFILE
  end
end
RubyWasm::CrossRubyExtProduct.prepend(CommonmarkerExtension)

# Some builds of Ruby, such as the precompiled ones of mise, point
# PKG_CONFIG_PATH at the libraries they bundle for the host, such as libyaml,
# which the extensions of ruby.wasm would then link to instead of their
# WebAssembly builds. ruby.wasm runs the builds with the environment from
# before Bundler started, so remove it from there too.
[ENV, Bundler::ORIGINAL_ENV].each {|env| env.delete('PKG_CONFIG_PATH')}

restore_nokogiri_archives
output_path = Pathname(ARGV.fetch(0)).expand_path
Wasmify::Rails::Builder.new(output_dir: output_path.parent.to_s).run(name: output_path.basename.to_s)
