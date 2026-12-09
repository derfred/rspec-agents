require_relative "../scenario_loader"
require_relative "../scenario_set"

module RSpec
  module Agents
    module DSL
      # DSL module for scenario-driven testing
      # Provides the `scenario_set` directive for loading test variations from external data sources
      #
      # @example Basic usage
      #   RSpec.describe "Agent" do
      #     scenario_set "venues", from: "scenarios/venues.json" do |scenario|
      #       it "handles #{scenario.name}" do
      #         user.simulate do
      #           goal scenario.goal
      #           personality scenario.personality if scenario.personality
      #         end
      #       end
      #     end
      #   end
      #
      module ScenarioSetDSL
        def self.included(base)
          base.extend(ClassMethods)
          base.include(TestContextAccess)
        end

        # RSpec metadata for a scenario's examples, from Scenario#tags:
        # `[:gold]` becomes `{ gold: true }`, a Hash is taken as is.
        # @return [Hash]
        def self.scenario_metadata(scenario)
          tags = scenario.respond_to?(:tags) ? scenario.tags : nil
          case tags
          when Hash then tags.transform_keys(&:to_sym)
          when nil then {}
          else Array(tags).to_h { |tag| [tag.to_sym, true] }
          end
        end

        module ClassMethods
          # Define a set of scenarios loaded from an external data source or inline array.
          # With a block, generates one RSpec example per scenario (and trial) for
          # every `it` in the block. Without one, returns the set to loop over:
          # `scenario_set(...).each { |scenario| it ... }`.
          #
          # @param name [String] Name of the scenario set (for documentation)
          # @param from [String, nil] Path to scenario data file (JSON) - optional if scenarios provided
          # @param scenarios [Array<Hash>, nil] Inline array of scenario hashes - optional if from provided
          # @param as [Class] Scenario class each row is built with; it validates its own rows
          # @param trials [Integer] How many times each scenario is run
          # @yield [scenario] Block that defines the test for each scenario
          # @yieldparam scenario [Scenario] Scenario data
          # @return [ScenarioSet]
          #
          # @example From JSON file
          #   scenario_set "venue_searches", from: "scenarios/venues.json" do |scenario|
          #     it "handles #{scenario.name}" do
          #       user.simulate do
          #         goal scenario.goal
          #       end
          #     end
          #   end
          #
          # @example Typed scenarios, three trials each
          #   cases = scenario_set "offers", from: "cases.json", as: ReconciliationCase, trials: 3
          #   cases.each do |c|
          #     it "reconciles #{c.name}" do
          #       user.starts_agent(c.input)
          #     end
          #   end
          def scenario_set(name, from: nil, scenarios: nil, as: Scenario, trials: 1, &block)
            # Validate arguments - must provide either from: or scenarios:, but not both
            if from.nil? && scenarios.nil?
              raise RSpec::Core::ExampleGroup::WrongScopeError,
                "scenario_set '#{name}' requires either `from:` (file path) or `scenarios:` (array)"
            end

            if from && scenarios
              raise RSpec::Core::ExampleGroup::WrongScopeError,
                "scenario_set '#{name}' accepts either `from:` or `scenarios:`, not both"
            end

            # Load scenarios from file or inline array
            loaded_scenarios = if scenarios
                                 load_from_array(name, scenarios, as)
                               else
                                 load_from_file(name, from, as)
                               end

            set = begin
              ScenarioSet.new(name: name, scenarios: loaded_scenarios, trials: trials, group: self)
            rescue ScenarioSet::DuplicateIdentifier, ArgumentError => e
              raise RSpec::Core::ExampleGroup::WrongScopeError, "Error loading scenarios for '#{name}': #{e.message}"
            end

            # Store scenarios for potential aggregation use
            self.scenarios[name] = loaded_scenarios
            scenario_sets[name] = set

            set.define_examples(caller, &block) if block
            set
          end

          # Run a block in which every `it` defines an example of `scenario`.
          # Used by ScenarioSet#each; not part of the spec-writing API.
          #
          # @param scenario [Scenario] The scenario (and trial) the examples belong to
          # @param location [Array<String>] Backtrace RSpec takes the example's source location from
          # @api private
          def rspec_agents_define_scenario_examples(scenario, location)
            original_it = method(:it)

            define_singleton_method(:it) do |description = nil, *test_args, **metadata, &test_block|
              metadata = ScenarioSetDSL.scenario_metadata(scenario).merge(metadata)
              metadata[:rspec_agents_scenario] = scenario

              # So RSpec captures the spec file as the source location, not this DSL file
              metadata[:caller] = location

              if description && scenario.trial
                description = "#{description} (trial #{scenario.trial}/#{scenario.trial_count})"
              end

              # Without a block `it` declares a pending example, as in plain RSpec
              next original_it.call(description, *test_args, **metadata) unless test_block

              wrapped_test_block = proc do
                @rspec_agents_current_scenario = scenario
                instance_eval(&test_block)
              end

              original_it.call(description, *test_args, **metadata, &wrapped_test_block)
            end

            yield
          ensure
            define_singleton_method(:it, original_it) if original_it
          end

          # Access all defined scenario sets
          # @return [Hash<String, Array<Scenario>>] Map of scenario set names to scenarios
          def scenarios
            @scenarios ||= {}
          end

          # Access all defined scenario sets as ScenarioSet objects
          # @return [Hash<String, ScenarioSet>]
          def scenario_sets
            @scenario_sets ||= {}
          end

          private

          # Load scenarios from a JSON file
          # @param name [String] Scenario set name (for error messages)
          # @param file_path [String] Path to JSON file
          # @return [Array<Scenario>] Loaded scenarios
          def load_from_file(name, file_path, scenario_class = Scenario)
            base_path = if defined?(Rails) && Rails.respond_to?(:root)
                          Rails.root.to_s
                        elsif File.absolute_path?(file_path)
                          nil
                        else
                          Dir.pwd
                        end

            begin
              ScenarioLoader.load(file_path, base_path: base_path, as: scenario_class)
            rescue ScenarioLoader::LoadError, ScenarioLoader::ValidationError => e
              raise RSpec::Core::ExampleGroup::WrongScopeError, "Error loading scenarios for '#{name}': #{e.message}"
            end
          end

          # Load scenarios from an inline array
          # @param name [String] Scenario set name (for error messages)
          # @param scenarios_array [Array<Hash>] Array of scenario hashes
          # @return [Array<Scenario>] Loaded scenarios
          def load_from_array(name, scenarios_array, scenario_class = Scenario)
            begin
              ScenarioLoader.load_from_array(scenarios_array, as: scenario_class)
            rescue ScenarioLoader::ValidationError => e
              raise RSpec::Core::ExampleGroup::WrongScopeError, "Error loading scenarios for '#{name}': #{e.message}"
            end
          end
        end

        # Access the current scenario from within a test
        # @return [Scenario, nil] Current scenario if running in a scenario-based test
        def scenario
          rspec_agents_test_context.scenario
        end
      end
    end
  end
end
