# frozen_string_literal: true

RSpec.describe RailsGate do
  let(:user) { User.create! }
  let(:lead) { User.create!(role: "support_lead") }
  let(:order) { Order.create!(user_id: user.id) }

  def refund(cents, **)
    described_class.check!(tool: :issue_refund, args: { order_id: order.id, amount_cents: cents }, actor: user, **)
  end

  def pending(cents = 900_00, **)
    refund(cents, **)
  rescue RailsGate::ApprovalRequired => e
    e.approval
  end

  def outcomes = RailsGate::Decision.in_order.pluck(:outcome)

  it "allows, and records the rule and the actor" do
    expect(refund(10_00)).to eq(:allowed)
    expect(RailsGate::Decision.last).to have_attributes(
      outcome: "allowed", tool: "issue_refund", policy: "RefundPolicy", rule: "small_refund",
      actor: user, actor_label: "User##{user.id}"
    )
  end

  it "denies a tool without a policy" do
    expect { described_class.check!(tool: :drop_tables) }.to raise_error(RailsGate::Denied, /no policy covers/)
    expect(outcomes).to eq(["denied"])
  end

  it "names the rule in the error" do
    order.update!(user_id: 0)
    expect { refund(1) }.to raise_error(RailsGate::Denied, /RefundPolicy#own_account.*another account/)
  end

  it "asks once, then runs once after approval" do
    approval = pending
    expect(pending).to eq(approval)

    approval.approve!(by: lead, note: "checked")
    expect(refund(900_00)).to eq(:allowed)
    expect(outcomes).to eq(%w[approval_requested approval_granted allowed])
    expect(RailsGate::Decision.in_order.last).to have_attributes(approver: lead, approval_id: approval.id.to_s)

    expect(pending).not_to eq(approval)
  end

  it "does not stretch an approval to other arguments or another actor" do
    pending.approve!(by: lead)

    expect { refund(900_01) }.to raise_error(RailsGate::ApprovalRequired)
    other = User.create!
    order.update!(user_id: other.id)
    expect do
      described_class.check!(tool: :issue_refund, args: { order_id: order.id, amount_cents: 900_00 }, actor: other)
    end.to raise_error(RailsGate::ApprovalRequired)
  end

  it "checks the policy again after approval" do
    pending.approve!(by: lead)
    order.update!(user_id: 0)
    expect { refund(900_00) }.to raise_error(RailsGate::Denied, /own_account/)
  end

  it "keeps a rejection for the same call id" do
    pending(call_id: "a").reject!(by: lead, note: "duplicate")
    expect { refund(900_00, call_id: "a") }.to raise_error(RailsGate::Denied, /approval rejected: duplicate/)
    expect(RailsGate::Decision.in_order.last.reason).to eq("approval rejected: duplicate")
    expect { refund(900_00, call_id: "b") }.to raise_error(RailsGate::ApprovalRequired)
  end

  it "only lets the named role decide" do
    approval = pending
    expect { approval.approve!(by: user) }.to raise_error(RailsGate::NotAuthorized, /support_lead/)
    expect { approval.approve!(by: "someone") }.to raise_error(RailsGate::NotAuthorized)
    expect { approval.approve!(by: nil) }.to raise_error(ArgumentError)
    expect(approval.reload).to be_pending
  end

  it "takes one decision per approval, also from a stale copy" do
    approval = pending
    stale = RailsGate::Approval.find(approval.id)
    approval.reject!(by: lead)
    expect { stale.approve!(by: lead) }.to raise_error(RailsGate::AlreadyDecided, /rejected/)
    expect(outcomes).to eq(%w[approval_requested approval_rejected])
  end

  it "expires" do
    approval = pending(call_id: "a")
    approval.update_columns(expires_at: 1.minute.ago)

    expect(RailsGate::Approval.pending).to be_empty
    expect { approval.approve!(by: lead) }.to raise_error(RailsGate::AlreadyDecided, /expired/)
    expect { refund(900_00, call_id: "a") }.to raise_error(RailsGate::Denied, /approval expired/)
    expect(outcomes).to eq(%w[approval_requested approval_expired denied])
  end

  it "expires overdue approvals in bulk" do
    pending.update_columns(expires_at: 1.minute.ago)
    expect(RailsGate::Approval.expire_overdue!).to eq(1)
    expect(RailsGate::Approval.expire_overdue!).to eq(0)
  end

  it "lets one of several processes use an approval" do
    pending.approve!(by: lead)
    user_id = user.id
    args = { order_id: order.id, amount_cents: 900_00 }

    results = Array.new(5) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.authorize(tool: :issue_refund, args:, actor: User.find(user_id)).outcome
        end
      end
    end.map(&:value)

    expect(results.count(:allowed)).to eq(1)
    expect(RailsGate::Decision.verify_chain!).to eq(RailsGate::Decision.count)
  end

  it "opens one approval when several processes ask at once" do
    user_id = user.id
    args = { order_id: order.id, amount_cents: 900_00 }
    ids = Array.new(5) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.authorize(tool: :issue_refund, args:, actor: User.find(user_id)).approval.id
        end
      end
    end.map(&:value)

    expect(ids.uniq.size).to eq(1)
  end

  it "hides redacted arguments everywhere but still tells calls apart" do
    described_class.config.redact :iban
    policy = Class.new(RailsGate::Policy) do
      tool :pay
      rule(:ask) { require_approval! }
    end
    first = described_class.authorize(tool: :pay, args: { to: { iban: "DE1" } }).approval
    second = described_class.authorize(tool: :pay, args: { to: { iban: "DE2" } }).approval

    expect(policy.tools).to include("pay")
    expect(first).not_to eq(second)
    expect(first.args).to eq("to" => { "iban" => "[FILTERED]" })
    expect(RailsGate::Decision.pluck(:args_json).join).not_to include("DE1")
  end

  it "tells hooks about new approvals, and survives one that fails" do
    seen = []
    errors = []
    described_class.config.on_error = ->(error, _) { errors << error.message }
    described_class.on_approval_requested { raise "Slack is down" }
    described_class.on_approval_requested { |approval| seen << approval.id }

    expect(seen).to eq([pending.id])
    expect(errors).to eq(["Slack is down"])
  end

  it "enqueues the resume job once the decision is committed" do
    job = stub_const("ResumeJob", Class.new { def self.perform_later(approval) = (@seen ||= []) << approval.status })
    described_class.config.resume_job = "ResumeJob"
    pending.approve!(by: lead)
    pending(800_00).reject!(by: lead)
    expect(job.instance_variable_get(:@seen)).to eq(%w[approved rejected])
  end
end
