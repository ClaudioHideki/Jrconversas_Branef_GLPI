#!/usr/bin/env bash
set -euo pipefail

# Keep the ordinary CI schema artifacts on the existing release branches.
if [[ "${GITHUB_REF_NAME:-}" != "codex/branef-sentiment-report-parity" && "${GITHUB_REF_NAME:-}" != "codex/branef-supervisao-n3" && "${GITHUB_REF_NAME:-}" != "codex/branef-resolver-planejado-n3" && "${GITHUB_REF_NAME:-}" != "codex/branef-relatorios-telefonia" ]]; then
  exec bundle exec rails db:migrate
fi

# The Branef acceptance run may migrate its disposable database without exporting it.
exec bundle exec rails runner '
  raise "Expected disposable CI database" unless Rails.env.test? && ActiveRecord::Base.connection_db_config.database.end_with?("_test")
  migrations = ActiveRecord::MigrationContext.new(Rails.root.join("db/migrate"))
  migrations.migrate
  raise "Pending migrations after CI setup" if migrations.needs_migration?
'
