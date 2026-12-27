class RefundPolicy < ApplicationAgentPolicy
  tool :issue_refund, side_effects: true

  rule :own_account do
    deny! "order belongs to another account" unless order.account_id == actor.account_id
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
