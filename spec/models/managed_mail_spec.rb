# frozen_string_literal: true

require "rails_helper"

RSpec.describe LocalMailInventory do
  it "checks DNS before provisioning exact recipients and reuses the dedicated server key" do
    owner = create(:user)
    fields = { "owner_id" => owner.id, "domain" => "example.net", "tenant" => SecureRandom.uuid, "local_parts" => %w[team jane] }
    allow_any_instance_of(Server).to receive(:provision_database).and_return(false)
    allow_any_instance_of(Domain).to receive(:verify_with_dns).and_return(false)
    inventory = described_class.new(fields, managed: true)
    expect(inventory.reconcile[:status]).to eq("pending_dns")
    domain = Domain.find_by!(name: fields["domain"])
    expect(domain.routes).to be_empty
    domain.mark_as_verified
    result = inventory.reconcile
    expect(result[:api_key]).to be_present
    expect(inventory.reconcile).to eq(result)
    expect(domain.owner.credentials.where(type: "API").count).to eq(1)
    route = domain.routes.find_by!(name: "team")
    expect(route.endpoint.delivery_options(route, "team@example.net")[:direct]).to be(true)
    expect(route.endpoint.delivery_options(route, "other@example.net")).to be_nil
    route.destroy!
    expect(inventory.reconcile).to eq(result)
    replacement = domain.routes.find_by!(name: "team")
    expect(replacement.endpoint.delivery_options(replacement, "team@example.net")[:direct]).to be(true)
    other = described_class.new(fields.merge("tenant" => SecureRandom.uuid), managed: true)
    expect { other.reconcile }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
