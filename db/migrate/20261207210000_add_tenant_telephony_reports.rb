class AddTenantTelephonyReports < ActiveRecord::Migration[7.1]
  def change
    add_column :telephony_integrations, :reports_enabled, :boolean, default: false, null: false
    add_column :telephony_integrations, :cdr_date_format, :string, default: 'dmy', null: false
    add_column :telephony_integrations, :cdr_timezone, :string, default: 'UTC', null: false
    add_column :telephony_integrations, :report_extensions, :jsonb, default: [], null: false
    add_column :telephony_integrations, :report_diagnostic, :jsonb, default: {}, null: false
    create_table :telephony_reports do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.references :account_user, null: false, foreign_key: { on_delete: :cascade }
      t.string :state, null: false, default: 'queued'
      t.string :fingerprint, null: false
      t.jsonb :selection, null: false, default: {}
      t.jsonb :result, null: false, default: {}
      t.string :error_code
      t.datetime :expires_at, null: false
      t.timestamps
    end
    add_index :telephony_reports, [:account_id, :fingerprint, :state], name: 'index_telephony_reports_scope'
  end
end
