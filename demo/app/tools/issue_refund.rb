class IssueRefund < RubyLLM::Tool
  description "Refunds an order"
  parameter :order_id, type: :integer
  parameter :amount_cents, type: :integer

  # The fake payment provider is a table with a unique idempotency_key. The
  # same key never pays twice, as with Stripe or Adyen.
  def execute(order_id:, amount_cents:, tool_call:)
    refund = Refund.create_or_find_by!(idempotency_key: tool_call.id) do |new_refund|
      new_refund.assign_attributes(order_id:, amount_cents:, process_id: Process.pid)
    end
    "Refunded #{refund.amount_cents} cents for order #{refund.order_id}"
  end
end
