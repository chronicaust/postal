# frozen_string_literal: true

# One Diesel mailbox owns one exact, local-only route.
class HostedRecipient < ApplicationRecord
  class Conflict < StandardError; end

  DOMAIN = "dieselmail.app"
  UUID = /\A[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}\z/
  LOCAL = /\A[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)*\z/

  def self.reconcile(local:, tenant:, mailbox:, operation:)
    raise Conflict unless [tenant, mailbox].all? { |id| UUID.match?(id) }
    raise Conflict unless local.size <= 64 && LOCAL.match?(local) && %w[check reserve activate].include?(operation)

    with_destination do |domain, endpoint|
      recipient = find_or_initialize_by(address: "#{local}@#{DOMAIN}")
      recipient.reserve!(domain, local, tenant, mailbox, operation) if recipient.new_record?
      raise Conflict unless recipient.tenant == tenant && recipient.mailbox == mailbox

      recipient.ensure_route!(domain, endpoint, local, operation)
    end
  end

  def self.with_destination
    endpoint = SMTPEndpoint.find_by!(uuid: ENV.fetch("DIESEL_MAIL_ENDPOINT").downcase)
    domain = Domain.verified.where(name: DOMAIN).sole
    domain.with_lock do
      raise Conflict unless endpoint.direct_local? && endpoint.valid? && owns_domain?(endpoint, domain)
      raise Conflict if domain.routes.exists?(name: "*")

      yield domain, endpoint
    end
  end

  def self.owns_domain?(endpoint, domain)
    domain.verified? && domain.incoming? && domain.name == DOMAIN && !domain.use_for_any? &&
      domain.owner == endpoint.server
  end

  def reserve!(domain, local, tenant, mailbox, operation)
    raise Conflict if operation == "activate" || domain.routes.exists?(name: local)

    assign_attributes(tenant: tenant, mailbox: mailbox)
    save! if operation == "reserve"
  end

  def ensure_route!(domain, endpoint, local, operation)
    if route_id
      route = domain.routes.find(route_id)
      raise Conflict unless route.name == local && self.class.exact_route?(endpoint, route)
    elsif operation == "activate"
      raise Conflict if domain.routes.exists?(name: local)

      route = endpoint.server.routes.create!(domain: domain, name: local, mode: "Endpoint",
                                             endpoint: endpoint, spam_mode: "Quarantine")
      update!(route_id: route.id)
    elsif domain.routes.exists?(name: local)
      raise Conflict
    end
  end

  def self.exact_route?(endpoint, route)
    route.endpoint == endpoint && route.mode == "Endpoint" && route.server == endpoint.server &&
      route.additional_route_endpoints.empty?
  end

  def self.local_route?(route)
    route.endpoint.is_a?(SMTPEndpoint) && route.endpoint.direct_local? &&
      exists?(route_id: route.id, address: route.description.downcase)
  end

  def self.allowed?(endpoint, route, recipient)
    domain = route.domain
    if domain.name != DOMAIN
      return false unless endpoint.direct_local? && exact_route?(endpoint, route) && route.persisted? &&
                          domain.verified? && domain.incoming? && !domain.use_for_any? && domain.owner == endpoint.server

      binding = LocalMailBinding.find_by(managed: true, domain: domain.name, domain_id: domain.id,
                                         smtp_endpoint_id: endpoint.id, server_id: endpoint.server_id)
      return binding && exists?(tenant: binding.tenant, address: recipient.downcase, route_id: route.id)
    end

    endpoint.direct_local? && endpoint.uuid.present? && endpoint.uuid == ENV["DIESEL_MAIL_ENDPOINT"].to_s.downcase &&
      exact_route?(endpoint, route) && owns_domain?(endpoint, route.domain) && route.id.present? &&
      exists?(address: recipient.downcase, route_id: route.id)
  end
end
