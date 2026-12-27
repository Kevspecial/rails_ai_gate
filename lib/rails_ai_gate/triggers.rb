# frozen_string_literal: true

module RailsAiGate
  # Database triggers that refuse to change or delete audit rows, whoever
  # asks. db/schema.rb leaves triggers out, so a database built from it
  # needs <tt>bin/rails rails_ai_gate:install_triggers</tt>.
  module Triggers
    TABLE = "rails_ai_gate_decisions"

    module_function

    def install(connection = Decision.connection)
      remove(connection)
      case connection.adapter_name
      when /postg/i then install_postgres(connection)
      when /sqlite/i then install_sqlite(connection)
      else return false
      end
      true
    end

    def remove(connection = Decision.connection)
      case connection.adapter_name
      when /postg/i
        connection.execute("DROP TRIGGER IF EXISTS #{TABLE}_append_only ON #{TABLE}")
        connection.execute("DROP TRIGGER IF EXISTS #{TABLE}_no_truncate ON #{TABLE}")
        connection.execute("DROP FUNCTION IF EXISTS #{TABLE}_refuse()")
      when /sqlite/i
        %w[update delete].each { |event| connection.execute("DROP TRIGGER IF EXISTS #{TABLE}_no_#{event}") }
      end
    end

    def install_postgres(connection)
      connection.execute(<<~SQL)
        CREATE FUNCTION #{TABLE}_refuse() RETURNS trigger AS $$
        BEGIN
          RAISE EXCEPTION '#{TABLE} is append-only';
        END;
        $$ LANGUAGE plpgsql
      SQL
      connection.execute(<<~SQL)
        CREATE TRIGGER #{TABLE}_append_only BEFORE UPDATE OR DELETE ON #{TABLE}
        FOR EACH ROW EXECUTE FUNCTION #{TABLE}_refuse()
      SQL
      connection.execute(<<~SQL)
        CREATE TRIGGER #{TABLE}_no_truncate BEFORE TRUNCATE ON #{TABLE}
        FOR EACH STATEMENT EXECUTE FUNCTION #{TABLE}_refuse()
      SQL
    end

    def install_sqlite(connection)
      %w[update delete].each do |event|
        connection.execute(<<~SQL)
          CREATE TRIGGER #{TABLE}_no_#{event} BEFORE #{event.upcase} ON #{TABLE}
          BEGIN SELECT RAISE(ABORT, '#{TABLE} is append-only'); END
        SQL
      end
    end
    private_class_method :install_postgres, :install_sqlite
  end
end
