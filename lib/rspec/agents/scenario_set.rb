require_relative "scenario"

module RSpec
  module Agents
    # What `scenario_set` returns: the loaded scenarios of one set, and the loop
    # that turns them into examples.
    #
    #   cases = scenario_set "hotel offers", from: "cases.json", as: ReconciliationCase, trials: 3
    #
    #   cases.each do |c|
    #     it "reconciles #{c.name}" do
    #       ...
    #     end
    #   end
    #
    # Inside the loop every `it` becomes an example of that scenario: it
    # carries the scenario (the `scenario` helper, the run data), the
    # scenario's `tags` as RSpec metadata, and - with `trials:` above 1 - its
    # trial number. The loop body runs once per scenario and trial.
    class ScenarioSet
      include Enumerable

      class DuplicateIdentifier < StandardError; end

      attr_reader :name, :scenarios, :trials

      # @param name [String] Name of the set
      # @param scenarios [Array<Scenario>] The loaded scenarios
      # @param trials [Integer] How many times each scenario is run
      # @param group [Class] The example group the set was declared in
      def initialize(name:, scenarios:, group:, trials: 1)
        unless trials.is_a?(Integer) && trials >= 1
          raise ArgumentError, "trials must be a positive Integer, got #{trials.inspect}"
        end

        @name = name
        @scenarios = scenarios.freeze
        @trials = trials
        @group = group
        ensure_unique_identifiers!
      end

      # Number of scenarios (not of examples: that is size * trials per `it`)
      def size
        @scenarios.size
      end
      alias_method :length, :size

      # Define examples: yields each scenario, once per trial, with every `it`
      # in the block bound to it.
      # @yieldparam scenario [Scenario]
      # @return [ScenarioSet, Enumerator]
      def each(&block)
        return enum_for(:each) { size * @trials } unless block

        define_examples(caller, &block)
      end

      # As #each, with the backtrace RSpec takes the examples' source location from.
      # @api private
      def define_examples(location, &block)
        @scenarios.each do |scenario|
          each_trial(scenario) do |instance|
            @group.rspec_agents_define_scenario_examples(instance, location) { block.call(instance) }
          end
        end
        self
      end

      # @return [Array<Scenario>]
      def to_a
        @scenarios.dup
      end

      def inspect
        "#<ScenarioSet #{@name.inspect} scenarios=#{size} trials=#{@trials}>"
      end

      private

      def each_trial(scenario)
        return yield(scenario) if @trials == 1

        (1..@trials).each { |number| yield scenario.with_trial(number, of: @trials) }
      end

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
