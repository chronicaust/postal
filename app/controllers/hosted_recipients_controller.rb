# frozen_string_literal: true

# The server-wide key only grants per-recipient provisioning.
class HostedRecipientsController < ActionController::API
  include ActionController::Cookies

  def create
    return head :unauthorized unless authorized?

    fields = params.permit(:local, :tenant, :mailbox, :operation).to_h.symbolize_keys
    return head :bad_request unless fields.size == 4 && fields.values.all?(String)

    HostedRecipient.reconcile(**fields)
    head :no_content
  rescue HostedRecipient::Conflict, ActiveRecord::ActiveRecordError, KeyError
    head :conflict
  end

  private

  def authorized?
    key = ENV["DIESEL_MAIL_ROUTE_KEY"].to_s
    key.bytesize >= 32 && ActiveSupport::SecurityUtils.secure_compare(request.authorization.to_s, "Bearer #{key}")
  end
end
