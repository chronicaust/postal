# frozen_string_literal: true

class MailDomainsController < ActionController::API
  def create
    response.headers["Cache-Control"] = "no-store"
    key = ENV["DIESEL_MAIL_MANAGEMENT_KEY"].to_s
    return head :unauthorized unless key.bytesize >= 32 && key != ENV["DIESEL_MAIL_ROUTE_KEY"] &&
                                     ActiveSupport::SecurityUtils.secure_compare(request.authorization.to_s, "Bearer #{key}")

    fields = request.request_parameters.slice("tenant", "domain", "local_parts")
    return head :bad_request unless fields["tenant"].is_a?(String) && fields["domain"].is_a?(String) &&
                                    fields["local_parts"].is_a?(Array) && fields["local_parts"].all?(String)

    fields["owner_id"] = Integer(ENV.fetch("DIESEL_MAIL_OWNER_ID"))
    render json: LocalMailInventory.new(fields, managed: true).reconcile
  rescue LocalMailInventory::Conflict, ActiveRecord::RecordNotUnique, ActiveRecord::RecordNotFound, ActiveRecord::RecordInvalid
    head :conflict
  end
end
