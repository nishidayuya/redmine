# frozen_string_literal: true

# Connects the "pglite" adapter of wasmify-rails to the PGlite instance that
# wasm/src/redmine.sw.js registers as globalThis.redminePGlite.
#
# wasmify-rails passes every cell from JavaScript to Ruby one by one, and lets
# PGlite parse the values into JavaScript objects first, which turns timestamps
# into strings that Rails cannot read back. Instead, the JavaScript side returns
# the result as one JSON string with the values as PostgreSQL prints them, the
# way the pg gem does, and Rails casts them with its own types.

require 'json'
require 'active_record/connection_adapters/pglite_adapter'

ActiveRecord::ConnectionAdapters.register(
  'pglite',
  'ActiveRecord::ConnectionAdapters::PGliteAdapter',
  'active_record/connection_adapters/pglite_adapter'
)

module RedmineWasm
  # A result of a query, with the interface of PG::Result that the
  # PostgreSQL adapter of Active Record uses.
  class PGliteResult
    include Enumerable

    def initialize(result)
      @fields = result['fields']
      @rows = result['rows']
      @affected_rows = result['affectedRows'].to_i
    end

    def map_types!(_map) = self
    def values = @rows
    def fields = @fields.map(&:first)
    def ftype(index) = @fields[index][1]
    def fmod(_index) = -1
    def cmd_tuples = @affected_rows
    def ntuples = @rows.size
    def nfields = @fields.size
    def clear; end

    def each
      names = fields
      @rows.each do |row|
        yield names.zip(row).to_h
      end
    end
  end

  # Replaces how ExternalInterface of wasmify-rails sends a query to PGlite, and
  # adds the methods of PG::Connection that Active Record calls.
  module PGliteQuery
    def raw_query(sql, params)
      json = JS.global[:redminePGlite].query(sql, JSON.generate(params)).await.to_s
      @last_result = PGliteResult.new(JSON.parse(json))
    rescue JS::Error => e
      raise PG::Error, e.message
    end

    def status = PG::CONNECTION_OK

    # ExternalInterface keeps the prepared statements as SQL strings rather
    # than preparing them in PGlite.
    def close_prepared(name)
      @prepared_statements_map.delete(name)
    end
  end

  module PGliteAdapter
    # Lets the statement pool forget a statement with close_prepared above,
    # rather than with DEALLOCATE, which PGlite would reject.
    def supports_close_prepared? = true
  end
end

PG::CONNECTION_OK = 0 unless defined?(PG::CONNECTION_OK)

# Decoder of the text form of PostgreSQL arrays, such as '{a,"b c",NULL}',
# which the PostgreSQL adapter uses to read the columns of indexes. It stands
# in for the one of the pg gem, which is not available.
module PG
  module TextDecoder
    class Array
      def initialize(**_options); end

      def decode(string, _tuple = nil, _field = nil)
        return nil if string.nil?

        value, = parse(string, 0)
        value
      end

      private

      # Parses the array starting at string[index], which is "{", and returns
      # the array and the index after its closing "}".
      def parse(string, index)
        elements = []
        index += 1
        until string[index] == '}'
          case string[index]
          when ','
            index += 1
          when '{'
            element, index = parse(string, index)
            elements << element
          when '"'
            element = +''
            index += 1
            until string[index] == '"'
              index += 1 if string[index] == '\\'
              element << string[index]
              index += 1
            end
            elements << element
            index += 1
          else
            element = string[index..][/\A[^,}]*/]
            elements << (element == 'NULL' ? nil : element)
            index += element.size
          end
        end
        [elements, index + 1]
      end
    end
  end
end
ActiveRecord::ConnectionAdapters::PGliteAdapter::ExternalInterface.prepend(RedmineWasm::PGliteQuery)
ActiveRecord::ConnectionAdapters::PGliteAdapter.prepend(RedmineWasm::PGliteAdapter)
