# frozen_string_literal: true

RSpec.describe AgentGate::Adapters::RubyLLM do
  let(:user) { User.create! }
  let(:lead) { User.create!(role: "support_lead") }
  let(:order) { Order.create!(user_id: user.id) }
  let(:chat) { new_chat.with_tools(IssueRefund, LookupOrder, DropTables) }

  def new_chat = RubyLLM.chat(model: "test-model", provider: :openai, assume_model_exists: true)
  def refund(cents) = tool_call(:issue_refund, order_id: order.id, amount_cents: cents)
  def tool_results = chat.messages.select(&:tool_result?).map(&:content)

  it "runs an allowed call and records the model" do
    AgentGate.guard(chat, actor: user)
    stub_replies refund(10_00), "Done"

    expect(chat.ask("Refund me").content).to eq("Done")
    expect(IssueRefund.runs).to eq([[order.id, 10_00]])
    expect(AgentGate::Decision.last).to have_attributes(outcome: "allowed", llm_model: "test-model")
  end

  it "tells the model why a call was refused" do
    order.update!(user_id: 0)
    AgentGate.guard(chat, actor: user)
    stub_replies refund(10_00), tool_call(:drop_tables), "Sorry"
    chat.ask("Refund me")

    expect(IssueRefund.runs).to be_empty
    expect(tool_results).to match([/RefundPolicy#own_account.*another account/, /no policy covers this tool/])
  end

  it "pauses for approval, then runs the call once" do
    AgentGate.guard(chat, actor: user)
    stub_replies refund(900_00), "Done"
    chat.ask("Refund me")

    expect(chat).to be_waiting
    expect(IssueRefund.runs).to be_empty
    chat.complete
    expect(AgentGate::Approval.count).to eq(1)

    AgentGate::Approval.pending.first.approve!(by: lead)
    expect(chat.complete.content).to eq("Done")
    expect(IssueRefund.runs).to eq([[order.id, 900_00]])
    expect(AgentGate::Decision.in_order.pluck(:outcome)).to eq(%w[approval_requested approval_granted allowed])
  end

  it "gives the model the reason for a rejection" do
    AgentGate.guard(chat, actor: user)
    stub_replies refund(900_00), "Sorry"
    chat.ask("Refund me")
    AgentGate::Approval.pending.first.reject!(by: lead, note: "duplicate request")
    chat.complete

    expect(IssueRefund.runs).to be_empty
    expect(tool_results).to match([/approval rejected: duplicate request/])
  end

  it "does not accept RubyLLM's own approval in place of ours" do
    AgentGate.guard(chat, actor: user)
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
    AgentGate.guard(chat, actor: user)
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
    Class.new(AgentGate::Policy) do
      tool :book_flight
      rule(:ask) { require_approval! }
    end
    chat.with_tools(asker)
    AgentGate.guard(chat, actor: user)
    stub_replies tool_call(:book_flight), "Booked"
    chat.ask("Book")
    AgentGate::Approval.pending.first.approve!(by: lead)
    chat.complete
    chat.pending_questions.first.answer("window")
    chat.complete

    expect(tool_results).to eq(["Seat: window"])
  end

  it "checks calls that run at the same time" do
    chat.with_tool_options(concurrency: :threads)
    AgentGate.guard(chat, actor: user)
    calls = [refund(10_00), refund(20_00), tool_call(:drop_tables)].index_by(&:id)
    chat.add_message(role: :user, content: "Refund me")
    chat.add_message(RubyLLM::Message.new(role: :assistant, content: "", tool_calls: calls))
    stub_replies "Done"
    chat.complete

    expect(IssueRefund.runs.map(&:last)).to contain_exactly(10_00, 20_00)
    expect(AgentGate::Decision.verify_chain!).to eq(3)
  end

  it "does not run guarded tools in another chat" do
    AgentGate.guard(chat, actor: user)
    other = new_chat.with_tools(*chat.tools.values)
    stub_replies refund(10_00), "Done"
    other.ask("Refund me")
    expect(IssueRefund.runs).to be_empty
  end

  it "runs nothing when the audit log cannot be written" do
    AgentGate.guard(chat, actor: user)
    allow(AgentGate::Decision).to receive(:append).and_raise(ActiveRecord::StatementInvalid)
    stub_replies refund(10_00), "Done"
    expect { chat.ask("Refund me") }.to raise_error(ActiveRecord::StatementInvalid)
    expect(IssueRefund.runs).to be_empty
  end

  it "blocks a call that needs approval when the tool cannot pause, as with MCP tools" do
    AgentGate.guard(chat, actor: user)
    allow(chat.tools[:issue_refund]).to receive(:requires_approval?).and_return(false)
    stub_replies refund(900_00), "Sorry"
    chat.ask("Refund me")

    expect(tool_results).to match([/needs approval/])
    expect(IssueRefund.runs).to be_empty
  end

  it "refuses setups it cannot check" do
    own = Class.new(LookupOrder) { requires_approval }
    allow(own).to receive(:tool_name).and_return("lookup_order")
    expect { AgentGate.guard(new_chat.with_tools(own), actor: user) }
      .to raise_error(AgentGate::ConfigurationError, /its own approval/)
    expect { AgentGate.guard(new_chat.with_provider_tools(:web_search), actor: user) }
      .to raise_error(AgentGate::ConfigurationError, /provider/)

    AgentGate.guard(chat, actor: user)
    expect { chat.with_provider_tools(:web_search) }.to raise_error(AgentGate::ConfigurationError)
    expect { AgentGate.guard(chat, actor: user) }.to raise_error(AgentGate::ConfigurationError, /already/)
  end
end
