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

require_relative '../../../test_helper'

class Redmine::SensitiveStringSerializerTest < ActiveSupport::TestCase
  def test_job_payload_should_not_contain_the_string
    payload = ActiveJob::Arguments.serialize([Redmine::SensitiveString.new('pAsswORd')])

    assert_not_include 'pAsswORd', payload.to_json
  end

  def test_job_payload_should_be_deserialized_to_the_string
    payload = ActiveJob::Arguments.serialize([Redmine::SensitiveString.new('pAsswORd')])
    sensitive_string = ActiveJob::Arguments.deserialize(JSON.parse(payload.to_json)).first

    assert_kind_of Redmine::SensitiveString, sensitive_string
    assert_equal 'pAsswORd', sensitive_string.value
  end

  def test_job_payload_should_not_be_deserialized_if_tampered
    payload = ActiveJob::Arguments.serialize([Redmine::SensitiveString.new('pAsswORd')])
    payload.first['value'] = payload.first['value'].reverse

    assert_raise ActiveJob::DeserializationError do
      ActiveJob::Arguments.deserialize(payload)
    end
  end
end
