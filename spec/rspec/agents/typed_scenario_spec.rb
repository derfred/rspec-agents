require "spec_helper"
require "rspec/agents"
require "tmpdir"

RSpec.describe "Typed scenarios" do
  # A scenario class as an application would write one: its own required
  # fields, its own identity, tags computed from the row.
  let(:case_class) do
    Class.new(RSpec::Agents::Scenario) do
      def self.required_fields = %i[case_id targets]

      def identifier = self[:case_id]
      def name       = "case #{self[:case_id]}"
      def tags       = [self[:tier].to_sym]

      def validate!
        super
        invalid!("targets must not be empty") if self[:targets].empty?
      end
    end
  end

  let(:rows) do
    [
      { "case_id" => "a1", "tier" => "gold", "targets" => [1] },
      { "case_id" => "b2", "tier" => "silver", "targets" => [2, 3] }
    ]
  end

  describe RSpec::Agents::Scenario do
    it "does not validate on new, so partial scenarios stay constructible" do
      expect { described_class.new({ id: "x" }) }.not_to raise_error
    end

    it "validates the base required fields on build" do
      expect { described_class.build({ name: "only a name" }) }
        .to raise_error(RSpec::Agents::Scenario::Invalid, /missing required fields: goal/)
    end

    it "defaults name to the row's name, then its id, and tags to none" do
      expect(described_class.new({ name: "N", id: "i" }).name).to eq("N")
      expect(described_class.new({ id: "i" }).name).to eq("i")
      expect(described_class.new({}).tags).to eq([])
    end

    it "lets a subclass declare its own required fields" do
      expect { case_class.build({ "case_id" => "a1" }) }
        .to raise_error(RSpec::Agents::Scenario::Invalid, /missing required fields: targets/)
      expect { case_class.build(rows.first) }.not_to raise_error
    end

    it "runs the subclass's own checks" do
      expect { case_class.build({ "case_id" => "a1", "tier" => "gold", "targets" => [] }) }
        .to raise_error(RSpec::Agents::Scenario::Invalid, /targets must not be empty/)
    end

    it "takes identifier, name and tags from the subclass" do
      scenario = case_class.build(rows.first)

      expect(scenario.identifier).to eq("a1")
      expect(scenario.name).to eq("case a1")
      expect(scenario.tags).to eq([:gold])
    end

    it "keeps the identifier when a label in the row changes" do
      relabelled = rows.first.merge("targets" => [99])

      expect(case_class.build(relabelled).identifier).to eq(case_class.build(rows.first).identifier)
    end

    describe "#with_trial" do
      it "returns a copy carrying the trial, leaving the original without one" do
        scenario = case_class.build(rows.first)
        trial = scenario.with_trial(2, of: 3)

        expect(trial.trial).to eq(2)
        expect(trial.trial_count).to eq(3)
        expect(trial.identifier).to eq("a1")
        expect(trial).to be_a(case_class)
        expect(scenario.trial).to be_nil
      end
    end

    describe "#serialize" do
      it "carries what the class computed alongside the row" do
        serialized = case_class.build(rows.first).with_trial(2, of: 3).serialize

        expect(serialized).to include(identifier: "a1", name: "case a1", tags: [:gold], trial: 2, trial_count: 3)
        expect(serialized[:data]).to include(case_id: "a1")
      end
    end
  end

  describe RSpec::Agents::ScenarioLoader do
    it "builds rows with the class given as `as:`" do
      scenarios = described_class.load_from_array(rows, as: case_class)

      expect(scenarios).to all(be_a(case_class))
      expect(scenarios.map(&:identifier)).to eq(%w[a1 b2])
    end

    it "does not ask a typed class for name and goal" do
      expect { described_class.load_from_array(rows, as: case_class) }.not_to raise_error
    end

    it "still requires name and goal without `as:`" do
      expect { described_class.load_from_array(rows) }
        .to raise_error(RSpec::Agents::ScenarioLoader::ValidationError, /missing required fields: name, goal/)
    end

    it "reports every invalid row at once, each with its index" do
      bad = [{ "case_id" => "a1" }, rows.first, { "tier" => "gold", "targets" => [1] }, "not a hash"]

      expect { described_class.load_from_array(bad, as: case_class) }
        .to raise_error(RSpec::Agents::ScenarioLoader::ValidationError) { |error|
          expect(error.message.lines.size).to eq(3)
          expect(error.message).to match(/index 0 .*missing required fields: targets/)
          expect(error.message).to match(/index 2 .*missing required fields: case_id/)
          expect(error.message).to match(/index 3 .*must be a hash/)
        }
    end

    it "reports a row the class's constructor rejects" do
      strict = Class.new(RSpec::Agents::Scenario) do
        def initialize(data, index: nil)
          super
          @amount = Integer(data.fetch("amount"))
        end
      end

      expect { described_class.load_from_array([{ "amount" => "12" }, {}, { "amount" => "x" }], as: strict) }
        .to raise_error(RSpec::Agents::ScenarioLoader::ValidationError, /index 1 .*amount.*\n.*index 2 /)
    end

    it "loads a typed set from a JSON file" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "cases.json")
        File.write(path, JSON.generate(rows))

        expect(described_class.load(path, as: case_class).map(&:name)).to eq(["case a1", "case b2"])
      end
    end
  end

  describe RSpec::Agents::StableExampleId do
    let(:example) do
      group = double("group", parent_groups: [double(description: "Agent")])
      double("example", example_group: group, description: "reconciles")
    end

    it "is built from the class's identifier" do
      id = described_class.generate(example, scenario: case_class.build(rows.first))

      expect(id.canonical_path).to eq("Agent::reconciles@a1")
    end

    it "gives trial 1 the id of a run without trials, and later trials their own" do
      scenario = case_class.build(rows.first)
      plain = described_class.generate(example, scenario: scenario)
      first = described_class.generate(example, scenario: scenario.with_trial(1, of: 3))
      second = described_class.generate(example, scenario: scenario.with_trial(2, of: 3))

      expect(first.to_s).to eq(plain.to_s)
      expect(second.canonical_path).to eq("Agent::reconciles@a1#trial2")
      expect(second.to_s).not_to eq(plain.to_s)
    end
  end
end
