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

# Declares the actions that accept authentication by a key: the Atom key
# (accept_atom_auth) and the API key (accept_api_auth).
#
# The declarations are kept in class instance variables of each controller,
# in the shape that roundhouse expands for the Spinel build.
module AcceptAuth
  extend ActiveSupport::Concern

  class_methods do
    def accept_atom_auth(*actions)
      @accept_atom_auth = actions if actions.any?
      @accept_atom_auth ||= []
    end

    def accept_api_auth(*actions)
      @accept_api_auth = actions if actions.any?
      @accept_api_auth ||= []
    end
  end

  def accept_atom_auth?(action=action_name)
    self.class.accept_atom_auth.include?(action.to_sym)
  end

  def accept_api_auth?(action=action_name)
    self.class.accept_api_auth.include?(action.to_sym)
  end
end
