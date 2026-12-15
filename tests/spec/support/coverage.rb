# Line coverage of the app across both test suites. Loaded first by RSpec (rails_helper) and Cucumber
# (support/env.rb). Each suite writes its result to coverage/ and SimpleCov merges them, so the report
# after running both covers RSpec + Cucumber together. Only app/ and lib/ count: offline data pipeline
# scripts (data/) and test code are not app code.
require "simplecov"
SimpleCov.command_name(defined?(Cucumber) ? "Cucumber" : "RSpec")
SimpleCov.start "rails" do
  cover "{app,lib}/**/*.rb"
  merge_timeout 3600
end
