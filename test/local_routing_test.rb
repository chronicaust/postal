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

  def test_other_ports_prefer_mx_even_with_a_stale_direct_setting
    mx = Struct.new(:endpoints).new(["recipient-mx"])
    [25, 465, 587, 2525, 2527].each do |port|
      target = SMTPClient::Server.new("relay.example.test", port: port)
      assert target.prefer_mx?("direct")
      sender = Sender.new("example.test", servers: [target])
      sender.available = true
      sender.mx = [mx]
      assert_equal "recipient-mx", sender.start
    end

    local = SMTPClient::Server.new("127.0.0.1", port: 2526)
    assert local.prefer_mx?("mx_first")
    refute local.prefer_mx?("direct")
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

require "net/smtp"
require "logger"
require_relative "../app/senders/send_result"

class LocalRejectionTest < Minitest::Test
  class RejectingEndpoint
    attr_reader :recipients

    def send_message(_bytes, _sender, recipients)
      @recipients = recipients
      raise Net::SMTPFatalError.new(Net::SMTP::Response.parse("550 5.1.1 unknown recipient\r\n"))
    end

    def reset_smtp_session
    end

    def smtp_client
      nil
    end
  end

  def test_permanent_recipient_rejection_is_never_forwarded
    sender = LocalRoutingTest::Sender.new("tenant.test", direct: true)
    endpoint = RejectingEndpoint.new
    sender.instance_variable_set(:@current_endpoint, endpoint)
    sender.instance_variable_set(:@logger, Logger.new(nil))
    result = sender.send(:send_message_to_smtp_client, "fixture", "sender@example.test", "unknown@tenant.test")
    assert_equal ["unknown@tenant.test"], endpoint.recipients
    assert_equal "HardFail", result.type
    refute result.retry
    assert_nil sender.attempt
  end
end

require_relative "../app/lib/message_dequeuer/base"
require_relative "../app/lib/message_dequeuer/state"
require_relative "../app/lib/message_dequeuer/incoming_message_processor"

class LocalBatchTest < Minitest::Test
  Message = Struct.new(:endpoint, :recipient_domain, :rcpt_to)
  QueueEntry = Struct.new(:message)

  def setup
    @state = MessageDequeuer::State.new
    @sent = []
    sent = @sent
    sender = Object.new
    sender.define_singleton_method(:send_message) do |message|
      sent << message.rcpt_to
      SendResult.new { |result| result.type = "Sent" }
    end
    @state.define_singleton_method(:sender_for) { |*| sender }
    @endpoint = Class.new do
      def delivery_options(_route, recipient)
        { direct: true } if recipient == "dispatch@tenant.test"
      end
    end
    MessageDequeuer.const_set(:SMTPEndpoint, @endpoint)
  end

  def teardown
    MessageDequeuer.send(:remove_const, :SMTPEndpoint)
  end

  def deliver(recipient)
    entry = QueueEntry.new(Message.new(@endpoint.new, "tenant.test", recipient))
    processor = MessageDequeuer::IncomingMessageProcessor.new(entry, logger: Logger.new(nil), state: @state)
    processor.send(:send_message_to_sender)
    processor.instance_variable_get(:@result)
  end

  def test_tag_rejection_does_not_block_approved_recipient
    rejection = deliver("dispatch+tag@tenant.test")
    assert_equal "HardFail", rejection.type
    refute rejection.retry
    refute rejection.connect_error
    assert rejection.suppress_bounce
    assert_nil @state.send_result
    assert_equal "Sent", deliver("dispatch@tenant.test").type
    assert_equal ["dispatch@tenant.test"], @sent
  end

  def test_cached_outage_only_applies_to_approved_recipients
    outage = SendResult.new { |result| result.retry = true }
    @state.send_result = outage
    assert_equal "HardFail", deliver("dispatch+tag@tenant.test").type
    assert_same outage, deliver("dispatch@tenant.test")
    assert_empty @sent
  end
end
