# frozen_string_literal: true

RSpec.describe RailsAiGate::Decision do
  before { 4.times { |n| RailsAiGate.authorize(tool: :lookup_order, args: { n:, rate: 1.0, "ä" => 1e20 }) } }

  it "verifies an untouched log, and an empty one" do
    expect(described_class.verify_chain!).to eq(4)
    TestDatabase.clean
    expect(described_class.verify_chain!).to eq(0)
  end

  {
    "an edit" => "UPDATE rails_ai_gate_decisions SET outcome = 'denied' WHERE sequence = 2",
    "a deletion" => "DELETE FROM rails_ai_gate_decisions WHERE sequence = 2",
    "a deletion at the end" => "DELETE FROM rails_ai_gate_decisions WHERE sequence = 4",
    "an empty log" => "DELETE FROM rails_ai_gate_decisions",
    "a changed time" => "UPDATE rails_ai_gate_decisions SET created_at = '2020-01-01 00:00:00' WHERE sequence = 3",
    "a row added past the head" => "UPDATE rails_ai_gate_chain_heads SET sequence = 3"
  }.each do |change, sql|
    it "notices #{change}" do
      TestDatabase.tamper(sql)
      expect { described_class.verify_chain! }.to raise_error(RailsAiGate::ChainBroken)
    end
  end

  it "notices a rebuilt log when given an anchor" do
    anchor = described_class.head
    expect(described_class.verify_chain!(anchor:)).to eq(4)

    TestDatabase.clean
    5.times { RailsAiGate.authorize(tool: :lookup_order) }
    expect(described_class.verify_chain!).to eq(5)
    expect { described_class.verify_chain!(anchor:) }.to raise_error(RailsAiGate::ChainBroken, /anchor/)
  end

  it "refuses changes from Ruby and from SQL" do
    decision = described_class.first
    expect { decision.update!(tool: "x") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { decision.destroy! }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { decision.delete }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { described_class.update_all(tool: "x") }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
    expect { described_class.delete_all }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
  end

  it "finds the decisions of a session" do
    ticket = Ticket.create!
    RailsAiGate.authorize(tool: :lookup_order, session: ticket)
    expect(described_class.for(ticket).map(&:session)).to eq([ticket])
  end

  it "stays whole when several processes write at once" do
    Array.new(6) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection { 5.times { RailsAiGate.authorize(tool: :lookup_order) } }
      end
    end.each(&:join)
    expect(described_class.verify_chain!).to eq(34)
  end

  it "does not mistake another process writing the first row for a broken chain" do
    described_class.append(outcome: "allowed", tool: "a", args_json: "{}")
    too_early = true
    allow(RailsAiGate::ChainHead).to receive(:bump).and_wrap_original do |bump|
      too_early ? (too_early = false) || 0 : bump.call
    end

    described_class.append(outcome: "allowed", tool: "b", args_json: "{}")
    expect(described_class.verify_chain!).to eq(described_class.count)
  end

  it "reports a chain head that was deleted" do
    described_class.append(outcome: "allowed", tool: "a", args_json: "{}")
    RailsAiGate::ChainHead.delete_all
    expect { described_class.append(outcome: "allowed", tool: "b", args_json: "{}") }
      .to raise_error(RailsAiGate::ChainBroken, /head is missing/)
  end
end
