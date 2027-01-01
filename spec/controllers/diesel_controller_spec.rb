# frozen_string_literal: true

require "rails_helper"

RSpec.describe DieselController, type: :controller do
  let!(:legacy) { create(:server) }
  let!(:dedicated) { create(:server) }
  let!(:binding_record) do
    LocalMailBinding.create!(tenant: SecureRandom.uuid, domain: "mail.example.test",
                             organization_id: dedicated.organization_id, server_id: dedicated.id)
  end

  before do
    allow(controller).to receive(:verify_password).and_return(true)
  end

  it "denies legacy callers access to dedicated messages, credentials and server mutations" do
    ids = { server: { id: dedicated.id } }
    post :get_message, params: ids.merge(message: { id: 1 })
    expect(response).to have_http_status(:not_found)
    get :get_server, params: ids.merge(domain: { id: 1 })
    expect(response).to have_http_status(:not_found)
    patch :update_server, params: ids
    expect(response).to have_http_status(:not_found)
    delete :delete_server, params: ids
    expect(response).to have_http_status(:not_found)
    expect(dedicated.reload.deleted_at).to be_nil
  end

  it "rejects a bound server even within the legacy organization" do
    dedicated.update_column(:organization_id, legacy.organization_id)
    post :get_message, params: { server: { id: dedicated.id }, message: { id: 1 } }
    expect(response).to have_http_status(:not_found)
  end

  it "keeps legacy servers accessible while a binding is incomplete" do
    binding_record.update!(server_id: nil)
    patch :update_server, params: { server: { id: legacy.id } }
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
