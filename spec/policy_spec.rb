# frozen_string_literal: true

RSpec.describe RailsAiGate::Policy do
  let(:user) { User.create! }
  let(:order) { Order.create!(user_id: user.id) }

  it "lets the first rule that decides win and names it" do
    expect(RefundPolicy).to permit_tool(:issue_refund).with(order_id: order.id, amount_cents: 10_00).for(user)
                                                      .by_rule(:small_refund)
    expect(RefundPolicy).to require_approval_for(:issue_refund).with(order_id: order.id, amount_cents: 900_00)
                                                               .for(user).from(:support_lead)
    expect(RefundPolicy).to deny_tool(:issue_refund).with(order_id: order.id, amount_cents: 1).for(User.create!)
                                                    .by_rule(:own_account)
  end

  it "denies when no rule decides" do
    policy = Class.new(described_class) { rule(:shrug) { nil } }
    verdict = policy.evaluate(tool: :anything)
    expect(verdict).to be_denied
    expect(verdict.rule).to be_nil
  end

  it "denies when a rule raises, and leaves the error's message out" do
    errors = []
    RailsAiGate.config.on_error = ->(error, context) { errors << [error.class, context[:rule]] }

    verdict = RefundPolicy.evaluate(tool: :issue_refund, args: { order_id: 0, amount_cents: 1 }, actor: user)

    expect(verdict).to be_denied
    expect(verdict.reason).to eq("the rule raised ActiveRecord::RecordNotFound")
    expect(errors).to eq([[ActiveRecord::RecordNotFound, :own_account]])
  end

  it "denies an argument of the wrong type instead of guessing" do
    expect(RefundPolicy).to deny_tool(:issue_refund).with(order_id: order.id, amount_cents: "ten").for(user)
  end

  it "runs a parent's rules first and keeps the parent's tools to itself" do
    parent = Class.new(described_class) do
      rule(:signed_in) { deny! "sign in" if actor.nil? }
    end
    child = Class.new(parent) { rule(:rest) { allow! } }

    expect(child.evaluate(tool: :x).rule).to eq("signed_in")
    expect(child.evaluate(tool: :x, actor: user)).to be_allowed
    expect(Class.new(RefundPolicy).tools).to be_empty
  end

  it "refuses two rules with one name and two policies for one tool" do
    expect { Class.new(described_class) { 2.times { rule(:a) { allow! } } } }.to raise_error(ArgumentError)
    expect { Class.new(described_class) { tool :issue_refund } }.to raise_error(RailsAiGate::ConfigurationError)
  end

  it "explains a failed expectation" do
    matcher = permit_tool(:issue_refund).with(order_id: order.id, amount_cents: 900_00).for(user)
    expect(matcher.matches?(RefundPolicy)).to be(false)
    expect(matcher.failure_message).to include("approval_required by rule large_refund from support_lead")
  end
end
