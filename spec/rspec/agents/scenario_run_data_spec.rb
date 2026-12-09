require "spec_helper"
require "rspec/agents"

RSpec.describe "Scenarios in the run data" do
  let(:event_bus) { RSpec::Agents::EventBus.new }
  let(:builder) { RSpec::Agents::Serialization::RunDataBuilder.new(event_bus: event_bus) }
  let(:case_class) do
    Class.new(RSpec::Agents::Scenario) do
      def identifier = self[:case_id]
      def name       = "case #{self[:case_id]}"
      def tags       = [:gold]
    end
  end

  def example_started(example_id, scenario)
    RSpec::Agents::Events::ExampleStarted.new(
      example_id: example_id, stable_id: "example:#{example_id}", canonical_path: "p", description: "d",
      full_description: "d", location: "f:1", scenario: scenario, time: Time.now
    )
  end

  before do
    builder
    event_bus.publish(RSpec::Agents::Events::SuiteStarted.new(example_count: 2, load_time: 0, seed: 1, time: Time.now))
  end

  it "records a typed scenario once, and the trial on each example" do
    scenario = case_class.new({ case_id: "a1" })
    event_bus.publish(example_started("e1", scenario.with_trial(1, of: 2)))
    event_bus.publish(example_started("e2", scenario.with_trial(2, of: 2)))

    run = builder.run_data
    expect(run.scenarios.keys).to eq(["a1"])
    expect(run.scenarios["a1"]).to have_attributes(name: "case a1", tags: [:gold])
    expect(run.example("e1")).to have_attributes(scenario_id: "a1", trial: 1)
    expect(run.example("e2")).to have_attributes(scenario_id: "a1", trial: 2)
  end

  it "records the same from a scenario that crossed a worker's JSON event stream" do
    output = StringIO.new
    worker_bus = RSpec::Agents::EventBus.new
    RSpec::Agents::Observers::RpcNotifyObserver.new(rpc_output: output, event_bus: worker_bus)
    worker_bus.publish(example_started("e1", case_class.new({ case_id: "a1" }).with_trial(2, of: 2)))

    notification = JSON.parse(output.string)
    event_bus.publish(RSpec::Agents::Events.from_hash(notification["event_type"], notification["payload"]))

    run = builder.run_data
    expect(run.scenarios["a1"]).to have_attributes(name: "case a1", tags: ["gold"])
    expect(run.example("e1")).to have_attributes(scenario_id: "a1", trial: 2)
  end

  it "keeps recording untyped scenarios by their content hash" do
    scenario = RSpec::Agents::Scenario.new({ name: "Greeting", goal: "Say hello" })
    event_bus.publish(example_started("e1", scenario))

    data = builder.run_data.scenarios[scenario.identifier]
    expect(data).to have_attributes(name: "Greeting", goal: "Say hello", tags: [])
    expect(builder.run_data.example("e1").trial).to be_nil
  end
end
