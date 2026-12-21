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

require 'digest/sha2'

module Redmine
  # Rendering of Mermaid code blocks with Mermaid.js.
  #
  # Mermaid.js is not bundled with Redmine. Administrators install it with
  # `bin/rails redmine:mermaid:install`, which places dist/mermaid.min.js from
  # the mermaid npm package into vendor/javascript, one of Propshaft's load
  # paths. Diagram rendering is enabled whenever that file exists. The task
  # installs the version of Mermaid.js given by VERSION and verifies its
  # checksum. The file is not verified afterwards; if a different version is
  # found there later, it is still used and a warning is logged.
  module Mermaid
    # Version installed by the redmine:mermaid:install task
    VERSION = '12.0.0'
    # SHA-256 of dist/mermaid.min.js in the mermaid npm package
    SHA256 = '28fca7ae6ebc7ed7bb63bde63136a74bfef14f296a57e403657eeb8b32836073'
    TARBALL_URL = "https://registry.npmjs.org/mermaid/-/mermaid-#{VERSION}.tgz"
    TARBALL_ENTRY = 'package/dist/mermaid.min.js'
    FILENAME = 'mermaid.min.js'
    # Matches the version string that mermaid builds embed for mermaid's
    # getVersion function, e.g. `a={version:"12.0.0"},b=i(()=>a.version,"getVersion")`
    VERSION_REGEXP = /version:\s*"(\d+\.\d+\.\d+[\w.+-]*)"\s*\}[^"]{0,120}"getVersion"/

    class Error < StandardError; end

    class << self
      # Path of the installed file.
      def path
        Rails.root.join('vendor/javascript', FILENAME)
      end

      # Expected SHA-256 of the file to install. Stubbable for tests.
      def checksum
        SHA256
      end

      # Returns true if Mermaid.js is installed. The result is cached until
      # #reset is called.
      def available?
        return @available if defined?(@available)

        @available = path.file?
        warn_version_mismatch if @available && installed_version != VERSION
        @available
      end

      # Returns the version of the installed Mermaid.js as embedded in the
      # file, or nil if Mermaid.js is not installed or its version cannot be
      # determined. The result is cached until #reset is called.
      def installed_version
        return @installed_version if defined?(@installed_version)

        @installed_version =
          begin
            File.binread(path)[VERSION_REGEXP, 1]
          rescue SystemCallError
            nil
          end
      end

      def reset
        remove_instance_variable(:@available) if defined?(@available)
        remove_instance_variable(:@installed_version) if defined?(@installed_version)
      end

      private

      def warn_version_mismatch
        Rails.logger.warn(
          "Mermaid.js #{installed_version || '(unknown version)'} is installed at #{path}, " \
          "which is not the version installed by default (#{VERSION}). " \
          "Run 'bin/rails redmine:mermaid:install' to install Mermaid.js #{VERSION}."
        )
      end
    end
  end
end
