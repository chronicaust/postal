# frozen_string_literal: true

class ManageLocalMailBindings < ActiveRecord::Migration[7.0]
  def change
    add_column :local_mail_bindings, :managed, :boolean, default: false, null: false
    add_column :local_mail_bindings, :credential_id, :integer
  end
end
