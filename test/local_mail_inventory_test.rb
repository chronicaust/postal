# frozen_string_literal: true

require "minitest/autorun"
require "securerandom"
require_relative "../app/lib/local_mail_inventory"

class LocalMailInventoryTest < Minitest::Test
  def test_reserved_domains_fail_before_creating_a_binding
    dns = Struct.new(:return_path_domain, :route_domain, :custom_return_path_prefix)
                .new("return.postal.test", "route.postal.test", "rp")
    %w[return.postal.test route.postal.test rp.tenant.test].each do |domain|
      manifest = { "tenant" => SecureRandom.uuid, "domain" => domain, "owner_id" => 1, "local_parts" => ["desk"] }
      assert_raises(LocalMailInventory::Conflict) { LocalMailInventory.new(manifest).reconcile(dns: dns) }
    end
  end

  def test_conflicting_spam_policy_stops_reconciliation
    manifest = { "tenant" => SecureRandom.uuid, "domain" => "tenant.test", "owner_id" => 1, "local_parts" => ["desk"] }
    inventory = LocalMailInventory.new(manifest)
    route = Struct.new(:server, :name, :mode, :endpoint, :spam_mode, :additional_route_endpoints)
    %w[Mark Fail].each do |policy|
      domain = Struct.new(:routes).new([route.new(:server, "desk", "Endpoint", :local, policy, [])])
      assert_raises(LocalMailInventory::Conflict) { inventory.send(:reconcile_routes, :server, domain, :local) }
    end
  end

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
