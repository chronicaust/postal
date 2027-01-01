# frozen_string_literal: true

require "rails_helper"

RSpec.describe DieselController, type: :controller do
  let!(:legacy) { create(:server, permalink: SecureRandom.uuid) }
  let!(:dedicated) { create(:server, permalink: SecureRandom.uuid) }
  let!(:binding_record) do
    LocalMailBinding.create!(tenant: SecureRandom.uuid, domain: "mail.example.test",
                             organization_id: dedicated.organization_id, server_id: dedicated.id)
  end

  before do
    allow(controller).to receive(:verify_password).and_return(true)
  end

  def identifiers(server)
    domain = create(:domain, owner: server)
    { server: { id: server.id, permalink: server.permalink }, domain: { id: domain.id } }
  end

  it "denies legacy callers dedicated messages, credentials and server mutations" do
    ids = identifiers(dedicated)
    post :get_message, params: ids.merge(message: { id: 1 })
    expect(response).to have_http_status(:not_found)
    get :get_server, params: ids
    expect(response).to have_http_status(:not_found)
    patch :update_server, params: ids
    expect(response).to have_http_status(:not_found)
    delete :delete_server, params: ids
    expect(response).to have_http_status(:not_found)
    expect(dedicated.reload.deleted_at).to be_nil
  end

  it "rejects both a moved bound server and an unbound server in a dedicated organization" do
    dedicated.update_column(:organization_id, legacy.organization_id)
    get :get_server, params: identifiers(dedicated)
    expect(response).to have_http_status(:not_found)
    legacy.update_column(:organization_id, binding_record.organization_id)
    get :get_server, params: identifiers(legacy)
    expect(response).to have_http_status(:not_found)
  end

  it "matches the account and domain for legacy servers outside the first organization" do
    binding_record.update!(server_id: nil)
    server = create(:server, permalink: SecureRandom.uuid)
    ids = identifiers(server)
    patch :update_server, params: ids
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("permalink")).to eq(server.permalink)
    get :get_server, params: ids.deep_merge(server: { permalink: legacy.permalink })
    expect(response).to have_http_status(:not_found)
    get :get_server, params: ids.merge(domain: identifiers(legacy)[:domain])
    expect(response).to have_http_status(:not_found)
  end

  it "accepts legacy ID-only updates but never returns credentials for them" do
    patch :update_server, params: { server: { id: legacy.id } }
    expect(response).to have_http_status(:no_content)
    patch :update_server, params: { server: { id: dedicated.id } }
    expect(response).to have_http_status(:not_found)
  end

  it "permits cleanup after the last domain has been removed" do
    expect(legacy.domains).to be_empty
    allow_any_instance_of(Server).to receive(:destroy).and_return(true)
    delete :delete_server, params: { server: { id: legacy.id, permalink: legacy.permalink }, domain: { id: 123 } }
    expect(response).to have_http_status(:no_content)
  end

  it "blocks creation for a bound domain or a dedicated first organization" do
    post :create_server, params: { domain: { name: "MAIL.EXAMPLE.TEST" } }
    expect(response).to have_http_status(:not_found)
    binding_record.update!(organization_id: legacy.organization_id)
    post :create_server, params: { domain: { name: "another.test" } }
    expect(response).to have_http_status(:not_found)
  end
end
