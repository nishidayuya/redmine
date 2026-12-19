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

require_relative '../application_system_test_case'

class UsersTest < ApplicationSystemTestCase
  def teardown
    page.current_window.resize_to(1024, 900)
    super
  end

  def test_send_information_should_be_moved_right_above_the_submit_buttons_shown_in_the_current_layout
    log_user('admin', 'admin')
    visit '/users/new'
    assert_selector 'div:has(> p > label > input[name=send_information]) + p.mobile-hide input[name=commit]'

    check 'Send account information to the user'
    page.current_window.resize_to(500, 800)
    assert_selector 'div.mobile-show:has(> p > label > input[name=send_information]) + p.mobile-show input[name=commit]'
    assert_checked_field 'Send account information to the user'

    page.current_window.resize_to(1024, 900)
    assert_selector 'div:has(> p > label > input[name=send_information]) + p.mobile-hide input[name=commit]'
    assert_checked_field 'Send account information to the user'
  end
end
