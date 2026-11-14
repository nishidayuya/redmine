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

module Redmine
  # Wraps a string that must not appear in logs, such as a password passed to
  # a background job. Active Job logs the arguments of a job with #inspect when
  # it is enqueued and performed, so #inspect returns "[FILTERED]" instead of
  # the string, as the request parameters filtered by
  # config.filter_parameters do.
  #
  # Redmine::SensitiveStringSerializer encrypts the string in the job payload.
  class SensitiveString
    FILTERED = '[FILTERED]'

    attr_reader :value

    def initialize(value)
      @value = value
    end

    def inspect
      FILTERED
    end

    def to_s
      FILTERED
    end

    def as_json(*)
      FILTERED
    end
  end
end
