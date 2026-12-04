# frozen_string_literal: true

class BindBranefEntryProtocol < ActiveRecord::Migration[7.1]
  def change
    add_column :jrc_sd_branef_attendances, :protocol_challenge_digest, :string, limit: 64
    add_index(
      :jrc_sd_branef_attendances, :protocol_challenge_digest,
      unique: true, where: 'protocol_challenge_digest IS NOT NULL', name: 'idx_branef_attendance_protocol_challenge'
    )
  end
end
