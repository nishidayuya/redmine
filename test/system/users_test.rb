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

  def test_send_information_checkboxes_for_desktop_and_mobile_layouts_should_be_kept_in_sync
    log_user('admin', 'admin')
    visit '/users/new'

    check 'Send account information to the user'
    page.current_window.resize_to(500, 800)
    assert_checked_field 'Send account information to the user'

    uncheck 'Send account information to the user'
    page.current_window.resize_to(1024, 900)
    assert_no_checked_field 'Send account information to the user'
  end

  def test_create_user_should_not_send_information_unchecked_in_mobile_layout_after_checked_in_desktop_layout
    log_user('admin', 'admin')
    visit '/users/new'
    check 'Send account information to the user'
    page.current_window.resize_to(500, 800)
    uncheck 'Send account information to the user'

    ActionMailer::Base.deliveries.clear
    assert_difference 'User.count' do
      within('form#new_user') do
        fill_in 'Login', :with => 'johnpaul'
        fill_in 'First name', :with => 'John'
        fill_in 'Last name', :with => 'Paul'
        fill_in 'Email', :with => 'john@example.net'
        fill_in 'Password', :with => 'password'
        fill_in 'Confirmation', :with => 'password'
        find('input[name=commit]').click
      end
      assert_text /User johnpaul created./
    end
    assert_empty ActionMailer::Base.deliveries.select {|mail| mail.to.include?('john@example.net')}
  end
end
