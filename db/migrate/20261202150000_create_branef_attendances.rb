# frozen_string_literal: true

class CreateBranefAttendances < ActiveRecord::Migration[7.1]
  def change
    create_table :jrc_sd_branef_attendances do |table|
      table.references :conversation, null: false, foreign_key: { on_delete: :cascade }
      table.bigint :first_message_id, null: false
      table.bigint :last_message_id
      table.datetime :closed_at
      table.references :account_user, foreign_key: { on_delete: :nullify }
      table.jsonb :resolution, default: {}, null: false
      table.text :transcript
      table.string :state, default: 'open', null: false
      table.string :error_code
      table.bigint :remote_id
      table.timestamps

      table.index [:conversation_id, :first_message_id], unique: true, name: 'idx_branef_attendance_first_message'
      table.index :conversation_id, unique: true, where: 'closed_at IS NULL', name: 'idx_branef_attendance_open'
    end
  end
end
