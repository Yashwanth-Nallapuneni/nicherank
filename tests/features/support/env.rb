# Cucumber setup: Rails + Capybara (rack_test, no JS) + transactional cleanup per scenario.
# cucumber-rails assumes features/ sits at the Rails root; ours is under tests/.
require_relative "../../spec/support/coverage" # first, so SimpleCov sees the app load
ENV["RAILS_ROOT"] ||= File.expand_path("../../..", __dir__)
ENV["RAILS_ENV"] ||= "test"
require_relative "../../../config/environment"
require_relative "../../spec/support/test_database" # guard + schema before cucumber-rails connects
require "cucumber/rails"
require "cucumber/rspec/doubles" # allow/stub in steps (semantic search stubs the embedding API)
require_relative "../../spec/support/ranking_helpers"
require_relative "../../spec/support/embedding_helpers"

ActionController::Base.allow_rescue = false
DatabaseCleaner.strategy = :transaction
Cucumber::Rails::Database.javascript_strategy = :truncation

World(RankingHelpers, EmbeddingHelpers)
