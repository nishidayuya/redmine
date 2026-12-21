# frozen_string_literal: true

# Redmine - project management software
# Copyright (C) 2006-  Jean-Philippe Lang
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.

require 'net/http'
require 'zlib'

# The installation of Mermaid.js by the redmine:mermaid tasks
# (Redmine::Mermaid.install and uninstall).
#
# It is kept out of lib/redmine/mermaid.rb, which the application loads,
# because the application does not use it and the Spinel build cannot load
# rubygems/package. roundhouse does not read lib/tasks. The tasks and the tests
# require this file.
module Redmine
  module Mermaid
    class << self
      # Installs mermaid.min.js and returns its path.
      #
      # +source+ is a local path to the mermaid npm tarball. When nil, the
      # tarball is downloaded from TARBALL_URL. Raises Redmine::Mermaid::Error
      # on failure, including when the checksum of mermaid.min.js in the
      # tarball does not match SHA256.
      def install(source: nil)
        content = source ? read_local(source) : download(TARBALL_URL)
        verify!(content)
        # Written atomically so that a partially written file is never served.
        File.atomic_write(path) {|f| f.write(content)}
        reset
        path
      end

      def uninstall
        FileUtils.rm_f(path)
        reset
      end

      private

      def verify!(content)
        digest = Digest::SHA256.hexdigest(content)
        return if digest == checksum

        raise Error, "checksum mismatch: expected #{checksum} (Mermaid.js #{VERSION}), got #{digest}"
      end

      def read_local(source)
        extract(File.binread(source))
      rescue SystemCallError => e
        raise Error, "cannot read #{source}: #{e.message}"
      end

      def download(url, redirects_left = 5)
        raise Error, "too many redirects while downloading #{url}" if redirects_left.zero?

        uri = URI.parse(url)
        response =
          Net::HTTP.start(
            uri.host, uri.port,
            use_ssl: uri.scheme == 'https', open_timeout: 15, read_timeout: 120
          ) do |http|
            http.get(uri.request_uri)
          end
        case response
        when Net::HTTPSuccess
          extract(response.body)
        when Net::HTTPRedirection
          download(URI.join(url, response['location']).to_s, redirects_left - 1)
        else
          raise Error, "download of #{url} failed: #{response.code} #{response.message}"
        end
      rescue SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError => e
        raise Error, "download of #{url} failed: #{e.message}"
      end

      def extract(tarball)
        require 'rubygems/package'

        Zlib::GzipReader.wrap(StringIO.new(tarball)) do |gz|
          Gem::Package::TarReader.new(gz) do |tar|
            tar.each do |entry|
              return entry.read if entry.full_name == TARBALL_ENTRY
            end
          end
        end
        raise Error, "#{TARBALL_ENTRY} not found in the tarball"
      rescue Zlib::Error, Gem::Package::TarInvalidError => e
        raise Error, "cannot read the tarball: #{e.message}"
      end
    end
  end
end
