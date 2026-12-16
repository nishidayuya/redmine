# frozen_string_literal: true

# Environment for running Redmine on ruby.wasm in a web browser, built by
# "rake redmine:wasm:build" and served by public/wasm/redmine.html. See
# wasm/README.md.

require_relative 'production'

Rails.application.configure do
  config.enable_reloading = false

  # Loading every file on boot takes long on ruby.wasm, and nothing benefits
  # from it: there is a single process with a single thread.
  config.eager_load = false

  config.assume_ssl = false
  config.force_ssl = false

  config.log_tags = []
  config.log_level = ENV['DEBUG'] == '1' ? :debug : :info
  config.logger = ActiveSupport::TaggedLogging.new(ActiveSupport::Logger.new($stdout))

  if ENV['DEBUG'] == '1'
    config.consider_all_requests_local = true
  end

  config.cache_store = :memory_store

  # There are no threads and no background processes.
  config.active_job.queue_adapter = :inline

  # There is no network: build emails but do not deliver them.
  config.action_mailer.delivery_method = :test
  config.action_mailer.perform_deliveries = false

  # Assets are precompiled into public/assets before packing.
  config.assets.redmine_detect_update = false
  config.public_file_server.enabled = true

  # The application only ever runs in the browser of its user, so a fixed secret
  # does not protect anything that a per-build one would.
  config.secret_key_base = 'redmine-on-wasm'
end
