# frozen_string_literal: true

class CreateLocalMailBindings < ActiveRecord::Migration[7.0]
  def change
    create_table :local_mail_bindings do |t|
      t.string :tenant, :domain, null: false
      t.integer :organization_id, :server_id, :domain_id, :smtp_endpoint_id
      t.index :tenant, unique: true
      t.index :domain, unique: true
    end
  end
end
