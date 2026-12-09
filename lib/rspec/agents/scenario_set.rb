require_relative "scenario"

module RSpec
  module Agents
    # What `scenario_set` returns: the loaded scenarios of one set, and the loop
    # that turns them into examples.
    #
    #   cases = scenario_set "hotel offers", from: "cases.json", as: ReconciliationCase
    #
    #   cases.each do |c|
    #     it "reconciles #{c.name}" do
    #       ...
    #     end
    #   end
    #
    # Inside the loop every `it` becomes an example of that scenario: it
    # carries the scenario (the `scenario` helper, the run data) and the
    # scenario's `tags` as RSpec metadata.
    class ScenarioSet
      include Enumerable

      class DuplicateIdentifier < StandardError; end

      attr_reader :name, :scenarios

      # @param name [String] Name of the set
      # @param scenarios [Array<Scenario>] The loaded scenarios
      # @param group [Class] The example group the set was declared in
      def initialize(name:, scenarios:, group:)
        @name = name
        @scenarios = scenarios.freeze
        @group = group
        ensure_unique_identifiers!
      end

      # Number of scenarios
      def size
        @scenarios.size
      end
      alias_method :length, :size

      # Define examples: yields each scenario, with every `it` in the block
      # bound to it.
      # @yieldparam scenario [Scenario]
      # @return [ScenarioSet, Enumerator]
      def each(&block)
        return enum_for(:each) { size } unless block

        define_examples(caller, &block)
      end

      # As #each, with the backtrace RSpec takes the examples' source location from.
      # @api private
      def define_examples(location, &block)
        @scenarios.each do |scenario|
          @group.rspec_agents_define_scenario_examples(scenario, location) { block.call(scenario) }
        end
        self
      end

      # @return [Array<Scenario>]
      def to_a
        @scenarios.dup
      end

      def inspect
        "#<ScenarioSet #{@name.inspect} scenarios=#{size}>"
      end

      private

      # The identifier is what matches a case across runs, so two scenarios
      # sharing one would be indistinguishable in reports and comparisons.
      def ensure_unique_identifiers!
        duplicates = @scenarios.group_by(&:identifier).select { |_, group| group.size > 1 }.keys
        return if duplicates.empty?

        raise DuplicateIdentifier, "duplicate scenario identifiers: #{duplicates.join(', ')}"
      end
    end
  end
end
