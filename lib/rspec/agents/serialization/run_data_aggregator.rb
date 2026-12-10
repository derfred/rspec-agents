# frozen_string_literal: true

module RSpec
  module Agents
    module Serialization
      # Computes aggregate statistics from RunData for display in HTML reports.
      #
      # @example Basic usage
      #   aggregator = RunDataAggregator.new(run_data)
      #   stats = aggregator.aggregation_data
      #   summary = aggregator.summary_data(presented_examples)
      #
      class RunDataAggregator
        attr_reader :run_data

        # @param run_data [RunData] the test run data to aggregate
        def initialize(run_data)
          @run_data = run_data
        end

        # Compute aggregation data for the summary cards.
        #
        # @return [Hash] aggregation statistics
        def aggregation_data
          examples = @run_data.examples.values

          {
            completion: compute_completion_stats(examples),
            quality:    compute_quality_stats(examples),
            efficiency: compute_efficiency_stats(examples),
            scenarios:  compute_scenario_stats(examples)
          }
        end

        # Compute summary data for the summary table.
        #
        # @param presented_examples [Array<ExamplePresenter>] presented example data
        # @return [Hash] summary table data
        def summary_data(presented_examples)
          all_criterion_names = presented_examples.flat_map do |example|
            (example[:criterion_results] || []).map { |cr| cr[:name] }
          end.uniq.sort

          summary_rows = presented_examples.map do |example|
            build_summary_row(example)
          end

          {
            criterion_names: all_criterion_names,
            rows:            summary_rows
          }
        end

        private

        def compute_completion_stats(examples)
          total = examples.size
          passed = examples.count { |e| e.status == :passed }
          failed = examples.count { |e| e.status == :failed }
          pending = examples.count { |e| e.status == :pending }
          rate = total > 0 ? (passed.to_f / total * 100).round(1) : 0.0

          {
            total:     total,
            passed:    passed,
            failed:    failed,
            pending:   pending,
            rate:      rate,
            breakdown: compute_failure_breakdown(examples)
          }
        end

        def compute_failure_breakdown(examples)
          failed_examples = examples.select { |e| e.status == :failed }
          breakdown = { assertion: 0, max_turns: 0, error: 0 }

          failed_examples.each do |example|
            if example.exception
              msg = example.exception.message.to_s.downcase
              if msg.include?("max") && msg.include?("turn")
                breakdown[:max_turns] += 1
              elsif example.evaluations&.any? { |ev| ev.hard? && !ev.passed }
                breakdown[:assertion] += 1
              else
                breakdown[:error] += 1
              end
            else
              breakdown[:assertion] += 1
            end
          end

          breakdown
        end

        public

        # Per-criterion aggregates, as written to the run JSON (`aggregates`).
        # @return [Hash{String => Hash}]
        def criteria_aggregates
          compute_criteria_stats(@run_data.examples.values)
        end

        private

        def compute_quality_stats(examples)
          all_evaluations = examples.flat_map { |e| e.evaluations || [] }

          total_evals = all_evaluations.size
          passed_evals = all_evaluations.count(&:passed)
          rate = total_evals > 0 ? (passed_evals.to_f / total_evals * 100).round(1) : 0.0

          {
            total_evals:  total_evals,
            passed_evals: passed_evals,
            rate:         rate,
            by_criterion: compute_criteria_stats(examples)
          }
        end

        # One row per criterion (an evaluation's `name`):
        #
        #   evaluated, passed, rate   how many evaluations ran and passed (rate in percent)
        #   mean_score                mean score over units, where a unit is a scenario
        #                             (all its examples and evaluations averaged
        #                             first) or, without scenarios, an example
        #   stderr                    standard error of that mean (nil below two units)
        #   units                     how many units the mean is over
        #   weighted_mean_score       score weighted by each evaluation's `weight`
        #                             (nil when no evaluation of the criterion has one)
        def compute_criteria_stats(examples)
          by_criterion = Hash.new { |hash, name| hash[name] = { evaluations: [], units: Hash.new { |h, k| h[k] = [] } } }

          examples.each do |example|
            unit = example.scenario_id || example.id
            (example.evaluations || []).each do |evaluation|
              entry = by_criterion[evaluation.name]
              entry[:evaluations] << evaluation
              entry[:units][unit] << evaluation.score.to_f
            end
          end

          stats = by_criterion.to_h do |name, entry|
            evaluations = entry[:evaluations]
            passed = evaluations.count(&:passed)
            unit_means = entry[:units].values.map { |scores| scores.sum / scores.size }

            [name, {
              evaluated:           evaluations.size,
              passed:              passed,
              rate:                (passed.to_f / evaluations.size * 100).round(1),
              mean_score:          mean(unit_means)&.round(4),
              stderr:              standard_error(unit_means)&.round(4),
              units:               unit_means.size,
              weighted_mean_score: weighted_mean(evaluations)&.round(4)
            }]
          end

          stats.sort_by { |name, _| name.to_s }.to_h
        end

        def mean(values)
          return nil if values.empty?

          values.sum / values.size
        end

        # Sample standard deviation over the square root of n
        def standard_error(values)
          return nil if values.size < 2

          average = mean(values)
          variance = values.sum { |value| (value - average)**2 } / (values.size - 1)
          Math.sqrt(variance / values.size)
        end

        def weighted_mean(evaluations)
          weighted = evaluations.select { |evaluation| evaluation.weight && evaluation.weight > 0 }
          return nil if weighted.empty?

          weighted.sum { |evaluation| evaluation.weight * evaluation.score.to_f } / weighted.sum(&:weight)
        end

        def compute_efficiency_stats(examples)
          turn_counts = examples.filter_map do |example|
            example.conversation&.turns&.size
          end

          if turn_counts.empty?
            return { avg_turns: 0.0, median_turns: 0, turn_range: "0-0" }
          end

          sorted = turn_counts.sort
          avg = (turn_counts.sum.to_f / turn_counts.size).round(1)
          median = sorted[sorted.size / 2]
          range_str = "#{sorted.first}-#{sorted.last}"

          {
            avg_turns:    avg,
            median_turns: median,
            turn_range:   range_str
          }
        end

        def compute_scenario_stats(examples)
          return [] if @run_data.scenarios.empty?

          examples_by_scenario = examples.group_by(&:scenario_id)

          @run_data.scenarios.values.map do |scenario|
            scenario_examples = examples_by_scenario[scenario.id] || []
            total = scenario_examples.size
            passed = scenario_examples.count { |e| e.status == :passed }

            {
              id:     scenario.id,
              name:   scenario.name || scenario.id,
              total:  total,
              passed: passed,
              rate:   total > 0 ? (passed.to_f / total * 100).round(1) : 0.0
            }
          end.sort_by { |s| s[:name].to_s }
        end

        def build_summary_row(example)
          has_generic_error = example[:exception] &&
                              (example[:criterion_results].nil? || example[:criterion_results].empty?)

          criterion_map = {}
          (example[:criterion_results] || []).each do |cr|
            criterion_map[cr[:name]] = {
              satisfied: cr[:satisfied],
              reasoning: cr[:reasoning]
            }
          end

          exception_summary = if has_generic_error && example[:exception]
                                "#{example[:exception][:class]}: #{example[:exception][:message]}"
                              end

          {
            id:                example[:id],
            description:       example[:description],
            status:            example[:status],
            duration:          example[:duration],
            has_generic_error: has_generic_error,
            exception_summary: exception_summary,
            criterion_map:     criterion_map
          }
        end
      end
    end
  end
end
