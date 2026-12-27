# frozen_string_literal: true

RSpec.describe RailsAiGate::Adapters::RubyLLM do
  let(:user) { User.create! }
  let(:lead) { User.create!(role: "support_lead") }
  let(:order) { Order.create!(user_id: user.id) }
  let(:chat) { new_chat.with_tools(IssueRefund, LookupOrder, DropTables) }

  def new_chat = RubyLLM.chat(model: "test-model", provider: :openai, assume_model_exists: true)
  def refund(cents) = tool_call(:issue_refund, order_id: order.id, amount_cents: cents)
  def tool_results = chat.messages.select(&:tool_result?).map(&:content)

  it "runs an allowed call and records the model" do
    RailsAiGate.guard(chat, actor: user)
    stub_replies refund(10_00), "Done"

    expect(chat.ask("Refund me").content).to eq("Done")
    expect(IssueRefund.runs).to eq([[order.id, 10_00]])
    expect(RailsAiGate::Decision.in_order.pluck(:outcome, :llm_model))
      .to eq([%w[allowed test-model], %w[finished test-model]])
  end

  it "tells the model why a call was refused" do
    order.update!(user_id: 0)
    RailsAiGate.guard(chat, actor: user)
    stub_replies refund(10_00), tool_call(:drop_tables), "Sorry"
    chat.ask("Refund me")

    expect(IssueRefund.runs).to be_empty
    expect(tool_results).to match([/RefundPolicy#own_account.*another account/, /no policy covers this tool/])
  end

  it "pauses for approval, then runs the call once" do
    RailsAiGate.guard(chat, actor: user)
    stub_replies refund(900_00), "Done"
    chat.ask("Refund me")

    expect(chat).to be_waiting
    expect(IssueRefund.runs).to be_empty
    chat.complete
    expect(RailsAiGate::Approval.count).to eq(1)

    RailsAiGate::Approval.pending.first.approve!(by: lead)
    expect(chat.complete.content).to eq("Done")
    expect(IssueRefund.runs).to eq([[order.id, 900_00]])
    expect(RailsAiGate::Decision.in_order.pluck(:outcome)).to eq(%w[approval_requested approval_granted allowed
                                                                    finished])
  end

  it "gives the model the reason for a rejection" do
    RailsAiGate.guard(chat, actor: user)
    stub_replies refund(900_00), "Sorry"
    chat.ask("Refund me")
    RailsAiGate::Approval.pending.first.reject!(by: lead, note: "duplicate request")
    chat.complete

    expect(IssueRefund.runs).to be_empty
    expect(tool_results).to match([/approval rejected: duplicate request/])
  end

  it "does not accept RubyLLM's own approval in place of ours" do
    RailsAiGate.guard(chat, actor: user)
    stub_replies refund(900_00), "Done"
    chat.ask("Refund me")
    call = chat.pending_questions.first.tool_call
    chat.approve(call)
    chat.complete
    expect(chat).to be_waiting

    chat.approve(call, remember: true)
    chat.complete
    expect(tool_results).to match([/needs approval/])
    expect(IssueRefund.runs).to be_empty
  end

  it "guards tools added later" do
    chat = new_chat
    RailsAiGate.guard(chat, actor: user)
    chat.with_tools(IssueRefund)
    stub_replies refund(900_00), "Done"
    chat.ask("Refund me")
    expect(chat).to be_waiting
  end

  it "keeps a tool that asks a question under its one approval" do
    asker = Class.new(RubyLLM::Tool) do
      description "Asks, then acts"
      def self.name = "BookFlight"
      def execute = "Seat: #{ask('Window or aisle?')}"
    end
    Class.new(RailsAiGate::Policy) do
      tool :book_flight
      rule(:ask) { require_approval! from: :support_lead }
    end
    chat.with_tools(asker)
    RailsAiGate.guard(chat, actor: user)
    stub_replies tool_call(:book_flight), "Booked"
    chat.ask("Book")
    RailsAiGate::Approval.pending.first.approve!(by: lead)
    chat.complete
    chat.pending_questions.first.answer("window")
    chat.complete

    expect(tool_results).to eq(["Seat: window"])
    expect(RailsAiGate::Decision.in_order.pluck(:outcome))
      .to eq(%w[approval_requested approval_granted allowed paused resumed finished])
  end

  it "does not run a call again after a crash" do
    RailsAiGate.guard(chat, actor: user)
    call = refund(10_00)
    allow(chat.tools[:issue_refund].__getobj__).to receive(:execute).and_raise(Interrupt)
    stub_replies call, "Sorry"
    expect { chat.ask("Refund me") }.to raise_error(Interrupt)

    RSpec::Mocks.space.proxy_for(chat.tools[:issue_refund].__getobj__).reset
    chat.complete
    expect(tool_results).to match([/already ran and failed/])
    expect(IssueRefund.runs).to be_empty
  end

  it "refuses a tool with side effects that cannot see its call id" do
    blind = Class.new(RubyLLM::Tool) do
      description "Refunds an order"
      def self.name = "IssueRefund"
      def execute(order_id:, amount_cents:) = [order_id, amount_cents]
    end
    expect { RailsAiGate.guard(new_chat.with_tools(blind), actor: user) }
      .to raise_error(RailsAiGate::ConfigurationError, /idempotency key/)
  end

  it "will not resume a chat that lacks the approved tool" do
    RailsAiGate.guard(chat, actor: user)
    stub_replies refund(900_00), "Done"
    chat.ask("Refund me")
    approval = RailsAiGate::Approval.pending.first
    approval.approve!(by: lead)
    expect { RailsAiGate.resume(new_chat, approval) }
      .to raise_error(RailsAiGate::ConfigurationError, /no issue_refund tool/)
  end

  it "checks calls that run at the same time" do
    chat.with_tool_options(concurrency: :threads)
    RailsAiGate.guard(chat, actor: user)
    calls = [refund(10_00), refund(20_00), tool_call(:drop_tables)].index_by(&:id)
    chat.add_message(role: :user, content: "Refund me")
    chat.add_message(RubyLLM::Message.new(role: :assistant, content: "", tool_calls: calls))
    stub_replies "Done"
    chat.complete

    expect(IssueRefund.runs.map(&:last)).to contain_exactly(10_00, 20_00)
    expect(RailsAiGate::Decision.verify_chain!).to eq(5)
  end

  it "does not run guarded tools in another chat" do
    RailsAiGate.guard(chat, actor: user)
    other = new_chat.with_tools(*chat.tools.values)
    stub_replies refund(10_00), "Done"
    other.ask("Refund me")
    expect(IssueRefund.runs).to be_empty
  end

  it "runs nothing when the audit log cannot be written" do
    RailsAiGate.guard(chat, actor: user)
    allow(RailsAiGate::Decision).to receive(:append).and_raise(ActiveRecord::StatementInvalid)
    stub_replies refund(10_00), "Done"
    expect { chat.ask("Refund me") }.to raise_error(ActiveRecord::StatementInvalid)
    expect(IssueRefund.runs).to be_empty
  end

  it "blocks a call that needs approval when the tool cannot pause, as with MCP tools" do
    RailsAiGate.guard(chat, actor: user)
    allow(chat.tools[:issue_refund]).to receive(:requires_approval?).and_return(false)
    stub_replies refund(900_00), "Sorry"
    chat.ask("Refund me")

    expect(tool_results).to match([/needs approval/])
    expect(IssueRefund.runs).to be_empty
  end

  it "refuses setups it cannot check" do
    own = Class.new(LookupOrder) { requires_approval }
    allow(own).to receive(:tool_name).and_return("lookup_order")
    expect { RailsAiGate.guard(new_chat.with_tools(own), actor: user) }
      .to raise_error(RailsAiGate::ConfigurationError, /its own approval/)
    expect { RailsAiGate.guard(new_chat.with_provider_tools(:web_search), actor: user) }
      .to raise_error(RailsAiGate::ConfigurationError, /provider/)

    RailsAiGate.guard(chat, actor: user)
    expect { chat.with_provider_tools(:web_search) }.to raise_error(RailsAiGate::ConfigurationError)
    expect { RailsAiGate.guard(chat, actor: user) }.to raise_error(RailsAiGate::ConfigurationError, /already/)
  end
end
