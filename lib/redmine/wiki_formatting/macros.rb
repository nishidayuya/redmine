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
  module WikiFormatting
    module Macros
      module Definitions
        # Returns true if +name+ is the name of an existing macro
        def macro_exists?(name)
          Redmine::WikiFormatting::Macros.available_macros.key?(name.to_sym)
        end

        def exec_macro(name, obj, args, text, options={})
          macro_options = Redmine::WikiFormatting::Macros.available_macros[name.to_sym]
          return unless macro_options

          if options[:inline_attachments] == false
            Redmine::WikiFormatting::Macros.inline_attachments = false
          else
            Redmine::WikiFormatting::Macros.inline_attachments = true
          end

          method_name = "macro_#{name}"
          unless macro_options[:parse_args] == false
            args = split_macro_args(args)
          end

          begin
            if macro_options[:accepts_text]
              send(method_name, obj, args, text)
            elsif text
              raise t(:error_macro_does_not_accept_block)
            else
              send(method_name, obj, args)
            end
          rescue => e
            %|<div class="flash error">#{::I18n.t(:error_can_not_execute_macro_html, :name => ::ERB::Util.h(name), :error => ::ERB::Util.h(e.to_s))}</div>|.html_safe
          end
        end

        def extract_macro_options(args, *keys)
          options = {}
          while args.last.to_s.strip =~ %r{^(.+?)\=(.+)$} && keys.include?($1.downcase.to_sym)
            options[$1.downcase.to_sym] = $2.gsub(/^"(.*)"$/, '\1')
            args.pop
          end
          return [args, options]
        end

        # Splits the arguments by commas that are not within double quotes,
        # scanning the string only once to avoid quadratic time on long input
        def split_macro_args(args)
          # A comma is outside double quotes when an even number of them follows it
          quotes_after = args.count('"')
          values = [+'']
          args.split(/(\s*,\s*)/).each_with_index do |token, i|
            if i.even?
              quotes_after -= token.count('"')
              values.last << token
            elsif quotes_after.even?
              values << +''
            else
              values.last << token
            end
          end
          values.pop while values.last == ''
          values.map {|v| v.gsub(/^"(.*)"$/, '\1').gsub('""', '"')}
        end

        def current_project(obj)
          @project || (obj.is_a?(Project) && obj) || (obj.respond_to?(:project) && obj.project)
        end
      end

      @@available_macros = {}
      @@inline_attachments = true
      mattr_accessor :available_macros
      mattr_accessor :inline_attachments

      class << self
        # Plugins can use this method to define new macros:
        #
        #   Redmine::WikiFormatting::Macros.register do
        #     desc "This is my macro"
        #     macro :my_macro do |obj, args|
        #       "My macro output"
        #     end
        #
        #     desc "This is my macro that accepts a block of text"
        #     macro :my_macro do |obj, args, text|
        #       "My macro output"
        #     end
        #   end
        def register(&block)
          class_eval(&block) if block
        end

        # Defines a new macro with the given name, options and block.
        #
        # Options:
        # * :desc - A description of the macro
        # * :parse_args => false - Disables arguments parsing (the whole arguments
        #   string is passed to the macro)
        # * :sections => true - Headings in the macro output are sections of the
        #   page and get section edit links (eg. the block of text is part of the page)
        #
        # Macro blocks accept 2 or 3 arguments:
        # * obj: the object that is rendered (eg. an Issue, a WikiContent...)
        # * args: macro arguments
        # * text: the block of text given to the macro (should be present only if the
        #   macro accepts a block of text). text is a String or nil if the macro is
        #   invoked without a block of text.
        #
        # Examples:
        # By default, when the macro is invoked, the comma separated list of arguments
        # is split and passed to the macro block as an array. If no argument is given
        # the macro will be invoked with an empty array:
        #
        #   macro :my_macro do |obj, args|
        #     # args is an array
        #     # and this macro do not accept a block of text
        #   end
        #
        # You can disable arguments spliting with the :parse_args => false option. In
        # this case, the full string of arguments is passed to the macro:
        #
        #   macro :my_macro, :parse_args => false do |obj, args|
        #     # args is a string
        #   end
        #
        # Macro can optionally accept a block of text:
        #
        #   macro :my_macro do |obj, args, text|
        #     # this macro accepts a block of text
        #   end
        #
        # Macros are invoked in formatted text using double curly brackets. Arguments
        # must be enclosed in parenthesis if any. A new line after the macro name or the
        # arguments starts the block of text that will be passe to the macro (invoking
        # a macro that do not accept a block of text with some text will fail).
        # Examples:
        #
        #   No arguments:
        #   {{my_macro}}
        #
        #   With arguments:
        #   {{my_macro(arg1, arg2)}}
        #
        #   With a block of text:
        #   {{my_macro
        #   multiple lines
        #   of text
        #   }}
        #
        #   With arguments and a block of text
        #   {{my_macro(arg1, arg2)
        #   multiple lines
        #   of text
        #   }}
        #
        # If a block of text is given, the closing tag }} must be at the start of a new line.
        def macro(name, options={}, &block)
          options.assert_valid_keys(:desc, :parse_args, :sections)
          unless /\A\w+\z/.match?(name.to_s)
            raise "Invalid macro name: #{name} (only 0-9, A-Z, a-z and _ characters are accepted)"
          end
          unless block
            raise "Can not create a macro without a block!"
          end

          name = name.to_s.downcase.to_sym
          register_macro(name, options.merge(:accepts_text => block.arity == 3))
          Definitions.send :define_method, "macro_#{name}", &block
        end

        # Registers the macro +name+, whose method macro_<name> is defined in
        # Definitions, with the description set by desc. The builtin macros
        # are registered this way rather than by macro, whose define_method
        # with the given block Spinel does not compile.
        # Options:
        # * :accepts_text - the macro takes a block of text as a third argument
        # * see macro for the others
        def register_macro(name, options={})
          available_macros[name.to_sym] = {:desc => @@desc || ''}.merge(options)
          @@desc = nil
        end

        # Sets description for the next macro to be defined
        def desc(txt)
          @@desc = txt
        end
      end

      # Builtin macros
      desc "Sample macro."
      register_macro :hello_world, :accepts_text => true
      module Definitions
        def macro_hello_world(obj, args, text)
          h(
            "Hello world! Object: #{obj.class.name}, " +
            (args.empty? ? "Called with no argument" : "Arguments: #{args.join(', ')}") +
            " and " + (text.present? ? "a #{text.size} bytes long block of text." : "no block of text.")
          )
        end
      end

      desc "Displays a list of all available macros, including description if available."
      register_macro :macro_list
      module Definitions
        def macro_macro_list(obj, args)
          out = String.new.html_safe
          Redmine::WikiFormatting::Macros.available_macros.each do |macro, options|
            out << content_tag('dt', content_tag('code', macro.to_s))
            out << content_tag('dd', content_tag('pre', options[:desc]))
          end
          content_tag('dl', out)
        end
      end

      desc "Inserts of collapsed block of text. Examples:\n\n" +
             "{{collapse\nThis is a block of text that is collapsed by default.\nIt can be expanded by clicking a link.\n}}\n\n" +
             "{{collapse(View details...)\nWith custom link text.\n}}"
      register_macro :collapse, :sections => true, :accepts_text => true
      module Definitions
        def macro_collapse(obj, args, text)
          html_id = "collapse-#{Redmine::Utils.random_hex(4)}"
          show_label = args[0] || l(:button_show)
          hide_label = args[1] || args[0] || l(:button_hide)
          js = "$('##{html_id}-show, ##{html_id}-hide').toggle(); $('##{html_id}').fadeToggle(150);"
          out = String.new.html_safe
          out << link_to_function(sprite_icon('angle-right', show_label, rtl: true), js, :id => "#{html_id}-show", :class => 'icon icon-collapsed collapsible')
          out <<
            link_to_function(
              sprite_icon('angle-down', hide_label), js,
              :id => "#{html_id}-hide",
              :class => 'icon icon-expanded collapsible',
              :style => 'display:none;'
            )
          out <<
            content_tag(
              'div',
              textilizable(text, :object => obj, :headings => false,
                           :inline_attachments => Redmine::WikiFormatting::Macros.inline_attachments),
              :id => html_id, :class => 'collapsed-text',
              :style => 'display:none;'
            )
          out
        end
      end

      desc "Displays a clickable thumbnail of an attached image.\n" +
             "Default size is 200 pixels. Examples:\n\n" +
             "{{thumbnail(image.png)}}\n" +
             "{{thumbnail(image.png, size=300, title=Thumbnail)}} -- with custom title and size"
      register_macro :thumbnail
      module Definitions
        def macro_thumbnail(obj, args)
          args, options = extract_macro_options(args, :size, :title)
          filename = args.first
          raise t(:error_filename_required) unless filename.present?

          size = options[:size]
          raise t(:error_invalid_size_parameter) unless size.nil? || /^\d+$/.match?(size)

          size = size.to_i
          size = 200 unless size > 0

          container = obj.is_a?(Journal) ? obj.journalized : obj
          attachments = container.attachments if container.respond_to?(:attachments)
          if (controller_path == 'previews' || action_name == 'preview') && @attachments.present?
            attachments = (attachments.to_a + @attachments).compact
          end
          if attachments.present? && (attachment = Attachment.latest_attach(attachments, filename))
            title = options[:title] || attachment.title
            thumbnail_url =
              url_for(:controller => 'attachments', :action => 'thumbnail',
                      :id => attachment, :size => size, :only_path => @only_path)
            image_url =
              url_for(:controller => 'attachments', :action => 'show',
                      :id => attachment, :only_path => @only_path)
            img = image_tag(thumbnail_url, :alt => attachment.filename)
            link_to(img, image_url, :class => 'thumbnail', :title => title)
          else
            raise t(:error_attachment_not_found, :name => filename)
          end
        end
      end

      desc "Displays an issue link including additional information. Examples:\n\n" +
             "{{issue(123)}}                              -- Issue #123: Enhance macro capabilities\n" +
             "{{issue(123, project=true)}}                -- Andromeda - Issue #123: Enhance macro capabilities\n" +
             "{{issue(123, tracker=false)}}               -- #123: Enhance macro capabilities\n" +
             "{{issue(123, subject=false, project=true)}} -- Andromeda - Issue #123\n"
      register_macro :issue
      module Definitions
        def macro_issue(obj, args)
          args, options = extract_macro_options(args, :project, :subject, :tracker)
          id = args.first
          issue = Issue.visible.find_by(id: id)

          if issue
            # remove invalid options
            options.delete_if {|k, v| v != 'true' && v != 'false'}

            # turn string values into boolean
            options.each do |k, v|
              options[k] = v == 'true'
            end

            link_to_issue(issue, options)
          else
            # Fall back to regular issue link format to indicate, that there
            # should have been something.
            "##{id}"
          end
        end
      end
    end
  end
end
