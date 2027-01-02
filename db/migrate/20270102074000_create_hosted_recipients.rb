# frozen_string_literal: true

class CreateHostedRecipients < ActiveRecord::Migration[7.0]
  def change
    create_table :hosted_recipients do |t|
      t.string :address, :tenant, :mailbox, null: false
      t.integer :route_id
      t.index :address, unique: true
      t.index :mailbox, unique: true
      t.index :route_id, unique: true
    end
  end
end
