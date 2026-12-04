# frozen_string_literal: true

class CreateBranefNativeInputs < ActiveRecord::Migration[7.1]
  def change
    create_table :jrc_sd_branef_native_inputs, id: false do |t|
      t.bigint :message_id, primary_key: true
      t.bigint :channel_id, null: false
      t.string :source_digest, limit: 64, null: false
      t.datetime :provider_time, null: false
      t.string :route_digest, limit: 64, null: false
      t.index %i[channel_id source_digest], unique: true
    end
    add_foreign_key :jrc_sd_branef_native_inputs, :messages, column: :message_id, on_delete: :cascade
  end
end
