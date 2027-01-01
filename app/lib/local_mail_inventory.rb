# frozen_string_literal: true

# Only the Postal operator supplies the manifest. Never adopt an existing
# resource by display name, permalink or an address supplied by a tenant.
class LocalMailInventory
  class Conflict < StandardError; end

  def initialize(manifest)
    @tenant = manifest.fetch("tenant")
    @domain = manifest.fetch("domain")
    @owner_id = manifest.fetch("owner_id")
    @names = manifest.fetch("local_parts")
    raise Conflict unless /\A[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}\z/.match?(@tenant)
    raise Conflict unless /\A(?=.{1,253}\z)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/.match?(@domain)
    raise Conflict unless @owner_id.is_a?(Integer) && @owner_id.positive?
    raise Conflict unless @names.is_a?(Array) && @names.size.between?(1, 1000) && @names.uniq == @names
    raise Conflict unless @names.all? { |name| /\A(?=.{1,64}\z)[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)*\z/.match?(name) }
  end

  def reconcile(dns: Postal::Config.dns)
    # SMTP consumes these names before ordinary route lookup.
    reserved = [dns.return_path_domain, dns.route_domain].map { |name| name.to_s.downcase }
    raise Conflict if reserved.include?(@domain) || @domain.start_with?("#{dns.custom_return_path_prefix.to_s.downcase}.")

    binding = LocalMailBinding.transaction do
      record = LocalMailBinding.find_or_create_by!(tenant: @tenant, domain: @domain)
      record.lock!
      raise Conflict if Domain.verified.where(name: @domain).where.not(id: record.domain_id).exists?

      server_for(record)
      record
    end
    # Commit server identity before DNS work. Server creation also provisions
    # its message database and must not repeat on a failed DNS check.
    binding.with_lock do
      raise Conflict if Domain.verified.where(name: @domain).where.not(id: binding.domain_id).exists?
      server = server_for(binding)
      domain = if binding.domain_id
                 server.domains.find(binding.domain_id)
               else
                 server.domains.create!(name: @domain, verification_method: "DNS", use_for_any: false)
               end
      raise Conflict unless domain.name == @domain && !domain.use_for_any?
      endpoint = if binding.smtp_endpoint_id
                   server.smtp_endpoints.find(binding.smtp_endpoint_id)
                 else
                   server.smtp_endpoints.create!(name: "Local Postfix", routing_strategy: "direct",
                                                 hostname: "127.0.0.1", port: 2526, ssl_mode: "None")
                 end
      raise Conflict unless endpoint.routing_strategy == "direct" && endpoint.valid?
      binding.update!(domain_id: domain.id, smtp_endpoint_id: endpoint.id)
      report = { organization: server.organization.uuid, server: server.uuid, endpoint: endpoint.uuid,
                 verification: domain.dns_verification_string, spf: domain.spf_record,
                 dkim_name: domain.dkim_record_name, dkim: domain.dkim_record }
      next report.merge(status: "pending_dns") unless domain.verified? || domain.verify_with_dns

      approved = ENV.fetch("POSTAL_LOCAL_ROUTES", "").split(",")
      next report.merge(status: "pending_allowlist") unless @names.all? { |name| approved.include?("#{endpoint.uuid}=#{name}@#{@domain}") }

      reconcile_routes(server, domain, endpoint)
      report.merge(status: "ready")
    end
  end

  private

  def create_organization(slug)
    owner = User.find(@owner_id)
    organization = Organization.create!(owner: owner, name: slug, permalink: slug)
    organization.organization_users.create!(user: owner, admin: true, all_servers: true)
    organization
  end

  def server_for(binding)
    slug = "diesel-#{@tenant}"
    organization = if binding.organization_id
                     Organization.present.find(binding.organization_id)
                   else
                     create_organization(slug)
                   end
    raise Conflict if organization.owner_id != @owner_id || organization.suspended?
    server = if binding.server_id
               organization.servers.present.find(binding.server_id)
             else
               organization.servers.create!(name: "Diesel Mail", permalink: "diesel-mail", mode: "Live")
             end
    raise Conflict if server.suspended? || server.mode != "Live"
    binding.update!(organization_id: organization.id, server_id: server.id)
    server
  end

  def reconcile_routes(server, domain, endpoint)
    domain.routes.each do |route|
      raise Conflict unless route.server == server && @names.include?(route.name) &&
                            route.mode == "Endpoint" && route.endpoint == endpoint &&
                            route.spam_mode == "Quarantine" && route.additional_route_endpoints.empty?
    end
    @names.each do |name|
      server.routes.find_or_create_by!(domain: domain, name: name) do |route|
        route.mode = "Endpoint"
        route.endpoint = endpoint
        route.spam_mode = "Quarantine"
      end
    end
  end
end
