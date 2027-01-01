# frozen_string_literal: true

require "ipaddr"

module SMTPClient
  class Server
    LOCAL_POSTFIX_PORT = 2526

    attr_reader :hostname
    attr_reader :port
    attr_accessor :ssl_mode

    def self.local_target?(hostname, port)
      hostname == "127.0.0.1" && port == LOCAL_POSTFIX_PORT
    end

    def prefer_mx?(routing_strategy)
      port != LOCAL_POSTFIX_PORT || routing_strategy == "mx_first"
    end

    def direct_endpoints
      return [] unless self.class.local_target?(hostname, port)

      [Endpoint.new(self, hostname)]
    end

    def initialize(hostname, port: 25, ssl_mode: SSLModes::AUTO)
      @hostname = hostname
      @port = port
      @ssl_mode = ssl_mode
    end

    # Return all IP addresses for this server by resolving its hostname.
    # IPv6 addresses will be returned first.
    #
    # @return [Array<SMTPClient::Endpoint>]
    def endpoints
      # Literal addresses are never DNS names or a general-purpose relay.
      return [] if hostname.match?(/\A[0-9.]+\z/) || hostname.include?(":")

      ips = []

      DNSResolver.local.aaaa(@hostname).each do |ip|
        ips << Endpoint.new(self, ip)
      end

      DNSResolver.local.a(@hostname).each do |ip|
        ips << Endpoint.new(self, ip)
      end

      ips.reject do |endpoint|
        ip = IPAddr.new(endpoint.ip_address).native
        ip.loopback? || ip.to_i.zero? || ip.link_local?
      end
    end

  end
end
