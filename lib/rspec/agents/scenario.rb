require "digest"
require "json"

module RSpec
  module Agents
    # Immutable wrapper for scenario data
    # Provides stable identifiers and hash-like access to scenario attributes
    #
    # Scenarios are data-driven test instances that parameterize the user simulator
    # while maintaining a stable topic graph structure.
    #
    # @example Basic usage
    #   scenario = Scenario.new(
    #     id: "corporate_workshop",
    #     name: "Corporate workshop in Stuttgart",
    #     goal: "Find a venue for 50 people",
    #     context: ["Works at Acme GmbH"],
    #     personality: "Professional"
    #   )
    #   scenario[:goal] # => "Find a venue for 50 people"
    #   scenario.identifier # => "scenario_a1b2c3d4"
    #
    #
    # == Typed scenarios
    #
    # Subclass Scenario to give a scenario set its own row type
    # (`scenario_set "cases", from: "cases.json", as: ReconciliationCase`).
    # The subclass owns its validation and may override what the framework
    # asks of every scenario:
    #
    #   identifier   stable id used to match an example across runs
    #                (default: a hash of the whole row)
    #   name         shown in reports (default: the row's name, then id)
    #   tags         RSpec metadata applied to each generated example
    #   to_h         the row as stored in the run data
    #
    # @example
    #   class ReconciliationCase < RSpec::Agents::Scenario
    #     def self.required_fields = %i[case_id targets]
    #
    #     def identifier = self[:case_id]
    #     def tags       = [self[:tier].to_sym]
    #
    #     def validate!
    #       super
    #       invalid!("targets must not be empty") if self[:targets].empty?
    #     end
    #   end
    #
    class Scenario
      # Raised by #validate! for a row the scenario class does not accept.
      class Invalid < StandardError; end

      # Type checks applied by the base class to the fields it knows about.
      FIELD_TYPES = { name: String, goal: String, context: Array, personality: String, verification: Hash }.freeze

      attr_reader :data, :index, :trial, :trial_count

      # Fields every row must carry. Override in a subclass.
      # @return [Array<Symbol>]
      def self.required_fields
        %i[name goal]
      end

      # Build and validate a scenario from a row. This is what the loader
      # calls; `new` alone does not validate.
      # @raise [Invalid]
      def self.build(data, index: nil)
        new(data, index: index).tap(&:validate!)
      end

      # @param data [Hash] Scenario attributes
      # @param index [Integer, nil] Optional index in scenario set
      def initialize(data, index: nil)
        @data = data.is_a?(Hash) ? data.transform_keys(&:to_sym) : {}
        @index = index
        @trial = nil
        @trial_count = nil
      end

      # Check this row. The base class checks `required_fields` and the types
      # of the simulator fields; subclasses add their own checks and call super
      # (or not, to replace them).
      # @raise [Invalid]
      def validate!
        missing = self.class.required_fields.reject { |field| @data.key?(field.to_sym) }
        invalid!("is missing required fields: #{missing.join(', ')}") unless missing.empty?

        FIELD_TYPES.each do |field, type|
          value = @data[field]
          next if value.nil? || value.is_a?(type)

          invalid!("field '#{field}' must be #{type}, got #{value.class}")
        end
      end

      # Name shown in reports and logs
      # @return [String, nil]
      def name
        @data[:name] || @data[:id]
      end

      # RSpec metadata for the examples generated from this scenario: an Array
      # of tags (`[:gold, :hotel]`) or a Hash (`{ tier: :gold }`), so that
      # `--tag gold` selects them.
      # @return [Array<Symbol>, Hash]
      def tags
        []
      end

      # A copy of this scenario for one of several repeated trials.
      # @param number [Integer] 1-based trial number
      # @param of [Integer] number of trials
      # @return [Scenario]
      def with_trial(number, of:)
        copy = dup
        copy.instance_variable_set(:@trial, number)
        copy.instance_variable_set(:@trial_count, of)
        copy
      end

      # What travels in events and run data: the row plus what the scenario
      # class computed from it.
      # @return [Hash]
      def serialize
        {
          identifier:  identifier,
          name:        name,
          tags:        tags,
          trial:       @trial,
          trial_count: @trial_count,
          data:        to_h
        }
      end

      # Access scenario data by key
      # @param key [Symbol, String] Attribute name
      # @return [Object, nil] Attribute value
      def [](key)
        @data[key.to_sym]
      end

      # Enable dot notation access to scenario data
      # @param method_name [Symbol] Attribute name
      # @param args [Array] Method arguments (unused)
      # @return [Object, nil] Attribute value
      def method_missing(method_name, *args)
        if @data.key?(method_name.to_sym)
          @data[method_name.to_sym]
        else
          super
        end
      end

      # Check if method corresponds to scenario data key
      # @param method_name [Symbol] Method name
      # @param include_private [Boolean] Include private methods
      # @return [Boolean]
      def respond_to_missing?(method_name, include_private = false)
        @data.key?(method_name.to_sym) || super
      end

      # Generate stable identifier for this scenario
      # Uses SHA256 hash of normalized scenario data
      # @return [String] Identifier in format "scenario_XXXXXXXX"
      def identifier
        @identifier ||= begin
          # Normalize data for consistent hashing
          normalized = normalize_for_hash(@data)
          hash_value = Digest::SHA256.hexdigest(normalized.to_json)
          "scenario_#{hash_value[0..7]}"
        end
      end

      # Convert to hash
      # @return [Hash]
      def to_h
        @data.dup
      end

      # Convert to JSON
      # @param options [Hash] JSON generation options
      # @return [String]
      def to_json(*options)
        @data.to_json(*options)
      end

      # Human-readable representation
      # @return [String]
      def inspect
        "#<Scenario:#{identifier} \"#{name || 'unnamed'}\">"
      end

      # String representation
      # @return [String]
      def to_s
        inspect
      end

      # Equality comparison
      # @param other [Scenario]
      # @return [Boolean]
      def ==(other)
        other.is_a?(Scenario) && other.data == @data
      end

      alias_method :eql?, :==

      # Hash code for use in hashes and sets
      # @return [Integer]
      def hash
        @data.hash
      end

      private

      # @raise [Invalid]
      def invalid!(message)
        raise Invalid, message
      end

      # Normalize data structure for consistent hashing
      # Sorts hash keys recursively to ensure same data produces same hash
      # @param obj [Object] Data to normalize
      # @return [Object] Normalized data
      def normalize_for_hash(obj)
        case obj
        when Hash
          obj.keys.sort.each_with_object({}) do |key, result|
            result[key.to_s] = normalize_for_hash(obj[key])
          end
        when Array
          obj.map { |item| normalize_for_hash(item) }
        else
          obj
        end
      end
    end
  end
end
