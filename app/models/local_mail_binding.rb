# frozen_string_literal: true

class LocalMailBinding < ApplicationRecord
  attr_readonly :tenant, :domain
end
