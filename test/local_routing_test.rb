# frozen_string_literal: true

require "minitest/autorun"
require "securerandom"
require_relative "../app/lib/smtp_client/ssl_modes"
require_relative "../app/lib/smtp_client/endpoint"
require_relative "../app/lib/smtp_client/server"
require_relative "../app/senders/base_sender"
require_relative "../app/senders/smtp_sender"

class LocalRoutingTest < Minitest::Test
  class Sender < SMTPSender
    attr_accessor :available, :mx
    attr_reader :attempt

    def resolve_mx_records_for_domain
      mx || raise("unexpected DNS")
    end

    def connect_to_endpoint(endpoint)
      @attempt = endpoint
      available
    end
  end

  def direct(host, port)
    Sender.new("example.test", direct: true, servers: [SMTPClient::Server.new(host, port: port)])
  end

  def test_direct_without_mx_or_fallback
    sender = direct("127.0.0.1", 2526)
    refute sender.start
    assert_equal "127.0.0.1", sender.attempt.ip_address
    sender.available = true
    assert_equal 2526, sender.start.server.port
  end

  def test_rejects_loop_and_unapproved_hosts
    refute direct("127.0.0.1", 2525).start
    refute direct("::1", 2526).start
    refute direct("localhost", 2526).start
    refute Sender.new("example.test", direct: true, servers: []).start
    assert_empty SMTPClient::Server.new("127.0.0.1").endpoints
  end

  def test_primary_skip
    server = Struct.new(:endpoints)
    sender = Sender.new("example.test")
    sender.available = true
    sender.mx = [server.new(["primary"]), server.new(["secondary"])]
    assert_equal "secondary", sender.start
    sender.mx.pop
    assert_equal "primary", sender.start
  end
end
