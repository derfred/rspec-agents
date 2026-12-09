module RSpec
  module Agents
    # Represents the result of a single evaluation (soft or hard)
    # Soft evaluations record quality metrics without affecting test pass/fail
    # Hard evaluations enforce requirements that must be met
    class EvaluationResult
      attr_reader :mode, :type, :description, :passed, :failure_message, :metadata, :name, :score, :weight

      # @param mode [Symbol] :soft or :hard
      # @param type [Symbol] Type of assertion (:quality, :grounding, :tool_call, etc.)
      # @param description [String] Human-readable description
      # @param passed [Boolean] Whether evaluation passed
      # @param failure_message [String, nil] Reason for failure
      # @param metadata [Hash] Additional context (turn_number, topic, criterion_name, etc.)
      # @param name [String, Symbol, nil] Criterion the result counts towards; defaults to the description
      # @param score [Numeric, nil] Graded result between 0 and 1; defaults to 1 or 0 from `passed`
      # @param weight [Numeric, nil] Weight in weighted aggregates
      def initialize(mode:, type:, description:, passed:, failure_message: nil, metadata: {},
                     name: nil, score: nil, weight: nil)
        @mode = mode
        @type = type
        @description = description
        @passed = passed
        @failure_message = failure_message
        @metadata = metadata
        @name = (name || description).to_s
        @score = score.nil? ? (passed ? 1.0 : 0.0) : score.to_f
        @weight = weight&.to_f
      end

      def soft?
        @mode == :soft
      end

      def hard?
        @mode == :hard
      end

      def to_h
        {
          mode:            @mode,
          type:            @type,
          description:     @description,
          passed:          @passed,
          failure_message: @failure_message,
          metadata:        @metadata,
          name:            @name,
          score:           @score,
          weight:          @weight
        }
      end
    end
  end
end
