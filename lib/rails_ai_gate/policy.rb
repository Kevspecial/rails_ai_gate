# frozen_string_literal: true

module RailsAiGate
  # Subclass it, name the tools it covers and write rules. Rules run from
  # top to bottom, a parent's first. The first one that calls allow!, deny!
  # or require_approval! decides. When none does, the call is denied.
  #
  #   class RefundPolicy < RailsAiGate::Policy
  #     tool :issue_refund, side_effects: true
  #
  #     rule :small_refund do
  #       allow! if args[:amount_cents].between?(1, 50_00)
  #     end
  #
  #     rule :large_refund do
  #       require_approval! from: :support_lead, expires_in: 4.hours
  #     end
  #   end
  class Policy
    DECIDED = :rails_ai_gate_decided
    private_constant :DECIDED

    class << self
      # Names the tools this policy covers, as the model calls them.
      # Subclasses do not inherit them.
      #
      # Say <tt>side_effects: true</tt> for tools that move money or change
      # records. Their calls then need a call id, and a RubyLLM tool has to
      # take +tool_call:+ so that it can pass the id on as an idempotency key.
      def tool(*names, side_effects: false)
        names.each do |name|
          tools << name.to_s
          tools_with_side_effects << name.to_s if side_effects
          RailsAiGate.registry.register(name, self)
        end
      end

      def side_effects?(tool)
        tools_with_side_effects.include?(tool.to_s)
      end

      def tools
        @tools ||= Set.new
      end

      def rule(name, &block)
        raise ArgumentError, "rule #{name.inspect} needs a block" unless block
        raise ArgumentError, "#{self} already has a rule named #{name}" if rules.any? { |own, _| own == name.to_sym }

        own_rules << [name.to_sym, block]
      end

      def rules
        (superclass.respond_to?(:rules) ? superclass.rules : []) + own_rules
      end

      # Runs the rules and returns a Verdict. Records nothing, so it is
      # what the test matchers use.
      def evaluate(tool:, args: {}, actor: nil, session: nil)
        new(tool:, args:, actor:, session:).evaluate
      end

      private

      def tools_with_side_effects
        @tools_with_side_effects ||= Set.new
      end

      def own_rules
        @own_rules ||= []
      end
    end

    # The arguments the model gave, readable by Symbol or String key.
    attr_reader :args
    attr_reader :tool, :actor, :session

    def initialize(tool:, args: {}, actor: nil, session: nil)
      @tool = tool.to_sym
      @args = args.to_h.with_indifferent_access.freeze
      @actor = actor
      @session = session
    end

    def evaluate
      self.class.rules.each do |name, block|
        verdict = catch(DECIDED) do
          instance_exec(&block)
          nil
        end
        return verdict.with(policy: self.class.name, rule: name.to_s) if verdict
      rescue StandardError => e
        # A rule that cannot tell must not let the call through. The reason
        # leaves out the error's message, which may hold personal data.
        RailsAiGate.config.report(e, policy: self.class.name, rule: name, tool:)
        return Verdict.new(outcome: :denied, policy: self.class.name, rule: name.to_s,
                           reason: "the rule raised #{e.class}")
      end
      Verdict.new(outcome: :denied, policy: self.class.name, reason: "no rule allowed it")
    end

    private

    def allow!(reason = nil)
      throw DECIDED, Verdict.new(outcome: :allowed, reason:)
    end

    # The model reads +reason+, and it is stored in the audit log.
    def deny!(reason = nil)
      throw DECIDED, Verdict.new(outcome: :denied, reason:)
    end

    # Waits for a person. +from+ names the role that may approve.
    # +expires_in+ is how long they have to decide, not how long the call has
    # to run after that.
    def require_approval!(reason = nil, from: nil, expires_in: nil)
      throw DECIDED, Verdict.new(outcome: :approval_required, reason:, approver_role: from&.to_s, expires_in:)
    end
  end
end
