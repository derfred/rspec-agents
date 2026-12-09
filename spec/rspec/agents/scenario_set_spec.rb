require "spec_helper"
require "rspec/agents"

RSpec.describe RSpec::Agents::ScenarioSet, type: :agent do
  # Defined at file level so the nested groups below can refer to it by name.
  class ScenarioSetSpecCase < RSpec::Agents::Scenario
    def self.required_fields = %i[case_id]

    def identifier = self[:case_id]
    def name       = "case #{self[:case_id]}"
    def tags       = self[:tags] || []
  end

  let(:rows) do
    [
      { "case_id" => "a1", "tags" => %w[gold hotel] },
      { "case_id" => "b2", "tags" => %w[silver] }
    ]
  end

  # An example group with the agent DSL, as `type: :agent` gives a spec file.
  # Included explicitly: specs elsewhere in this suite run RSpec inside RSpec
  # and reset the global configuration that would include it.
  def agent_group(&block)
    RSpec.describe("Test") do
      include RSpec::Agents::DSL
      class_exec(&block)
    end
  end

  def run(group)
    group.run(RSpec::Core::NullReporter)
  end

  it "is what scenario_set returns" do
    rows = self.rows
    set = nil

    agent_group do
      set = scenario_set "cases", scenarios: rows, as: ScenarioSetSpecCase
    end

    expect(set).to be_a(described_class)
    expect(set.name).to eq("cases")
    expect(set.size).to eq(2)
    expect(set.scenarios).to all(be_a(ScenarioSetSpecCase))
  end

  it "defines no examples until looped over" do
    rows = self.rows

    group = agent_group do
      scenario_set "cases", scenarios: rows, as: ScenarioSetSpecCase
    end

    expect(group.examples).to be_empty
  end

  it "defines one example per scenario for each `it` in the loop" do
    rows = self.rows
    seen = []

    group = agent_group do
      cases = scenario_set "cases", scenarios: rows, as: ScenarioSetSpecCase

      cases.each do |c|
        it "reconciles #{c.name}" do
          seen << scenario.identifier
        end
      end
    end

    expect(group.examples.map(&:description)).to eq(["reconciles case a1", "reconciles case b2"])
    run(group)
    expect(seen).to eq(%w[a1 b2])
  end

  it "still defines examples from a block passed to scenario_set" do
    rows = self.rows

    group = agent_group do
      scenario_set "cases", scenarios: rows, as: ScenarioSetSpecCase do |c|
        it("handles #{c.name}") {}
      end
    end

    expect(group.examples.map(&:description)).to eq(["handles case a1", "handles case b2"])
  end

  it "points the examples at the spec file, not at the library" do
    rows = self.rows

    group = agent_group do
      scenario_set("cases", scenarios: rows, as: ScenarioSetSpecCase).each do |c|
        it("handles #{c.name}") {}
      end
    end

    expect(group.examples.map { |e| e.metadata[:file_path] }).to all(end_with("scenario_set_spec.rb"))
  end

  describe "tags" do
    it "applies the scenario's tags to its examples as RSpec metadata" do
      rows = self.rows

      group = agent_group do
        scenario_set("cases", scenarios: rows, as: ScenarioSetSpecCase).each do |c|
          it("handles #{c.name}") {}
        end
      end

      gold, silver = group.examples
      expect(gold.metadata).to include(gold: true, hotel: true)
      expect(gold.metadata).not_to include(:silver)
      expect(silver.metadata).to include(silver: true)
    end

    it "accepts a Hash of metadata and lets the example's own metadata win" do
      hash_tagged = Class.new(ScenarioSetSpecCase) do
        def tags = { tier: :gold, slow: true }
      end

      group = agent_group do
        scenario_set("cases", scenarios: [{ "case_id" => "a1" }], as: hash_tagged).each do |c|
          it("handles #{c.name}", slow: false) {}
        end
      end

      expect(group.examples.first.metadata).to include(tier: :gold, slow: false)
    end
  end

  describe "trials" do
    it "defines each example once per trial, naming the trial" do
      rows = self.rows

      group = agent_group do
        scenario_set("cases", scenarios: rows, as: ScenarioSetSpecCase, trials: 3).each do |c|
          it("handles #{c.name}") {}
        end
      end

      expect(group.examples.size).to eq(6)
      expect(group.examples.first(3).map(&:description))
        .to eq(["handles case a1 (trial 1/3)", "handles case a1 (trial 2/3)", "handles case a1 (trial 3/3)"])
    end

    it "gives each example its trial number through the scenario" do
      rows = self.rows
      seen = []

      group = agent_group do
        scenario_set("cases", scenarios: rows.first(1), as: ScenarioSetSpecCase, trials: 2).each do |c|
          it("handles #{c.name}") { seen << [scenario.identifier, scenario.trial] }
        end
      end

      run(group)
      expect(seen).to eq([["a1", 1], ["a1", 2]])
    end

    it "leaves descriptions and scenarios untouched without trials" do
      rows = self.rows

      group = agent_group do
        scenario_set("cases", scenarios: rows, as: ScenarioSetSpecCase).each do |c|
          it("handles #{c.name}") {}
        end
      end

      expect(group.examples.map(&:description)).to eq(["handles case a1", "handles case b2"])
      expect(group.examples.map { |e| e.metadata[:rspec_agents_scenario].trial }).to all(be_nil)
    end

    it "rejects a trial count that is not a positive integer" do
      rows = self.rows

      expect {
        agent_group do
          scenario_set "cases", scenarios: rows, as: ScenarioSetSpecCase, trials: 0
        end
      }.to raise_error(RSpec::Core::ExampleGroup::WrongScopeError, /trials must be a positive Integer/)
    end
  end

  it "rejects two scenarios with the same identifier" do
    duplicated = rows + [{ "case_id" => "a1" }]

    expect {
      agent_group do
        scenario_set "cases", scenarios: duplicated, as: ScenarioSetSpecCase
      end
    }.to raise_error(RSpec::Core::ExampleGroup::WrongScopeError, /duplicate scenario identifiers: a1/)
  end

  it "reports invalid rows when the set is declared" do
    expect {
      agent_group do
        scenario_set "cases", scenarios: [{ "tags" => [] }], as: ScenarioSetSpecCase
      end
    }.to raise_error(RSpec::Core::ExampleGroup::WrongScopeError, /Error loading scenarios for 'cases'.*case_id/m)
  end

  it "restores `it` after the loop, so later examples carry no scenario" do
    rows = self.rows

    group = agent_group do
      scenario_set("cases", scenarios: rows.first(1), as: ScenarioSetSpecCase).each do |c|
        it("handles #{c.name}") {}
      end

      it("stands alone") {}
    end

    expect(group.examples.last.metadata).not_to include(:rspec_agents_scenario)
  end
end
