# frozen_string_literal: true

require "minitest"
require "rails_ai_gate/minitest"

RSpec.describe RailsAiGate::Assertions do
  let(:test_class) do
    Class.new do
      include Minitest::Assertions
      include RailsAiGate::Assertions

      attr_accessor :assertions
    end
  end
  let(:test) { test_class.new.tap { |test| test.assertions = 0 } }

  it "passes and fails with the policy" do
    user = User.create!
    with = { order_id: Order.create!(user_id: user.id).id, amount_cents: 900_00 }

    test.assert_approval_required RefundPolicy, :issue_refund, with:, actor: user, from: :support_lead
    test.assert_tool_denied RefundPolicy, :issue_refund, with:, actor: User.new, by_rule: :own_account
    expect { test.assert_tool_permitted RefundPolicy, :issue_refund, with:, actor: user }
      .to raise_error(Minitest::Assertion, /large_refund/)
  end
end
