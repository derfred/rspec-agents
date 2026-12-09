require "json"
require_relative "scenario"

module RSpec
  module Agents
    # Loads scenarios from external data sources
    # Currently supports JSON files with plans for YAML and programmatic generation
    #
    # @example Loading from JSON file
    #   scenarios = ScenarioLoader.load("scenarios/venues.json")
    #   scenarios.each do |scenario|
    #     puts scenario[:name]
    #   end
    #
    class ScenarioLoader
      class LoadError < StandardError; end
      class ValidationError < StandardError; end

      # Load scenarios from a data source
      # @param source [String] File path to JSON file
      # @param base_path [String, nil] Base directory for resolving relative paths
      # @param as [Class] Scenario class each row is built with
      # @return [Array<Scenario>] Array of loaded scenarios
      # @raise [LoadError] If file cannot be loaded
      # @raise [ValidationError] If scenario data is invalid
      def self.load(source, base_path: nil, as: Scenario)
        if source.is_a?(String) && (source.end_with?(".json") || source.end_with?(".JSON"))
          load_json(source, base_path: base_path, as: as)
        else
          raise LoadError, "Unsupported scenario source: #{source}. Only .json files are currently supported."
        end
      end

      # Load scenarios from an inline array of hashes
      # @param scenarios_array [Array<Hash>] Array of scenario data hashes
      # @param as [Class] Scenario class each row is built with
      # @return [Array<Scenario>] Array of loaded scenarios
      # @raise [ValidationError] If scenario data is invalid
      def self.load_from_array(scenarios_array, as: Scenario)
        parse_scenarios(scenarios_array, "inline array", as)
      end

      # Load scenarios from JSON file
      # @param file_path [String] Path to JSON file
      # @param base_path [String, nil] Base directory for resolving relative paths
      # @param as [Class] Scenario class each row is built with
      # @return [Array<Scenario>] Array of loaded scenarios
      # @raise [LoadError] If file cannot be loaded
      # @raise [ValidationError] If JSON structure is invalid
      def self.load_json(file_path, base_path: nil, as: Scenario)
        resolved_path = resolve_path(file_path, base_path)

        unless File.exist?(resolved_path)
          raise LoadError, "Scenario file not found: #{resolved_path}"
        end

        begin
          content = File.read(resolved_path, encoding: "UTF-8")
          data = JSON.parse(content)
        rescue JSON::ParserError => e
          raise LoadError, "Invalid JSON in scenario file #{resolved_path}: #{e.message}"
        rescue Errno::EACCES => e
          raise LoadError, "Permission denied reading scenario file #{resolved_path}: #{e.message}"
        rescue StandardError => e
          raise LoadError, "Error reading scenario file #{resolved_path}: #{e.message}"
        end

        parse_scenarios(data, resolved_path, as)
      end

      # Build one scenario per row. The loader checks only the structure (an
      # array of objects); what a row must contain is the scenario class's
      # business (Scenario.required_fields, Scenario#validate!). Every invalid
      # row is reported, not just the first.
      # @param data [Object] Parsed JSON data
      # @param file_path [String] Original file path (for error messages)
      # @param scenario_class [Class] Scenario class each row is built with
      # @return [Array<Scenario>] Array of scenarios
      # @raise [ValidationError] If data structure is invalid
      def self.parse_scenarios(data, file_path, scenario_class = Scenario)
        unless data.is_a?(Array)
          raise ValidationError, "Scenario file #{file_path} must contain a JSON array, got #{data.class}"
        end

        errors = []
        scenarios = data.each_with_index.filter_map do |row, index|
          build_scenario(scenario_class, row, index)
        rescue Scenario::Invalid, KeyError, ArgumentError, TypeError => e
          errors << "Scenario at index #{index} in #{file_path}: #{e.message}"
          nil
        end

        raise ValidationError, errors.join("\n") unless errors.empty?

        scenarios
      end

      # @raise [Scenario::Invalid]
      def self.build_scenario(scenario_class, row, index)
        raise Scenario::Invalid, "must be a hash, got #{row.class}" unless row.is_a?(Hash)

        if scenario_class.respond_to?(:build)
          scenario_class.build(row, index: index)
        else
          scenario_class.new(row, index: index).tap { |s| s.validate! if s.respond_to?(:validate!) }
        end
      end

      # Resolve file path relative to base path or absolute
      # @param file_path [String] File path (relative or absolute)
      # @param base_path [String, nil] Base directory for relative paths
      # @return [String] Resolved absolute path
      def self.resolve_path(file_path, base_path)
        return File.expand_path(file_path) if File.absolute_path?(file_path)

        if base_path
          File.expand_path(file_path, base_path)
        else
          File.expand_path(file_path)
        end
      end

      private_class_method :parse_scenarios, :build_scenario, :resolve_path
    end
  end
end
