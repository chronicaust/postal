# frozen_string_literal: true

require "minitest/autorun"
require "securerandom"
require_relative "../app/lib/local_mail_inventory"

class LocalMailInventoryTest < Minitest::Test
  def test_exact_inventory_only
    manifest = { "tenant" => SecureRandom.uuid, "domain" => "tenant.test", "owner_id" => 1,
                 "local_parts" => %w[desk dispatch] }
    assert LocalMailInventory.new(manifest)
    [{ "tenant" => "x" }, { "domain" => "*.test" }, { "local_parts" => ["*"] },
     { "local_parts" => ["user@other.test"] }, { "local_parts" => ["__returnpath__"] },
     { "local_parts" => [] }, { "owner_id" => nil }].each do |changes|
      assert_raises(LocalMailInventory::Conflict) { LocalMailInventory.new(manifest.merge(changes)) }
    end
  end
end
