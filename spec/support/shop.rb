# frozen_string_literal: true

class User < ActiveRecord::Base; end

class Order < ActiveRecord::Base; end
class Ticket < ActiveRecord::Base; end

class RefundPolicy < RailsAiGate::Policy
  tool :issue_refund, side_effects: true

  rule :own_account do
    deny! "order belongs to another account" unless order.user_id == actor.id
  end

  rule :small_refund do
    allow! if args[:amount_cents].between?(1, 50_00)
  end

  rule :large_refund do
    require_approval! from: :support_lead, expires_in: 4.hours
  end

  private

  def order = Order.find(args[:order_id])
end

class LookupPolicy < RailsAiGate::Policy
  tool :lookup_order
  rule(:anyone) { allow! }
end

class IssueRefund < RubyLLM::Tool
  description "Refunds an order"
  parameter :order_id, type: :integer
  parameter :amount_cents, type: :integer

  def self.runs = (@runs ||= [])

  def execute(order_id:, amount_cents:, tool_call:)
    raise ArgumentError, "no idempotency key" if tool_call.id.blank?

    self.class.runs << [order_id, amount_cents]
    "Refunded #{amount_cents}"
  end
end

class LookupOrder < RubyLLM::Tool
  description "Finds an order"

  def execute(order_id:) = "Order #{order_id}"
end

class DropTables < RubyLLM::Tool
  description "Has no policy"

  def execute = raise("this must never run")
end
