# Run using bin/ci. Matches the checks in .github/workflows/ci.yml.
CI.run do
  step "Setup", "bin/setup --skip-server"
  step "Style: Ruby", "bin/rubocop"
  step "Security: Gem audit", "bin/bundler-audit check --update"
  step "Security: JavaScript audit", "npm audit"
  step "Security: Brakeman code analysis", "bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error"
  step "Frontend: Types", "npm run typecheck"
  step "Frontend: Tests", "npm test"
  step "Frontend: Build", "npm run build"
  step "Database: Test preparation", "env RAILS_ENV=test bin/rails db:prepare"
  step "Rails: Autoloading", "env RAILS_ENV=test bin/rails zeitwerk:check"
  step "Tests: RSpec", "bundle exec rspec"
  step "Assets: Production", "env RAILS_ENV=production SECRET_KEY_BASE_DUMMY=1 SKIP_YARN_INSTALL=1 bin/rails assets:precompile"
end
