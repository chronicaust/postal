# frozen_string_literal: true

# == Schema Information
#
# Table name: smtp_endpoints
#
#  id             :integer          not null, primary key
#  server_id      :integer
#  uuid           :string(255)
#  name           :string(255)
#  hostname       :string(255)
#  ssl_mode       :string(255)
#  port           :integer
#  error          :text(65535)
#  disabled_until :datetime
#  last_used_at   :datetime
#  created_at     :datetime
#  updated_at     :datetime
#

class SMTPEndpoint < ApplicationRecord

  include HasUUID

  belongs_to :server
  has_many :routes, as: :endpoint
  has_many :additional_route_endpoints, dependent: :destroy, as: :endpoint

  SSL_MODES = %w[None Auto STARTTLS TLS].freeze

  before_destroy :update_routes

  validates :routing_strategy, inclusion: { in: %w[mx_first direct] }
  validate do
    if routing_strategy == "direct" && !SMTPClient::Server.local_target?(hostname, port)
      errors.add(:hostname, "must be 127.0.0.1 on port 2526 for direct routing")
    end
  end

  validates :name, presence: true
  validates :hostname, presence: true, format: /\A[a-z0-9.-]*\z/
  validates :ssl_mode, inclusion: { in: SSL_MODES }
  validates :port, numericality: { only_integer: true, allow_blank: true }

  def description
    "#{name} (#{hostname})"
  end

  def mark_as_used
    update_column(:last_used_at, Time.now)
  end

  def update_routes
    routes.each { |r| r.update(endpoint: nil, mode: "Reject") }
  end

  def delivery_options(route, recipient)
    return { servers: [to_smtp_client_server] } if routing_strategy == "mx_first"

    # An invalid direct route must stay offline even after configuration drift.
    allowed = routing_strategy == "direct" && route.server_id == server_id &&
              route.name != "*" && route.description.casecmp?(recipient) &&
              ENV.fetch("POSTAL_LOCAL_ROUTES", "").split(",").include?("#{uuid}=#{recipient.downcase}")
    return unless allowed

    { direct: true, servers: [to_smtp_client_server] }
  end

  def to_smtp_client_server
    SMTPClient::Server.new(hostname, port: port || 25, ssl_mode: ssl_mode)
  end

end
