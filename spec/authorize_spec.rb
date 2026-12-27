# frozen_string_literal: true

RSpec.describe RailsAiGate do
  let(:user) { User.create! }
  let(:lead) { User.create!(role: "support_lead") }
  let(:order) { Order.create!(user_id: user.id) }

  def refund(cents, call_id: "call-1", **)
    described_class.check!(tool: :issue_refund, args: { order_id: order.id, amount_cents: cents }, actor: user,
                           call_id:, **)
  end

  def perform(cents = 10_00, call_id: "call-1", &)
    described_class.perform!(tool: :issue_refund, args: { order_id: order.id, amount_cents: cents }, actor: user,
                             call_id:, &)
  end

  def pending(cents = 900_00, **)
    refund(cents, **)
  rescue RailsAiGate::ApprovalRequired => e
    e.approval
  end

  def outcomes = RailsAiGate::Decision.in_order.pluck(:outcome)

  it "allows, and records the rule and the actor" do
    expect(refund(10_00)).to eq(:allowed)
    expect(RailsAiGate::Decision.last).to have_attributes(
      outcome: "allowed", tool: "issue_refund", policy: "RefundPolicy", rule: "small_refund",
      actor: user, actor_label: "User##{user.id}"
    )
  end

  it "denies a tool without a policy" do
    expect { described_class.check!(tool: :drop_tables) }.to raise_error(RailsAiGate::Denied, /no policy covers/)
    expect(outcomes).to eq(["denied"])
  end

  it "names the rule in the error" do
    order.update!(user_id: 0)
    expect { refund(1) }.to raise_error(RailsAiGate::Denied, /RefundPolicy#own_account.*another account/)
  end

  it "asks once, then runs once after approval" do
    approval = pending
    expect(pending).to eq(approval)

    approval.approve!(by: lead, note: "checked")
    expect(refund(900_00)).to eq(:allowed)
    expect(outcomes).to eq(%w[approval_requested approval_granted allowed])
    expect(RailsAiGate::Decision.in_order.last).to have_attributes(approver: lead, approval_id: approval.id.to_s)

    expect { refund(900_00) }.to raise_error(RailsAiGate::Denied, /already started/)
    expect(pending(call_id: "call-2")).not_to eq(approval)
  end

  it "runs an approved call without a call id once, then asks again" do
    Class.new(RailsAiGate::Policy) do
      tool :export
      rule(:ask) { require_approval! }
    end
    export = -> { described_class.authorize(tool: :export, actor: user) }
    approval = export.call.approval
    described_class.config.authorize_approver = ->(*) { true }
    approval.approve!(by: lead)

    expect(export.call).to be_allowed
    expect(export.call.approval).to be_pending
    expect(approval.execution).to be_started
  end

  describe "starting and resuming" do
    it "starts a call once, whether it finished, failed or never reported back" do
      expect(perform { "refunded" }).to eq("refunded")
      expect { perform { raise "must not run" } }.to raise_error(RailsAiGate::Denied, /already ran/)

      expect { perform(call_id: "b") { raise IOError, "bank is down" } }.to raise_error(IOError)
      expect { perform(call_id: "b") { raise "must not run" } }.to raise_error(RailsAiGate::Denied, /ran and failed/)

      refund(10_00, call_id: "c")
      expect { refund(10_00, call_id: "c") }.to raise_error(RailsAiGate::Denied, /not reported back/)
      expect(outcomes).to eq(%w[allowed finished denied allowed failed denied allowed denied])
    end

    it "does not start a call id again with other arguments" do
      perform { "refunded" }
      expect { perform(11_00) { raise "must not run" } }.to raise_error(RailsAiGate::Denied, /already ran/)
    end

    it "resumes a paused call once" do
      authorize = lambda do
        described_class.authorize(tool: :issue_refund, args: { order_id: order.id, amount_cents: 10_00 }, actor: user,
                                  call_id: "a")
      end
      authorize.call.track(paused: ->(value) { value == :wait }) { :wait }

      resumed = authorize.call
      expect(resumed).to be_allowed
      expect(resumed.execution).to be_resumed
      expect(authorize.call).to be_denied
      resumed.track { "done" }
      expect(outcomes).to eq(%w[allowed paused resumed denied finished])
    end

    it "starts and resumes in one of several processes" do
      user_id = user.id
      args = { order_id: order.id, amount_cents: 10_00 }
      race = lambda do
        Array.new(5) do
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              described_class.authorize(tool: :issue_refund, args:, actor: User.find(user_id), call_id: "a")
            end
          end
        end.map(&:value).select(&:allowed?)
      end

      started = race.call
      expect(started.size).to eq(1)
      started.first.track(paused: ->(_) { true }) { nil }
      expect(race.call.size).to eq(1)
      expect(described_class::Decision.verify_chain!).to eq(described_class::Decision.count)
    end

    it "returns the result even if the end cannot be recorded" do
      errors = []
      described_class.config.on_error = ->(error, _) { errors << error }
      value = perform do
        allow(described_class::Decision).to receive(:append).and_raise(ActiveRecord::StatementInvalid)
        "refunded"
      end

      expect(value).to eq("refunded")
      expect(errors.size).to eq(1)
      expect(described_class::Execution.last).to be_started
    end

    it "needs a call id for a tool with side effects" do
      expect { refund(10_00, call_id: nil) }.to raise_error(RailsAiGate::Denied, /needs a call_id/)
    end
  end

  it "does not stretch an approval to other arguments or another actor" do
    pending.approve!(by: lead)

    expect { refund(900_01) }.to raise_error(RailsAiGate::ApprovalRequired)
    other = User.create!
    order.update!(user_id: other.id)
    expect do
      described_class.check!(tool: :issue_refund, args: { order_id: order.id, amount_cents: 900_00 }, actor: other,
                             call_id: "call-1")
    end.to raise_error(RailsAiGate::ApprovalRequired)
  end

  it "checks the policy again after approval" do
    pending.approve!(by: lead)
    order.update!(user_id: 0)
    expect { refund(900_00) }.to raise_error(RailsAiGate::Denied, /own_account/)
  end

  it "keeps a rejection for the same call id" do
    pending(call_id: "a").reject!(by: lead, note: "duplicate")
    expect { refund(900_00, call_id: "a") }.to raise_error(RailsAiGate::Denied, /approval rejected: duplicate/)
    expect(RailsAiGate::Decision.in_order.last.reason).to eq("approval rejected: duplicate")
    expect { refund(900_00, call_id: "b") }.to raise_error(RailsAiGate::ApprovalRequired)
  end

  it "only lets the named role decide" do
    approval = pending
    expect { approval.approve!(by: user) }.to raise_error(RailsAiGate::NotAuthorized, /support_lead/)
    expect { approval.approve!(by: "someone") }.to raise_error(RailsAiGate::NotAuthorized)
    expect { approval.approve!(by: nil) }.to raise_error(ArgumentError)
    expect(approval.reload).to be_pending
  end

  it "only lets people of the same account decide, and lists only theirs" do
    user.update!(account_id: 1)
    lead.update!(account_id: 2)
    approval = pending

    expect { approval.approve!(by: lead) }.to raise_error(RailsAiGate::NotAuthorized)
    expect { approval.reject!(by: lead) }.to raise_error(RailsAiGate::NotAuthorized)
    expect(RailsAiGate::Approval.pending.requested_by(User.where(account_id: 1))).to eq([approval])
    expect(RailsAiGate::Approval.pending.requested_by(User.where(account_id: 2))).to be_empty

    lead.update!(account_id: 1)
    approval.approve!(by: lead)
    expect(approval).to be_approved
  end

  it "lets nobody decide until the app says who may" do
    approval = pending
    described_class.config.authorize_approver = nil
    expect { approval.approve!(by: lead) }.to raise_error(RailsAiGate::ConfigurationError, /authorize_approver/)
    expect(approval.reload).to be_pending
  end

  it "takes the expiry as the deadline to decide, not to run" do
    approval = pending
    approval.approve!(by: lead)
    approval.update_columns(expires_at: 1.minute.ago)

    expect(RailsAiGate::Approval.expire_overdue!).to eq(0)
    expect(refund(900_00)).to eq(:allowed)
  end

  it "takes one decision per approval, also from a stale copy" do
    approval = pending
    stale = RailsAiGate::Approval.find(approval.id)
    approval.reject!(by: lead)
    expect { stale.approve!(by: lead) }.to raise_error(RailsAiGate::AlreadyDecided, /rejected/)
    expect(outcomes).to eq(%w[approval_requested approval_rejected])
  end

  it "expires" do
    approval = pending(call_id: "a")
    approval.update_columns(expires_at: 1.minute.ago)

    expect(RailsAiGate::Approval.pending).to be_empty
    expect { approval.approve!(by: lead) }.to raise_error(RailsAiGate::AlreadyDecided, /expired/)
    expect { refund(900_00, call_id: "a") }.to raise_error(RailsAiGate::Denied, /approval expired/)
    expect(outcomes).to eq(%w[approval_requested approval_expired denied])
  end

  it "expires overdue approvals in bulk" do
    pending.update_columns(expires_at: 1.minute.ago)
    expect(RailsAiGate::Approval.expire_overdue!).to eq(1)
    expect(RailsAiGate::Approval.expire_overdue!).to eq(0)
  end

  it "lets one of several processes use an approval" do
    pending.approve!(by: lead)
    user_id = user.id
    args = { order_id: order.id, amount_cents: 900_00 }

    results = Array.new(5) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.authorize(tool: :issue_refund, args:, actor: User.find(user_id), call_id: "call-1").outcome
        end
      end
    end.map(&:value)

    expect(results.count(:allowed)).to eq(1)
    expect(RailsAiGate::Decision.verify_chain!).to eq(RailsAiGate::Decision.count)
  end

  it "opens one approval when several processes ask at once" do
    user_id = user.id
    args = { order_id: order.id, amount_cents: 900_00 }
    ids = Array.new(5) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.authorize(tool: :issue_refund, args:, actor: User.find(user_id), call_id: "a").approval.id
        end
      end
    end.map(&:value)

    expect(ids.uniq.size).to eq(1)
  end

  it "hides redacted arguments everywhere but still tells calls apart" do
    described_class.config.redact :iban
    policy = Class.new(RailsAiGate::Policy) do
      tool :pay
      rule(:ask) { require_approval! }
    end
    first = described_class.authorize(tool: :pay, args: { to: { iban: "DE1" } }).approval
    second = described_class.authorize(tool: :pay, args: { to: { iban: "DE2" } }).approval

    expect(policy.tools).to include("pay")
    expect(first).not_to eq(second)
    expect(first.args).to eq("to" => { "iban" => "[FILTERED]" })
    expect(RailsAiGate::Decision.pluck(:args_json).join).not_to include("DE1")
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
