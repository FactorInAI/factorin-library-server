Rails.application.configure do
  config.enable_reloading = false
  config.cache_classes = true
  config.consider_all_requests_local = true
  config.active_support.deprecation = :stderr
  config.active_record.maintain_test_schema = true
  # A test posts a form without its authenticity token (TestHost#sign_in).
  config.action_controller.allow_forgery_protection = false
  # Nothing cached, so the sign-in's rate limit counts nothing and a suite
  # that signs in many times is never throttled.
  config.cache_store = :null_store
  # Mail is kept in ActionMailer::Base.deliveries for a test to read.
  config.action_mailer.delivery_method = :test
  config.action_mailer.perform_deliveries = true
end
