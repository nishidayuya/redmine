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
  # Serializes Redmine::SensitiveString for Active Job. The string is stored
  # encrypted in the job payload, so it is not readable in the queue (e.g.
  # Redis for Sidekiq) either.
  class SensitiveStringSerializer < ActiveJob::Serializers::ObjectSerializer
    def serialize(sensitive_string)
      super('value' => encryptor.encrypt_and_sign(sensitive_string.value))
    end

    def deserialize(hash)
      SensitiveString.new(encryptor.decrypt_and_verify(hash['value']))
    end

    def klass
      SensitiveString
    end

    private

    def encryptor
      key_length = ActiveSupport::MessageEncryptor.key_len
      key = Rails.application.key_generator.generate_key(self.class.name, key_length)
      ActiveSupport::MessageEncryptor.new(key)
    end
  end
end
