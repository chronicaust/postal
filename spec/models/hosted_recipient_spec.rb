# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HostedRecipient do
  let(:endpoint) { create(:smtp_endpoint, routing_strategy: 'direct', hostname: '127.0.0.1', port: 2526) }
  let(:domain) { create(:domain, owner: endpoint.server, name: 'dieselmail.app') }
  let(:attributes) { { local: 'team', tenant: SecureRandom.uuid, mailbox: SecureRandom.uuid } }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:[]).with('DIESEL_MAIL_ENDPOINT').and_return(endpoint.uuid.upcase)
    allow(ENV).to receive(:fetch).with('DIESEL_MAIL_ENDPOINT').and_return(endpoint.uuid.upcase)
    domain
  end

  it 'reserves once, requires matching ownership and activates only the requested route' do
    2.times { described_class.reconcile(**attributes, operation: 'reserve') }
    expect(domain.routes).to be_empty
    expect do
      described_class.reconcile(**attributes.merge(tenant: SecureRandom.uuid), operation: 'activate')
    end.to raise_error(HostedRecipient::Conflict)
    2.times { described_class.reconcile(**attributes, operation: 'activate') }
    route = domain.routes.reload.sole
    route.update!(spam_mode: "Mark")
    client = SMTPServer::Client.new("192.0.2.1")
    client.handle("HELO test.example.com")
    client.handle("MAIL FROM: test@example.com")
    expect(client.handle("RCPT TO: team+tag@dieselmail.app")).to start_with("550")
    expect(client.handle("RCPT TO: team@dieselmail.app")).to eq("250 OK")
    expect(endpoint.delivery_options(route, 'team@dieselmail.app')).to include(direct: true)
    expect(endpoint.delivery_options(route, 'other@dieselmail.app')).to be_nil
    route.update!(name: "new", endpoint: create(:http_endpoint, server: endpoint.server))
    expect(client.handle("RCPT TO: new+tag@dieselmail.app")).to eq("250 OK")
  end

  it 'preserves an existing recipient' do
    route = endpoint.server.routes.create!(domain: domain, name: 'team', mode: 'Endpoint', endpoint: endpoint,
                                           spam_mode: 'Quarantine')
    expect { described_class.reconcile(**attributes, operation: 'reserve') }.to raise_error(HostedRecipient::Conflict)
    expect(route.reload.endpoint).to eq(endpoint)
  end
end

RSpec.describe 'Hosted recipient authorization', type: :request do
  it 'rejects unauthenticated requests and permits a read-only availability check with the global key' do
    key = SecureRandom.hex
    endpoint = create(:smtp_endpoint, routing_strategy: 'direct', hostname: '127.0.0.1', port: 2526)
    create(:domain, owner: endpoint.server, name: 'dieselmail.app')
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('DIESEL_MAIL_ROUTE_KEY').and_return(key)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('DIESEL_MAIL_ENDPOINT').and_return(endpoint.uuid.upcase)
    path = '/diesel/hosted_recipients'
    data = { local: 'team', tenant: SecureRandom.uuid, mailbox: SecureRandom.uuid, operation: 'check' }
    post path, params: data, as: :json
    expect(response).to have_http_status(:unauthorized)
    post path, params: data, as: :json, headers: { 'Authorization' => "Bearer #{key}" }
    expect(response).to have_http_status(:no_content)
    expect(HostedRecipient.count).to eq(0)
  end
end
