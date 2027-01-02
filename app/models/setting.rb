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

class Setting < ApplicationRecord
  PASSWORD_CHAR_CLASSES = {
    'uppercase'     => /[A-Z]/,
    'lowercase'     => /[a-z]/,
    'digits'        => /[0-9]/,
    'special_chars' => /[[:ascii:]&&[:graph:]&&[:^alnum:]]/
  }

  DATE_FORMATS = [
    '%Y-%m-%d',
    '%d/%m/%Y',
    '%d.%m.%Y',
    '%d-%m-%Y',
    '%m/%d/%Y',
    '%d %b %Y',
    '%d %B %Y',
    '%b %d, %Y',
    '%B %d, %Y'
  ]

  TIME_FORMATS = [
    '%H:%M',
    '%I:%M %p'
  ]

  ENCODINGS =  %w(US-ASCII
                  windows-1250
                  windows-1251
                  windows-1252
                  windows-1253
                  windows-1254
                  windows-1255
                  windows-1256
                  windows-1257
                  windows-1258
                  windows-31j
                  windows-874
                  ISO-2022-JP
                  ISO-8859-1
                  ISO-8859-2
                  ISO-8859-3
                  ISO-8859-4
                  ISO-8859-5
                  ISO-8859-6
                  ISO-8859-7
                  ISO-8859-8
                  ISO-8859-9
                  ISO-8859-13
                  ISO-8859-15
                  KOI8-R
                  UTF-8
                  UTF-16
                  UTF-16BE
                  UTF-16LE
                  EUC-JP
                  Shift_JIS
                  CP932
                  CP949
                  GB18030
                  GBK
                  EUC-KR
                  Big5
                  Big5-HKSCS
                  TIS-620)

  FAVICON_MAX_SIZE = 32.kilobytes
  FAVICON_CONTENT_TYPES = %w(image/png image/vnd.microsoft.icon)

  cattr_accessor :available_settings
  self.available_settings ||= {}

  validates_uniqueness_of(
    :name,
    :case_sensitive => true,
    :if => Proc.new do |setting|
      setting.new_record? || setting.name_changed?
    end
  )
  validates_inclusion_of :name, :in => Proc.new {available_settings.keys}
  validates_numericality_of(
    :value, :only_integer => true,
    :if => Proc.new do |setting|
      (s = available_settings[setting.name]) && s['format'] == 'int'
    end
  )

  # Hash used to cache setting values
  @cached_settings = {}
  @cached_cleared_on = Time.now

  def value
    v = read_attribute(:value)
    # Unserialize serialized settings
    if available_settings[name]['serialized'] && v.is_a?(String)
      v = YAML.safe_load(v, permitted_classes: Rails.configuration.active_record.yaml_column_permitted_classes)
      v = force_utf8_strings(v)
    end
    v = v.to_sym if available_settings[name]['format'] == 'symbol' && v.present?
    v
  end

  def value=(v)
    v = v.to_yaml if v && available_settings[name] && available_settings[name]['serialized']
    write_attribute(:value, v.to_s)
  end

  # Returns the value of the setting named name
  def self.[](name)
    @cached_settings[name] ||= find_or_default(name).value
  end

  def self.[]=(name, v)
    setting = find_or_default(name)
    setting.value = v || ''
    @cached_settings[name] = nil
    setting.save
    setting.value
  end

  # Updates multiple settings from params and sends a security notification if needed
  def self.set_all_from_params(settings)
    return nil unless settings.is_a?(Hash)

    settings = settings.dup.symbolize_keys

    errors = validate_all_from_params(settings)
    return errors if errors.present?

    changes = []
    settings.each do |name, value|
      next unless available_settings[name.to_s]

      previous_value = Setting[name]
      set_from_params name, value
      if available_settings[name.to_s]['security_notifications'] && Setting[name] != previous_value
        changes << name
      end
    end
    if changes.any?
      Mailer.deliver_settings_updated(User.current, changes)
    end
    nil
  end

  def self.validate_all_from_params(settings)
    messages = []
    [
      [:mail_handler_enable_regex_delimiters,
       :mail_handler_body_delimiters,
       /[\r\n]+/],
      [:mail_handler_enable_regex_excluded_filenames,
       :mail_handler_excluded_filenames,
       /\s*,\s*/]
    ].each do |enable_regex, regex_field, delimiter|
      if settings.key?(regex_field) || settings.key?(enable_regex)
        regexp = Setting.send(:"#{enable_regex}?")
        if settings.key?(enable_regex)
          regexp = settings[enable_regex].to_s != '0'
        end
        if regexp
          settings[regex_field].to_s.split(delimiter).each do |value|
            begin
              Regexp.new(value)
            rescue RegexpError => e
              messages << [regex_field, "#{l('activerecord.errors.messages.not_a_regexp')} (#{e.message})"]
            end
          end
        end
      end
    end
    if settings.key?(:mail_from)
      begin
        mail_from = Mail::Address.new(settings[:mail_from])
        raise unless URI::MailTo::EMAIL_REGEXP.match?(mail_from.address)
      rescue
        messages << [:mail_from, l('activerecord.errors.messages.invalid')]
      end
    end
    if settings.key?(:default_issue_due_date_offset)
      value = settings[:default_issue_due_date_offset].to_s.strip
      unless value.blank?
        begin
          offset = Integer(value, 10)
          if offset < 0
            messages << [
              :default_issue_due_date_offset,
              l('activerecord.errors.messages.greater_than_or_equal_to', :count => 0)
            ]
          end
        rescue ArgumentError
          messages << [:default_issue_due_date_offset, l('activerecord.errors.messages.not_a_number')]
        end
      end
    end
    if settings.key?(:favicon)
      file = settings[:favicon]
      unless file.respond_to?(:original_filename) &&
             file.size <= FAVICON_MAX_SIZE &&
             FAVICON_CONTENT_TYPES.include?(Marcel::MimeType.for(file))
        messages << [:favicon, l('activerecord.errors.messages.invalid')]
      end
    end
    messages
  end

  # Sets a setting value from params
  def self.set_from_params(name, params)
    params = params.dup
    params.delete_if {|v| v.blank?} if params.is_a?(Array)
    params.symbolize_keys! if params.is_a?(Hash)

    m = "#{name}_from_params"
    if respond_to? m
      self[name.to_sym] = send m, params
    else
      self[name.to_sym] = params
    end
  end

  # Returns a hash suitable for commit_update_keywords setting
  #
  # Example:
  # params = {:keywords => ['fixes', 'closes'], :status_id => ["3", "5"], :done_ratio => ["", "100"]}
  # Setting.commit_update_keywords_from_params(params)
  # # => [{'keywords => 'fixes', 'status_id' => "3"}, {'keywords => 'closes', 'status_id' => "5", 'done_ratio' => "100"}]
  def self.commit_update_keywords_from_params(params)
    s = []
    if params.is_a?(Hash) && params.key?(:keywords) && params.values.all?(Array)
      attributes = params.except(:keywords).keys
      params[:keywords].each_with_index do |keywords, i|
        next if keywords.blank?

        s << attributes.inject({}) do |h, a|
          value = params[a][i].to_s
          h[a.to_s] = value if value.present?
          h
        end.merge('keywords' => keywords)
      end
    end
    s
  end

  def self.favicon_from_params(file)
    data = file.read
    {
      'content_type' => Marcel::MimeType.for(StringIO.new(data)),
      'data' => Base64.strict_encode64(data),
      'digest' => Digest::SHA256.hexdigest(data)[0, 8]
    }
  end

  def self.default_issue_due_date_offset_from_params(params)
    params.to_s.strip
  end

  def self.default_issue_due_date_offset_in_days
    value = default_issue_due_date_offset.to_s.strip
    return nil if value.blank?

    offset = Integer(value, 10)
    offset if offset >= 0
  rescue ArgumentError
    nil
  end

  # Helper that returns an array based on per_page_options setting
  def self.per_page_options_array
    per_page_options.split(%r{[\s,]}).collect(&:to_i).select {|n| n > 0}.sort
  end

  # Helper that returns a Hash with single update keywords as keys
  def self.commit_update_keywords_array
    a = []
    if commit_update_keywords.is_a?(Array)
      commit_update_keywords.each do |rule|
        next unless rule.is_a?(Hash)

        rule = rule.dup
        rule.delete_if {|k, v| v.blank?}
        keywords = rule['keywords'].to_s.downcase.split(",").map(&:strip).reject(&:blank?)
        next if keywords.empty?

        a << rule.merge('keywords' => keywords)
      end
    end
    a
  end

  # Checks if settings have changed since the values were read
  # and clears the cache hash if it's the case
  # Called once per request
  def self.check_cache
    settings_updated_on = Setting.maximum(:updated_on)
    if settings_updated_on && @cached_cleared_on <= settings_updated_on
      clear_cache
    end
  end

  # Clears the settings cache
  def self.clear_cache
    @cached_settings.clear
    @cached_cleared_on = Time.now
    logger.info "Settings cache cleared." if logger
  end

  def self.define_plugin_setting(plugin)
    if plugin.settings
      name = "plugin_#{plugin.id}"
      define_setting name, {'default' => plugin.settings[:default], 'serialized' => true}
    end
  end

  # Accessors of the settings of config/settings.yml: Setting.app_title reads
  # a setting, Setting.app_title? tells whether it is set to a positive number
  # and Setting.app_title = writes it. They are written out rather than
  # defined with class_eval from config/settings.yml, for the Spinel build:
  # Spinel does not compile a class_eval of a built string. SettingTest checks
  # that every setting of config/settings.yml has them.
  def self.app_title = self[:app_title]
  def self.app_title? = self[:app_title].to_i > 0

  def self.app_title=(value)
    self[:app_title] = value
  end

  def self.welcome_text = self[:welcome_text]
  def self.welcome_text? = self[:welcome_text].to_i > 0

  def self.welcome_text=(value)
    self[:welcome_text] = value
  end

  def self.login_required = self[:login_required]
  def self.login_required? = self[:login_required].to_i > 0

  def self.login_required=(value)
    self[:login_required] = value
  end

  def self.self_registration = self[:self_registration]
  def self.self_registration? = self[:self_registration].to_i > 0

  def self.self_registration=(value)
    self[:self_registration] = value
  end

  def self.show_custom_fields_on_registration = self[:show_custom_fields_on_registration]
  def self.show_custom_fields_on_registration? = self[:show_custom_fields_on_registration].to_i > 0

  def self.show_custom_fields_on_registration=(value)
    self[:show_custom_fields_on_registration] = value
  end

  def self.lost_password = self[:lost_password]
  def self.lost_password? = self[:lost_password].to_i > 0

  def self.lost_password=(value)
    self[:lost_password] = value
  end

  def self.twofa = self[:twofa]
  def self.twofa? = self[:twofa].to_i > 0

  def self.twofa=(value)
    self[:twofa] = value
  end

  def self.unsubscribe = self[:unsubscribe]
  def self.unsubscribe? = self[:unsubscribe].to_i > 0

  def self.unsubscribe=(value)
    self[:unsubscribe] = value
  end

  def self.password_required_char_classes = self[:password_required_char_classes]
  def self.password_required_char_classes? = self[:password_required_char_classes].to_i > 0

  def self.password_required_char_classes=(value)
    self[:password_required_char_classes] = value
  end

  def self.password_min_length = self[:password_min_length]
  def self.password_min_length? = self[:password_min_length].to_i > 0

  def self.password_min_length=(value)
    self[:password_min_length] = value
  end

  def self.password_max_age = self[:password_max_age]
  def self.password_max_age? = self[:password_max_age].to_i > 0

  def self.password_max_age=(value)
    self[:password_max_age] = value
  end

  def self.max_additional_emails = self[:max_additional_emails]
  def self.max_additional_emails? = self[:max_additional_emails].to_i > 0

  def self.max_additional_emails=(value)
    self[:max_additional_emails] = value
  end

  def self.email_domains_allowed = self[:email_domains_allowed]
  def self.email_domains_allowed? = self[:email_domains_allowed].to_i > 0

  def self.email_domains_allowed=(value)
    self[:email_domains_allowed] = value
  end

  def self.email_domains_denied = self[:email_domains_denied]
  def self.email_domains_denied? = self[:email_domains_denied].to_i > 0

  def self.email_domains_denied=(value)
    self[:email_domains_denied] = value
  end

  def self.session_lifetime = self[:session_lifetime]
  def self.session_lifetime? = self[:session_lifetime].to_i > 0

  def self.session_lifetime=(value)
    self[:session_lifetime] = value
  end

  def self.session_timeout = self[:session_timeout]
  def self.session_timeout? = self[:session_timeout].to_i > 0

  def self.session_timeout=(value)
    self[:session_timeout] = value
  end

  def self.attachment_max_size = self[:attachment_max_size]
  def self.attachment_max_size? = self[:attachment_max_size].to_i > 0

  def self.attachment_max_size=(value)
    self[:attachment_max_size] = value
  end

  def self.bulk_download_max_size = self[:bulk_download_max_size]
  def self.bulk_download_max_size? = self[:bulk_download_max_size].to_i > 0

  def self.bulk_download_max_size=(value)
    self[:bulk_download_max_size] = value
  end

  def self.attachment_extensions_allowed = self[:attachment_extensions_allowed]
  def self.attachment_extensions_allowed? = self[:attachment_extensions_allowed].to_i > 0

  def self.attachment_extensions_allowed=(value)
    self[:attachment_extensions_allowed] = value
  end

  def self.attachment_extensions_denied = self[:attachment_extensions_denied]
  def self.attachment_extensions_denied? = self[:attachment_extensions_denied].to_i > 0

  def self.attachment_extensions_denied=(value)
    self[:attachment_extensions_denied] = value
  end

  def self.issues_export_limit = self[:issues_export_limit]
  def self.issues_export_limit? = self[:issues_export_limit].to_i > 0

  def self.issues_export_limit=(value)
    self[:issues_export_limit] = value
  end

  def self.activity_days_default = self[:activity_days_default]
  def self.activity_days_default? = self[:activity_days_default].to_i > 0

  def self.activity_days_default=(value)
    self[:activity_days_default] = value
  end

  def self.per_page_options = self[:per_page_options]
  def self.per_page_options? = self[:per_page_options].to_i > 0

  def self.per_page_options=(value)
    self[:per_page_options] = value
  end

  def self.search_results_per_page = self[:search_results_per_page]
  def self.search_results_per_page? = self[:search_results_per_page].to_i > 0

  def self.search_results_per_page=(value)
    self[:search_results_per_page] = value
  end

  def self.mail_from = self[:mail_from]
  def self.mail_from? = self[:mail_from].to_i > 0

  def self.mail_from=(value)
    self[:mail_from] = value
  end

  def self.plain_text_mail = self[:plain_text_mail]
  def self.plain_text_mail? = self[:plain_text_mail].to_i > 0

  def self.plain_text_mail=(value)
    self[:plain_text_mail] = value
  end

  def self.text_formatting = self[:text_formatting]
  def self.text_formatting? = self[:text_formatting].to_i > 0

  def self.text_formatting=(value)
    self[:text_formatting] = value
  end

  def self.cache_formatted_text = self[:cache_formatted_text]
  def self.cache_formatted_text? = self[:cache_formatted_text].to_i > 0

  def self.cache_formatted_text=(value)
    self[:cache_formatted_text] = value
  end

  def self.wiki_compression = self[:wiki_compression]
  def self.wiki_compression? = self[:wiki_compression].to_i > 0

  def self.wiki_compression=(value)
    self[:wiki_compression] = value
  end

  def self.default_language = self[:default_language]
  def self.default_language? = self[:default_language].to_i > 0

  def self.default_language=(value)
    self[:default_language] = value
  end

  def self.force_default_language_for_anonymous = self[:force_default_language_for_anonymous]
  def self.force_default_language_for_anonymous? = self[:force_default_language_for_anonymous].to_i > 0

  def self.force_default_language_for_anonymous=(value)
    self[:force_default_language_for_anonymous] = value
  end

  def self.force_default_language_for_loggedin = self[:force_default_language_for_loggedin]
  def self.force_default_language_for_loggedin? = self[:force_default_language_for_loggedin].to_i > 0

  def self.force_default_language_for_loggedin=(value)
    self[:force_default_language_for_loggedin] = value
  end

  def self.host_name = self[:host_name]
  def self.host_name? = self[:host_name].to_i > 0

  def self.host_name=(value)
    self[:host_name] = value
  end

  def self.protocol = self[:protocol]
  def self.protocol? = self[:protocol].to_i > 0

  def self.protocol=(value)
    self[:protocol] = value
  end

  def self.feeds_limit = self[:feeds_limit]
  def self.feeds_limit? = self[:feeds_limit].to_i > 0

  def self.feeds_limit=(value)
    self[:feeds_limit] = value
  end

  def self.gantt_items_limit = self[:gantt_items_limit]
  def self.gantt_items_limit? = self[:gantt_items_limit].to_i > 0

  def self.gantt_items_limit=(value)
    self[:gantt_items_limit] = value
  end

  def self.gantt_months_limit = self[:gantt_months_limit]
  def self.gantt_months_limit? = self[:gantt_months_limit].to_i > 0

  def self.gantt_months_limit=(value)
    self[:gantt_months_limit] = value
  end

  def self.default_issue_query = self[:default_issue_query]
  def self.default_issue_query? = self[:default_issue_query].to_i > 0

  def self.default_issue_query=(value)
    self[:default_issue_query] = value
  end

  def self.file_max_size_displayed = self[:file_max_size_displayed]
  def self.file_max_size_displayed? = self[:file_max_size_displayed].to_i > 0

  def self.file_max_size_displayed=(value)
    self[:file_max_size_displayed] = value
  end

  def self.diff_max_lines_displayed = self[:diff_max_lines_displayed]
  def self.diff_max_lines_displayed? = self[:diff_max_lines_displayed].to_i > 0

  def self.diff_max_lines_displayed=(value)
    self[:diff_max_lines_displayed] = value
  end

  def self.enabled_scm = self[:enabled_scm]
  def self.enabled_scm? = self[:enabled_scm].to_i > 0

  def self.enabled_scm=(value)
    self[:enabled_scm] = value
  end

  def self.autofetch_changesets = self[:autofetch_changesets]
  def self.autofetch_changesets? = self[:autofetch_changesets].to_i > 0

  def self.autofetch_changesets=(value)
    self[:autofetch_changesets] = value
  end

  def self.sys_api_enabled = self[:sys_api_enabled]
  def self.sys_api_enabled? = self[:sys_api_enabled].to_i > 0

  def self.sys_api_enabled=(value)
    self[:sys_api_enabled] = value
  end

  def self.sys_api_key = self[:sys_api_key]
  def self.sys_api_key? = self[:sys_api_key].to_i > 0

  def self.sys_api_key=(value)
    self[:sys_api_key] = value
  end

  def self.commit_cross_project_ref = self[:commit_cross_project_ref]
  def self.commit_cross_project_ref? = self[:commit_cross_project_ref].to_i > 0

  def self.commit_cross_project_ref=(value)
    self[:commit_cross_project_ref] = value
  end

  def self.commit_ref_keywords = self[:commit_ref_keywords]
  def self.commit_ref_keywords? = self[:commit_ref_keywords].to_i > 0

  def self.commit_ref_keywords=(value)
    self[:commit_ref_keywords] = value
  end

  def self.commit_update_keywords = self[:commit_update_keywords]
  def self.commit_update_keywords? = self[:commit_update_keywords].to_i > 0

  def self.commit_update_keywords=(value)
    self[:commit_update_keywords] = value
  end

  def self.commit_logtime_enabled = self[:commit_logtime_enabled]
  def self.commit_logtime_enabled? = self[:commit_logtime_enabled].to_i > 0

  def self.commit_logtime_enabled=(value)
    self[:commit_logtime_enabled] = value
  end

  def self.commit_logtime_activity_id = self[:commit_logtime_activity_id]
  def self.commit_logtime_activity_id? = self[:commit_logtime_activity_id].to_i > 0

  def self.commit_logtime_activity_id=(value)
    self[:commit_logtime_activity_id] = value
  end

  def self.autologin = self[:autologin]
  def self.autologin? = self[:autologin].to_i > 0

  def self.autologin=(value)
    self[:autologin] = value
  end

  def self.date_format = self[:date_format]
  def self.date_format? = self[:date_format].to_i > 0

  def self.date_format=(value)
    self[:date_format] = value
  end

  def self.time_format = self[:time_format]
  def self.time_format? = self[:time_format].to_i > 0

  def self.time_format=(value)
    self[:time_format] = value
  end

  def self.timespan_format = self[:timespan_format]
  def self.timespan_format? = self[:timespan_format].to_i > 0

  def self.timespan_format=(value)
    self[:timespan_format] = value
  end

  def self.user_format = self[:user_format]
  def self.user_format? = self[:user_format].to_i > 0

  def self.user_format=(value)
    self[:user_format] = value
  end

  def self.cross_project_issue_relations = self[:cross_project_issue_relations]
  def self.cross_project_issue_relations? = self[:cross_project_issue_relations].to_i > 0

  def self.cross_project_issue_relations=(value)
    self[:cross_project_issue_relations] = value
  end

  def self.cross_project_subtasks = self[:cross_project_subtasks]
  def self.cross_project_subtasks? = self[:cross_project_subtasks].to_i > 0

  def self.cross_project_subtasks=(value)
    self[:cross_project_subtasks] = value
  end

  def self.parent_issue_dates = self[:parent_issue_dates]
  def self.parent_issue_dates? = self[:parent_issue_dates].to_i > 0

  def self.parent_issue_dates=(value)
    self[:parent_issue_dates] = value
  end

  def self.parent_issue_priority = self[:parent_issue_priority]
  def self.parent_issue_priority? = self[:parent_issue_priority].to_i > 0

  def self.parent_issue_priority=(value)
    self[:parent_issue_priority] = value
  end

  def self.parent_issue_done_ratio = self[:parent_issue_done_ratio]
  def self.parent_issue_done_ratio? = self[:parent_issue_done_ratio].to_i > 0

  def self.parent_issue_done_ratio=(value)
    self[:parent_issue_done_ratio] = value
  end

  def self.link_copied_issue = self[:link_copied_issue]
  def self.link_copied_issue? = self[:link_copied_issue].to_i > 0

  def self.link_copied_issue=(value)
    self[:link_copied_issue] = value
  end

  def self.copy_attachments_on_issue_copy = self[:copy_attachments_on_issue_copy]
  def self.copy_attachments_on_issue_copy? = self[:copy_attachments_on_issue_copy].to_i > 0

  def self.copy_attachments_on_issue_copy=(value)
    self[:copy_attachments_on_issue_copy] = value
  end

  def self.close_duplicate_issues = self[:close_duplicate_issues]
  def self.close_duplicate_issues? = self[:close_duplicate_issues].to_i > 0

  def self.close_duplicate_issues=(value)
    self[:close_duplicate_issues] = value
  end

  def self.issue_group_assignment = self[:issue_group_assignment]
  def self.issue_group_assignment? = self[:issue_group_assignment].to_i > 0

  def self.issue_group_assignment=(value)
    self[:issue_group_assignment] = value
  end

  def self.assignee_dropdown_display_format = self[:assignee_dropdown_display_format]
  def self.assignee_dropdown_display_format? = self[:assignee_dropdown_display_format].to_i > 0

  def self.assignee_dropdown_display_format=(value)
    self[:assignee_dropdown_display_format] = value
  end

  def self.default_issue_start_date_to_creation_date = self[:default_issue_start_date_to_creation_date]
  def self.default_issue_start_date_to_creation_date? = self[:default_issue_start_date_to_creation_date].to_i > 0

  def self.default_issue_start_date_to_creation_date=(value)
    self[:default_issue_start_date_to_creation_date] = value
  end

  def self.default_issue_due_date_offset = self[:default_issue_due_date_offset]
  def self.default_issue_due_date_offset? = self[:default_issue_due_date_offset].to_i > 0

  def self.default_issue_due_date_offset=(value)
    self[:default_issue_due_date_offset] = value
  end

  def self.notified_events = self[:notified_events]
  def self.notified_events? = self[:notified_events].to_i > 0

  def self.notified_events=(value)
    self[:notified_events] = value
  end

  def self.mail_handler_body_delimiters = self[:mail_handler_body_delimiters]
  def self.mail_handler_body_delimiters? = self[:mail_handler_body_delimiters].to_i > 0

  def self.mail_handler_body_delimiters=(value)
    self[:mail_handler_body_delimiters] = value
  end

  def self.mail_handler_enable_regex_delimiters = self[:mail_handler_enable_regex_delimiters]
  def self.mail_handler_enable_regex_delimiters? = self[:mail_handler_enable_regex_delimiters].to_i > 0

  def self.mail_handler_enable_regex_delimiters=(value)
    self[:mail_handler_enable_regex_delimiters] = value
  end

  def self.mail_handler_enable_regex_excluded_filenames = self[:mail_handler_enable_regex_excluded_filenames]
  def self.mail_handler_enable_regex_excluded_filenames? = self[:mail_handler_enable_regex_excluded_filenames].to_i > 0

  def self.mail_handler_enable_regex_excluded_filenames=(value)
    self[:mail_handler_enable_regex_excluded_filenames] = value
  end

  def self.mail_handler_excluded_filenames = self[:mail_handler_excluded_filenames]
  def self.mail_handler_excluded_filenames? = self[:mail_handler_excluded_filenames].to_i > 0

  def self.mail_handler_excluded_filenames=(value)
    self[:mail_handler_excluded_filenames] = value
  end

  def self.mail_handler_api_enabled = self[:mail_handler_api_enabled]
  def self.mail_handler_api_enabled? = self[:mail_handler_api_enabled].to_i > 0

  def self.mail_handler_api_enabled=(value)
    self[:mail_handler_api_enabled] = value
  end

  def self.mail_handler_api_key = self[:mail_handler_api_key]
  def self.mail_handler_api_key? = self[:mail_handler_api_key].to_i > 0

  def self.mail_handler_api_key=(value)
    self[:mail_handler_api_key] = value
  end

  def self.mail_handler_preferred_body_part = self[:mail_handler_preferred_body_part]
  def self.mail_handler_preferred_body_part? = self[:mail_handler_preferred_body_part].to_i > 0

  def self.mail_handler_preferred_body_part=(value)
    self[:mail_handler_preferred_body_part] = value
  end

  def self.issue_list_default_columns = self[:issue_list_default_columns]
  def self.issue_list_default_columns? = self[:issue_list_default_columns].to_i > 0

  def self.issue_list_default_columns=(value)
    self[:issue_list_default_columns] = value
  end

  def self.issue_list_default_totals = self[:issue_list_default_totals]
  def self.issue_list_default_totals? = self[:issue_list_default_totals].to_i > 0

  def self.issue_list_default_totals=(value)
    self[:issue_list_default_totals] = value
  end

  def self.related_issues_default_columns = self[:related_issues_default_columns]
  def self.related_issues_default_columns? = self[:related_issues_default_columns].to_i > 0

  def self.related_issues_default_columns=(value)
    self[:related_issues_default_columns] = value
  end

  def self.display_related_issues_table_headers = self[:display_related_issues_table_headers]
  def self.display_related_issues_table_headers? = self[:display_related_issues_table_headers].to_i > 0

  def self.display_related_issues_table_headers=(value)
    self[:display_related_issues_table_headers] = value
  end

  def self.display_subprojects_issues = self[:display_subprojects_issues]
  def self.display_subprojects_issues? = self[:display_subprojects_issues].to_i > 0

  def self.display_subprojects_issues=(value)
    self[:display_subprojects_issues] = value
  end

  def self.time_entry_list_defaults = self[:time_entry_list_defaults]
  def self.time_entry_list_defaults? = self[:time_entry_list_defaults].to_i > 0

  def self.time_entry_list_defaults=(value)
    self[:time_entry_list_defaults] = value
  end

  def self.project_list_display_type = self[:project_list_display_type]
  def self.project_list_display_type? = self[:project_list_display_type].to_i > 0

  def self.project_list_display_type=(value)
    self[:project_list_display_type] = value
  end

  def self.project_list_defaults = self[:project_list_defaults]
  def self.project_list_defaults? = self[:project_list_defaults].to_i > 0

  def self.project_list_defaults=(value)
    self[:project_list_defaults] = value
  end

  def self.default_project_query = self[:default_project_query]
  def self.default_project_query? = self[:default_project_query].to_i > 0

  def self.default_project_query=(value)
    self[:default_project_query] = value
  end

  def self.issue_done_ratio = self[:issue_done_ratio]
  def self.issue_done_ratio? = self[:issue_done_ratio].to_i > 0

  def self.issue_done_ratio=(value)
    self[:issue_done_ratio] = value
  end

  def self.issue_done_ratio_interval = self[:issue_done_ratio_interval]
  def self.issue_done_ratio_interval? = self[:issue_done_ratio_interval].to_i > 0

  def self.issue_done_ratio_interval=(value)
    self[:issue_done_ratio_interval] = value
  end

  def self.default_projects_public = self[:default_projects_public]
  def self.default_projects_public? = self[:default_projects_public].to_i > 0

  def self.default_projects_public=(value)
    self[:default_projects_public] = value
  end

  def self.default_projects_modules = self[:default_projects_modules]
  def self.default_projects_modules? = self[:default_projects_modules].to_i > 0

  def self.default_projects_modules=(value)
    self[:default_projects_modules] = value
  end

  def self.default_projects_tracker_ids = self[:default_projects_tracker_ids]
  def self.default_projects_tracker_ids? = self[:default_projects_tracker_ids].to_i > 0

  def self.default_projects_tracker_ids=(value)
    self[:default_projects_tracker_ids] = value
  end

  def self.new_project_user_role_id = self[:new_project_user_role_id]
  def self.new_project_user_role_id? = self[:new_project_user_role_id].to_i > 0

  def self.new_project_user_role_id=(value)
    self[:new_project_user_role_id] = value
  end

  def self.sequential_project_identifiers = self[:sequential_project_identifiers]
  def self.sequential_project_identifiers? = self[:sequential_project_identifiers].to_i > 0

  def self.sequential_project_identifiers=(value)
    self[:sequential_project_identifiers] = value
  end

  def self.default_users_hide_mail = self[:default_users_hide_mail]
  def self.default_users_hide_mail? = self[:default_users_hide_mail].to_i > 0

  def self.default_users_hide_mail=(value)
    self[:default_users_hide_mail] = value
  end

  def self.default_users_no_self_notified = self[:default_users_no_self_notified]
  def self.default_users_no_self_notified? = self[:default_users_no_self_notified].to_i > 0

  def self.default_users_no_self_notified=(value)
    self[:default_users_no_self_notified] = value
  end

  def self.default_users_time_zone = self[:default_users_time_zone]
  def self.default_users_time_zone? = self[:default_users_time_zone].to_i > 0

  def self.default_users_time_zone=(value)
    self[:default_users_time_zone] = value
  end

  def self.default_users_auto_watch_on = self[:default_users_auto_watch_on]
  def self.default_users_auto_watch_on? = self[:default_users_auto_watch_on].to_i > 0

  def self.default_users_auto_watch_on=(value)
    self[:default_users_auto_watch_on] = value
  end

  def self.repositories_encodings = self[:repositories_encodings]
  def self.repositories_encodings? = self[:repositories_encodings].to_i > 0

  def self.repositories_encodings=(value)
    self[:repositories_encodings] = value
  end

  def self.commit_logs_encoding = self[:commit_logs_encoding]
  def self.commit_logs_encoding? = self[:commit_logs_encoding].to_i > 0

  def self.commit_logs_encoding=(value)
    self[:commit_logs_encoding] = value
  end

  def self.commit_logs_formatting = self[:commit_logs_formatting]
  def self.commit_logs_formatting? = self[:commit_logs_formatting].to_i > 0

  def self.commit_logs_formatting=(value)
    self[:commit_logs_formatting] = value
  end

  def self.repository_log_display_limit = self[:repository_log_display_limit]
  def self.repository_log_display_limit? = self[:repository_log_display_limit].to_i > 0

  def self.repository_log_display_limit=(value)
    self[:repository_log_display_limit] = value
  end

  def self.ui_theme = self[:ui_theme]
  def self.ui_theme? = self[:ui_theme].to_i > 0

  def self.ui_theme=(value)
    self[:ui_theme] = value
  end

  def self.favicon = self[:favicon]
  def self.favicon? = self[:favicon].to_i > 0

  def self.favicon=(value)
    self[:favicon] = value
  end

  def self.emails_footer = self[:emails_footer]
  def self.emails_footer? = self[:emails_footer].to_i > 0

  def self.emails_footer=(value)
    self[:emails_footer] = value
  end

  def self.avatar_enabled = self[:avatar_enabled]
  def self.avatar_enabled? = self[:avatar_enabled].to_i > 0

  def self.avatar_enabled=(value)
    self[:avatar_enabled] = value
  end

  def self.gravatar_enabled = self[:gravatar_enabled]
  def self.gravatar_enabled? = self[:gravatar_enabled].to_i > 0

  def self.gravatar_enabled=(value)
    self[:gravatar_enabled] = value
  end

  def self.gravatar_default = self[:gravatar_default]
  def self.gravatar_default? = self[:gravatar_default].to_i > 0

  def self.gravatar_default=(value)
    self[:gravatar_default] = value
  end

  def self.start_of_week = self[:start_of_week]
  def self.start_of_week? = self[:start_of_week].to_i > 0

  def self.start_of_week=(value)
    self[:start_of_week] = value
  end

  def self.rest_api_enabled = self[:rest_api_enabled]
  def self.rest_api_enabled? = self[:rest_api_enabled].to_i > 0

  def self.rest_api_enabled=(value)
    self[:rest_api_enabled] = value
  end

  def self.jsonp_enabled = self[:jsonp_enabled]
  def self.jsonp_enabled? = self[:jsonp_enabled].to_i > 0

  def self.jsonp_enabled=(value)
    self[:jsonp_enabled] = value
  end

  def self.webhooks_enabled = self[:webhooks_enabled]
  def self.webhooks_enabled? = self[:webhooks_enabled].to_i > 0

  def self.webhooks_enabled=(value)
    self[:webhooks_enabled] = value
  end

  def self.default_notification_option = self[:default_notification_option]
  def self.default_notification_option? = self[:default_notification_option].to_i > 0

  def self.default_notification_option=(value)
    self[:default_notification_option] = value
  end

  def self.emails_header = self[:emails_header]
  def self.emails_header? = self[:emails_header].to_i > 0

  def self.emails_header=(value)
    self[:emails_header] = value
  end

  def self.thumbnails_enabled = self[:thumbnails_enabled]
  def self.thumbnails_enabled? = self[:thumbnails_enabled].to_i > 0

  def self.thumbnails_enabled=(value)
    self[:thumbnails_enabled] = value
  end

  def self.thumbnails_size = self[:thumbnails_size]
  def self.thumbnails_size? = self[:thumbnails_size].to_i > 0

  def self.thumbnails_size=(value)
    self[:thumbnails_size] = value
  end

  def self.non_working_week_days = self[:non_working_week_days]
  def self.non_working_week_days? = self[:non_working_week_days].to_i > 0

  def self.non_working_week_days=(value)
    self[:non_working_week_days] = value
  end

  def self.new_item_menu_tab = self[:new_item_menu_tab]
  def self.new_item_menu_tab? = self[:new_item_menu_tab].to_i > 0

  def self.new_item_menu_tab=(value)
    self[:new_item_menu_tab] = value
  end

  def self.timelog_required_fields = self[:timelog_required_fields]
  def self.timelog_required_fields? = self[:timelog_required_fields].to_i > 0

  def self.timelog_required_fields=(value)
    self[:timelog_required_fields] = value
  end

  def self.timelog_accept_0_hours = self[:timelog_accept_0_hours]
  def self.timelog_accept_0_hours? = self[:timelog_accept_0_hours].to_i > 0

  def self.timelog_accept_0_hours=(value)
    self[:timelog_accept_0_hours] = value
  end

  def self.timelog_max_hours_per_day = self[:timelog_max_hours_per_day]
  def self.timelog_max_hours_per_day? = self[:timelog_max_hours_per_day].to_i > 0

  def self.timelog_max_hours_per_day=(value)
    self[:timelog_max_hours_per_day] = value
  end

  def self.timelog_accept_future_dates = self[:timelog_accept_future_dates]
  def self.timelog_accept_future_dates? = self[:timelog_accept_future_dates].to_i > 0

  def self.timelog_accept_future_dates=(value)
    self[:timelog_accept_future_dates] = value
  end

  def self.timelog_accept_closed_issues = self[:timelog_accept_closed_issues]
  def self.timelog_accept_closed_issues? = self[:timelog_accept_closed_issues].to_i > 0

  def self.timelog_accept_closed_issues=(value)
    self[:timelog_accept_closed_issues] = value
  end

  def self.show_status_changes_in_mail_subject = self[:show_status_changes_in_mail_subject]
  def self.show_status_changes_in_mail_subject? = self[:show_status_changes_in_mail_subject].to_i > 0

  def self.show_status_changes_in_mail_subject=(value)
    self[:show_status_changes_in_mail_subject] = value
  end

  def self.wiki_tablesort_enabled = self[:wiki_tablesort_enabled]
  def self.wiki_tablesort_enabled? = self[:wiki_tablesort_enabled].to_i > 0

  def self.wiki_tablesort_enabled=(value)
    self[:wiki_tablesort_enabled] = value
  end

  def self.reactions_enabled = self[:reactions_enabled]
  def self.reactions_enabled? = self[:reactions_enabled].to_i > 0

  def self.reactions_enabled=(value)
    self[:reactions_enabled] = value
  end

  # Registers a setting, and defines its getter, predicate and setter unless
  # +accessors+ is false (the settings of config/settings.yml have theirs
  # written out above).
  # Then setting values can be read using: Setting.some_setting_name
  # or set using Setting.some_setting_name = "some value"
  def self.define_setting(name, options={}, accessors: true)
    available_settings[name.to_s] = options
    return unless accessors

    src = <<~END_SRC
      def self.#{name}
        self[:#{name}]
      end

      def self.#{name}?
        self[:#{name}].to_i > 0
      end

      def self.#{name}=(value)
        self[:#{name}] = value
      end
    END_SRC
    class_eval src, __FILE__, __LINE__
  end

  def self.load_available_settings
    YAML.load_file(Rails.root.join('config/settings.yml')).each do |name, options|
      define_setting name, options, accessors: false
    end
  end

  def self.load_plugin_settings
    Redmine::Plugin.all.each do |plugin|
      define_plugin_setting(plugin)
    end
  end

  load_available_settings
  load_plugin_settings

  private

  def force_utf8_strings(arg)
    if arg.is_a?(String)
      arg.dup.force_encoding('UTF-8')
    elsif arg.is_a?(Array)
      arg.map do |a|
        force_utf8_strings(a)
      end
    elsif arg.is_a?(Hash)
      arg = arg.dup
      arg.each do |k, v|
        arg[k] = force_utf8_strings(v)
      end
      arg
    else
      arg
    end
  end

  # Returns the Setting instance for the setting named name
  # (record found in database or new record with default value)
  def self.find_or_default(name)
    name = name.to_s
    raise "There's no setting named #{name}" unless available_settings.has_key?(name)

    setting = where(:name => name).order(:id => :desc).first
    unless setting
      setting = new
      setting.name = name
      setting.value = available_settings[name]['default']
    end
    setting
  end
  private_class_method :find_or_default
end
