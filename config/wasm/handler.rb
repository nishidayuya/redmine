# frozen_string_literal: true

# Passes requests from wasm/src/worker.js to Redmine and the responses back.
#
# Requests and responses cross between JavaScript and Ruby as JSON strings,
# with the bodies encoded in Base64, so that binary bodies such as uploaded
# files and images survive the trip.

require 'base64'
require 'json'
require 'stringio'

module RedmineWasm
  module Handler
    module_function

    # Takes a JSON string with "method", "url", "scriptName", "headers" (an
    # array of name and value pairs) and "body" (Base64 or null), and returns
    # a JSON string with "status", "headers" (an array of name and value pairs)
    # and "body" (Base64).
    def call(request_json)
      request = JSON.parse(request_json.to_s)
      status, headers, body = Rails.application.call(rack_env(request))
      JSON.generate(
        status: status,
        headers: response_headers(headers),
        body: Base64.strict_encode64(read_body(body))
      )
    end

    def rack_env(request)
      uri = URI(request['url'])
      script_name = request['scriptName'].to_s
      input = request['body'] ? Base64.decode64(request['body']) : +''
      env = Rack::MockRequest.env_for(
        uri.to_s,
        :method => request['method'],
        :input => StringIO.new(input.b),
        'SCRIPT_NAME' => script_name,
        'PATH_INFO' => uri.path.delete_prefix(script_name).then {|path| path.empty? ? '/' : path},
        'HTTPS' => uri.scheme == 'https' ? 'on' : 'off'
      )
      request['headers'].each do |name, value|
        key = name.upcase.tr('-', '_')
        case key
        when 'CONTENT_TYPE', 'CONTENT_LENGTH'
          env[key] = value
        else
          env["HTTP_#{key}"] = value
        end
      end
      env['CONTENT_LENGTH'] = input.bytesize.to_s
      env
    end

    def response_headers(headers)
      headers.flat_map do |name, value|
        Array(value).flat_map {|v| v.to_s.split("\n")}.map {|v| [name, v]}
      end
    end

    def read_body(body)
      buffer = +''.b
      body.each {|part| buffer << part.b}
      buffer
    ensure
      body.close if body.respond_to?(:close)
    end
  end
end
