# frozen_string_literal: true

class AddSmtpRoutingStrategy < ActiveRecord::Migration[7.0]
  def change
    add_column :smtp_endpoints, :routing_strategy, :string, null: false, default: "mx_first"
  end
end
