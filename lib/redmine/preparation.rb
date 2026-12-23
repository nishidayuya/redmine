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
  module Preparation
    def self.prepare
      ApplicationRecord.include Redmine::Acts::Positioned
      ApplicationRecord.include Redmine::Acts::Mentionable
      ApplicationRecord.include Redmine::I18n

      # Permissions
      AccessControl.map do |map|
        map.permission :view_project, {:projects => [:show, :bookmark], :activities => [:index]}, :public => true, :read => true
        map.permission :search_project, {:search => :index}, :public => true, :read => true
        map.permission :add_project, {:projects => [:new, :create]}, :require => :loggedin
        map.permission :edit_project, {:projects => [:settings, :edit, :update]}, :require => :member
        map.permission :close_project, {:projects => [:close, :reopen]}, :require => :member, :read => true
        map.permission :delete_project, {:projects => :destroy}, :require => :member, :read => true
        map.permission :select_project_publicity, {}, :require => :member
        map.permission :select_project_modules, {:projects => :modules}, :require => :member
        map.permission :view_members, {:members => [:index, :show]}, :public => true, :read => true
        map.permission :manage_members, {:projects => :settings, :members => [:index, :show, :new, :create, :edit, :update, :destroy, :autocomplete]}, :require => :member
        map.permission :manage_versions, {:projects => :settings, :versions => [:new, :create, :edit, :update, :close_completed, :destroy]}, :require => :member
        map.permission :add_subprojects, {:projects => [:new, :create]}, :require => :member
        # Queries
        map.permission :manage_public_queries, {:queries => [:new, :create, :edit, :update, :destroy]}, :require => :member
        map.permission :save_queries, {:queries => [:new, :create, :edit, :update, :destroy]}, :require => :loggedin

        map.project_module :issue_tracking do |map|
          # Issues
          map.permission :view_issues, {:issues => [:index, :show, :issue_tab],
                                        :auto_complete => [:issues],
                                        :context_menus => [:issues],
                                        :versions => [:index, :show, :status_by],
                                        :issue_categories => [:index, :show],
                                        :journals => [:index, :diff],
                                        :queries => :index,
                                        :reports => [:issue_report, :issue_report_details]},
                         :read => true
          map.permission :add_issues, {:issues => [:new, :create], :attachments => :upload}
          map.permission :edit_issues, {:issues => [:edit, :update, :bulk_edit, :bulk_update], :journals => [:new], :attachments => :upload}
          map.permission :edit_own_issues, {:issues => [:edit, :update, :bulk_edit, :bulk_update], :journals => [:new], :attachments => :upload}
          map.permission :copy_issues, {:issues => [:new, :create, :bulk_edit, :bulk_update], :attachments => :upload}
          map.permission :manage_issue_relations, {:issue_relations => [:index, :show, :create, :destroy]}
          map.permission :manage_subtasks, {}
          map.permission :set_issues_private, {}
          map.permission :set_own_issues_private, {}, :require => :loggedin
          map.permission :add_issue_notes, {:issues => [:edit, :update], :journals => [:new], :attachments => :upload}
          map.permission :edit_issue_notes, {:journals => [:edit, :update]}, :require => :loggedin
          map.permission :edit_own_issue_notes, {:journals => [:edit, :update]}, :require => :loggedin
          map.permission :view_private_notes, {}, :read => true, :require => :member
          map.permission :set_notes_private, {}, :require => :member
          map.permission :delete_issues, {:issues => :destroy}, :require => :member
          # Watchers
          map.permission :view_issue_watchers, {}, :read => true
          map.permission :add_issue_watchers, {:watchers => [:new, :create, :append, :autocomplete_for_user, :autocomplete_for_mention]}
          map.permission :delete_issue_watchers, {:watchers => :destroy}
          map.permission :export_issues, {}, :read => true
          map.permission :import_issues, {}
          # Issue categories
          map.permission :manage_categories, {:projects => :settings, :issue_categories => [:index, :show, :new, :create, :edit, :update, :destroy]}, :require => :member
        end

        map.project_module :time_tracking do |map|
          map.permission :view_time_entries, {:timelog => [:index, :report, :show]}, :read => true
          map.permission :log_time, {:timelog => [:new, :create]}, :require => :loggedin
          map.permission :edit_time_entries,
                         {:timelog => [:edit, :update, :destroy, :bulk_edit, :bulk_update]},
                         :require => :member
          map.permission :edit_own_time_entries,
                         {:timelog => [:edit, :update, :destroy, :bulk_edit, :bulk_update]},
                         :require => :loggedin
          map.permission :manage_project_activities,
                         {:projects => :settings, :project_enumerations => [:update, :destroy]},
                         :require => :member
          map.permission :log_time_for_other_users, :require => :member
          map.permission :export_time_entries, {}, :read => true
          map.permission :import_time_entries, {}
        end

        map.project_module :files do |map|
          map.permission :view_files, {:files => :index, :versions => :download}, :read => true
          map.permission :manage_files, {:files => [:new, :create], :attachments => :upload}, :require => :loggedin
        end

        map.project_module :calendar do |map|
          map.permission :view_calendar, {:calendars => [:show, :update]}, :read => true
        end

        map.project_module :gantt do |map|
          map.permission :view_gantt, {:gantts => [:show, :update]}, :read => true
        end
      end

      MenuManager.map :top_menu do |menu|
        menu.push :home, :home_path
        menu.push :projects, {:controller => 'projects', :action => 'index'},
                  :caption => :label_project_plural
        menu.push :help, Info.help_url, :html => {:target => '_blank', :rel => 'noopener'}, :last => true
      end

      MenuManager.map :account_menu do |menu|
        menu.push :login, :signin_path, :if => Proc.new {!User.current.logged?}
        menu.push :register, :register_path,
                  :if => Proc.new {!User.current.logged? && Setting.self_registration?}
        menu.push :logout, :signout_path, :html => {:method => 'post'},
                  :if => Proc.new {User.current.logged?}
      end

      MenuManager.map :application_menu do |menu|
        menu.push :projects, {:controller => 'projects', :action => 'index'},
                  :permission => nil,
                  :caption => :label_project_plural
        menu.push(
          :issues,
          {:controller => 'issues', :action => 'index'},
          :if =>
             Proc.new do
               User.current.allowed_to?(:view_issues, nil, :global => true) &&
                 EnabledModule.exists?(:project => Project.visible, :name => :issue_tracking)
             end,
          :caption => :label_issue_plural
        )
      end

      MenuManager.map :project_menu do |menu|
        menu.push(
          :new_object, nil, :caption => ' + ',
          :if => Proc.new {|p| Setting.new_item_menu_tab == '2'},
          :html => {:id => 'new-object',
                    :onclick => 'toggleNewObjectDropdown(); return false;'}
        )
        menu.push(
          :new_issue_sub,
          {:controller => 'issues', :action => 'new', :copy_from => nil},
          :param => :project_id, :caption => :label_issue_new,
          :html => {:accesskey => AccessKeys.key_for(:new_issue)},
          :if => Proc.new {|p| Issue.allowed_target_trackers(p).any?},
          :permission => :add_issues,
          :parent => :new_object
        )

        menu.push :overview, {:controller => 'projects', :action => 'show'}
        menu.push :issues, {:controller => 'issues', :action => 'index'},
                  :param => :project_id, :caption => :label_issue_plural
        menu.push(
          :new_issue,
          {:controller => 'issues', :action => 'new', :copy_from => nil},
          :param => :project_id, :caption => :label_issue_new,
          :html => {:accesskey => AccessKeys.key_for(:new_issue)},
          :if =>
            Proc.new do |p|
              Setting.new_item_menu_tab == '1' &&
                Issue.allowed_target_trackers(p).any?
            end,
          :permission => :add_issues
        )
        menu.push :settings, {:controller => 'projects', :action => 'settings'},
                  :last => true
      end

      Activity.map do |activity|
        activity.register :issues, :class_name => %w(Issue Journal)
        activity.register :files, :class_name => 'Attachment'
        activity.register :time_entries, :default => false
      end

      Search.map do |search|
        search.register :issues
        search.register :projects
      end

      WikiFormatting.map do |format|
        format.register :textile
        format.register :common_mark, label: 'CommonMark Markdown (GitHub Flavored)'
      end

      ActionView::Template.register_template_handler :rsb, Views::ApiTemplateHandler
    end
  end
end
