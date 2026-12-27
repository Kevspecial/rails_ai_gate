# frozen_string_literal: true

require "delegate"

module RailsAiGate
  module Adapters
    # Connects policies to a RubyLLM chat with two of its public hooks.
    # around_tool_call decides whether a call runs, for every local tool.
    # Tool#requires_approval? only pauses the chat while a person decides.
    class RubyLLM
      # Older versions do not pass the model the reason for a refusal.
      MINIMUM = Gem::Version.new("2.3.0")

      def self.guard(chat, actor:, session: nil, allow_provider_tools: false)
        record = record_of(chat)
        session ||= record
        inner = llm_chat(chat)
        unless inner.respond_to?(:around_tool_call) && Gem::Version.new(::RubyLLM::VERSION) >= MINIMUM
          raise ConfigurationError, "guard needs a chat from RubyLLM #{MINIMUM} or newer"
        end
        raise ConfigurationError, "this chat is already guarded" if inner.is_a?(GuardedChat)

        new(inner, actor:, session:, allow_provider_tools:).install
        chat
      end

      def self.resume(chat, approval, allow_provider_tools: false)
        unless llm_chat(chat).tools.key?(approval.tool.to_sym)
          raise ConfigurationError, "The chat has no #{approval.tool} tool, so the approved call cannot run. " \
                                    "RubyLLM does not store tools: load the chat through its agent, or add them again."
        end

        # Without either of them this would count as another call.
        actor = approval.actor
        session = approval.session
        if (approval.actor_type && actor.nil?) || (approval.session_type && session.nil?)
          raise ConfigurationError, "The actor or session of approval #{approval.id} no longer exists"
        end

        guard(chat, actor:, session:, allow_provider_tools:)
        chat.complete
      end

      def self.record_of(chat)
        chat = chat.chat if chat.is_a?(::RubyLLM::Agent)
        chat if chat.respond_to?(:to_llm)
      end

      def self.llm_chat(chat)
        chat = chat.chat if chat.is_a?(::RubyLLM::Agent)
        chat.respond_to?(:to_llm) ? chat.to_llm : chat
      end
      private_class_method :record_of, :llm_chat

      def initialize(chat, actor:, session:, allow_provider_tools:)
        @chat = chat
        @actor = actor
        @session = session
        @allow_provider_tools = allow_provider_tools
        @running = Set.new
        # What RubyLLM returns for a call that waits for an answer or a task.
        # It has no public name, so look it up before any tool runs.
        @paused = ::RubyLLM::Chat.const_get(:PAUSED)
        @lock = Mutex.new
      end

      def install
        check_provider_tools(@chat.provider_tools)
        wrap_registered_tools
        @chat.extend(GuardedChat)
        @chat.rails_ai_gate = self
        @chat.around_tool_call { |tool_call, &run| around(tool_call, &run) }
      end

      def wrap(tool)
        tool = tool.to_tool if tool.respond_to?(:to_tool)
        tool = tool.new if tool.is_a?(Class)
        return tool if tool.is_a?(GuardedTool)

        check_idempotency(tool)
        GuardedTool.new(tool, self)
      end

      # Nobody can check that a tool uses the id well, but one that cannot
      # even see it has no way to.
      def check_idempotency(tool)
        name = tool_name(tool)
        return unless RailsAiGate.registry[name]&.side_effects?(name)
        return if tool.method(:execute).parameters.any? do |kind, key|
          key == :tool_call && %i[key keyreq].include?(kind)
        end

        raise ConfigurationError, "#{name} has side effects, so its execute method must take tool_call: and pass " \
                                  "tool_call.id on as an idempotency key"
      end

      # The provider runs these itself, so no policy ever sees them.
      def check_provider_tools(tools)
        return if @allow_provider_tools || tools.blank?

        raise ConfigurationError, "The provider runs #{tools.inspect} itself, so rails_ai_gate cannot check it. " \
                                  "Pass allow_provider_tools: true to guard to accept that."
      end

      def approval_required?(tool_call)
        tool_call.nil? || Decision.connection_pool.with_connection do
          authorizer(tool_call).evaluate.approval_required?
        end
      end

      # Tells RubyLLM whether to go on: nil while a person has yet to decide.
      # Also true after a rejection, since around then gives the model the
      # reason.
      def decision(tool_call)
        Decision.connection_pool.with_connection { authorizer(tool_call).waiting? ? nil : true }
      end

      def running?(tool_call)
        !tool_call.nil? && @lock.synchronize { @running.include?(tool_call.id) }
      end

      private

      def around(tool_call, &)
        result = Decision.connection_pool.with_connection { authorizer(tool_call).call }
        return refusal(result) unless result.allowed?

        @lock.synchronize { @running << tool_call.id }
        begin
          result.track(paused: method(:paused?), &)
        ensure
          @lock.synchronize { @running.delete(tool_call.id) }
        end
      end

      def paused?(value)
        value.equal?(@paused) || value.is_a?(::RubyLLM::Tool::BackgroundResult)
      end

      def tool_name(named)
        [named.namespace, named.name].compact.join("_")
      end

      def refusal(result)
        { error: "Not allowed: #{result.message}", rule: result.source.presence }.compact
      end

      def authorizer(tool_call)
        Authorizer.new(tool: tool_name(tool_call), args: tool_call.arguments,
                       actor: @actor, session: @session, call_id: tool_call.id, model: @chat.model&.id)
      end

      # Chat#tools also lists tools RubyLLM adds itself and those of MCP
      # servers. Only the registered ones go away when the list is cleared.
      def wrap_registered_tools
        all = @chat.tools
        deferred = @chat.deferred_tools.keys
        @chat.with_tools(nil)
        all.except(*@chat.tools.keys).each do |name, tool|
          @chat.with_tools(wrap(tool), defer: deferred.include?(name))
        end
      end

      # Guards what is added to the chat later on.
      module GuardedChat
        attr_accessor :rails_ai_gate

        def with_tools(*tools, **)
          super(*tools.flatten.map { |tool| tool && rails_ai_gate.wrap(tool) }, **)
        end

        def with_provider_tools(*tools, **options)
          rails_ai_gate.check_provider_tools([*tools.flatten.compact, *options.keys])
          super
        end
      end

      class GuardedTool < SimpleDelegator
        def initialize(tool, gate)
          if tool.requires_approval? || tool.method(:requires_approval?).owner != ::RubyLLM::Tool
            raise ConfigurationError, "#{tool.name} declares its own approval, which guard would replace. " \
                                      "Remove it and call require_approval! in the tool's policy."
          end

          super(tool)
          @gate = gate
        end

        def is_a?(type) = super || __getobj__.is_a?(type)
        alias kind_of? is_a?

        def requires_approval?(tool_call = nil)
          @gate.approval_required?(tool_call)
        end

        def approval_resolver
          ->(tool_call) { @gate.decision(tool_call) }
        end

        # Refuses to run outside the chat that checks its calls.
        def call(tool_call: nil, **)
          @gate.running?(tool_call) ? super : outside
        end

        def resume_call(*, tool_call:)
          @gate.running?(tool_call) ? super : outside
        end

        private

        def outside
          { error: "#{name} only runs in the chat rails_ai_gate guards" }
        end
      end
    end
  end
end
