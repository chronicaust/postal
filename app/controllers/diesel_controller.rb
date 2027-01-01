class DieselController < ApplicationController
  skip_before_action :verify_authenticity_token, only: [:create_server, :update_server, :delete_server, :get_server, :get_message]
  skip_before_action :login_required
  before_action :verify_password
  before_action :load_legacy_organization, only: :create_server
  before_action :load_legacy_server, except: :create_server

  def create_server
    return head :not_found if LocalMailBinding.exists?(domain: domain_params[:name].to_s.strip.downcase)

    @server = @org.servers.build(server_params.except(:id))
    @server.privacy_mode = false
    @server.log_smtp_data = false
    @server.allow_sender = true
    @server.spam_threshold = 3.0
    @server.spam_failure_threshold = 20.0
    if @server.save
      @domain = @server.domains.build(
        domain_params.except(:id).merge(
          verification_method: "DNS",
          verified_at: Time.now
        )
      )
      if @domain.save
        @credential = @server.credentials.create(
          name: @server.permalink,
          type: "SMTP"
        )

        @webhook = @server.webhooks.create(
          name: "Diesel",
          url: "https://dieseltms.com/postal/inbound/#{@server.permalink}",
          # encoding: "BodyAsJSON",
          # format: "Hash",
          all_events: true,
          enabled: true,
          sign: true
        )

      # @http_endpoint = @server.http_endpoints.create(
        #   name: "Diesel",
        #   url: "https://dieseltms.com/postal/inbound/#{@server.permalink}",
        #   encoding: "BodyAsJSON",
        #   format: "Hash",
        #   strip_replies: true,
        #   include_attachments: true,
        #   timeout: 20
        # )

        @smtp_endpoint = @server.smtp_endpoints.create(
          name: "Diesel",
          hostname: "postal.dieseltms.com",
          ssl_mode: "Auto",
          port: 2525
        )

        @route = @server.routes.create(
          domain_id: @domain.id,
          endpoint_id: @smtp_endpoint.id,
          endpoint_type: "SMTPEndpoint",
          name: "*",
          spam_mode: "Quarantine",
          mode: "Endpoint"
        )

        render json: @server.as_json(include: [:domains, :credentials, :webhooks, :smtp_endpoints, :routes])
      else
        render json: { error: "Failed to create domain. Please check the domain name and try again." }, status: :unprocessable_entity
      end
    else
      render json: { error: "Failed to create server. Please check the server details and try again." }, status: :unprocessable_entity
    end
  end

  def update_server
    return head :no_content unless server_params[:permalink].present? && params.dig(:domain, :id).present?

    get_server
  end

  def delete_server
    @server.destroy
  end

  def get_server
    return head :not_found unless @server.domains.exists?(id: domain_params[:id])

    render json: @server.as_json(include: [:domains, :credentials, :webhooks, :smtp_endpoints, :routes])
  end

  def get_message
    msg = @server.message_db.message(message_params[:id].to_i)
    hsh = {}
    hsh[:message_id] = msg.message_id
    hsh[:in_reply_to] = msg.headers["in-reply-to"]
    hsh[:thread_id] = msg.headers["x-diesel-thread-id"]
    hsh[:body] = msg.html_body
    hsh[:attachments] = msg.attachments.map do |attachment|
      content = attachment.decoded
      {
        filename: attachment.filename,
        content_type: attachment.mime_type,
        size: content.bytesize,
        data: Base64.strict_encode64(content)
      }
    end
    hsh[:threat] = msg.threat
    hsh[:spam] = msg.spam
    hsh[:from] = msg.mail_from
    hsh[:to] = msg.rcpt_to
    hsh[:status] = msg.status
    hsh[:headers] = msg.headers
    hsh[:hkeys] = msg.headers.keys
    render json: hsh.as_json
  end

  private

  # Legacy creation has always used the first organization. Never fall through
  # to a different tenant if that organization belongs to local provisioning.
  def load_legacy_organization
    @org = Organization.first
    head :not_found if @org.nil? || LocalMailBinding.exists?(organization_id: @org.id)
  end

  def load_legacy_server
    # Diesel creates legacy servers with the account UUID as their permalink.
    # Existing servers can move organizations, but inventory resources are private.
    bound_servers = LocalMailBinding.where.not(server_id: nil).select(:server_id)
    bound_organizations = LocalMailBinding.where.not(organization_id: nil).select(:organization_id)
    @server = Server.where.not(id: bound_servers)
                    .where.not(organization_id: bound_organizations)
                    .find_by(id: server_params[:id])
    return head :not_found unless @server
    return head :not_found unless /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/.match?(@server.permalink)

    # Older Diesel versions supplied only a server ID for message access and
    # cleanup. Check the account identifier whenever the client provides it.
    if server_params.key?(:permalink) && server_params[:permalink] != @server.permalink
      return head :not_found
    end

    domain_id = params.dig(:domain, :id)
    if domain_id.present? && @server.domains.exists? && !@server.domains.exists?(id: domain_id)
      head :not_found
    end
  end

  def message_params
    @message_params ||=
      params.
        require(:message).
        permit(:id)
  end

  def server_params
    @server_params ||=
      params.
        require(:server).
        permit(
          :id, # account.postal_server_id
          :name, # account.name
          :permalink, # account.id
          :mode # "Live"
        )
  end

  def domain_params
    @domain_params ||= params.require(:domain).permit(:id, :name)
  end

  def verify_password
    return if %w[23.122.17.161 34.197.0.215 127.0.0.1 129.80.149.205].include?(request.remote_ip) && params[:password] == ENV['DIESEL_PASS']

    render json: { error: "Unauthorized" }, status: :unauthorized
  end

end
