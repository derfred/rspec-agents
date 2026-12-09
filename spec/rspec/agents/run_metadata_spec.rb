require "spec_helper"
require "rspec/agents"
require "tmpdir"

RSpec.describe "Run header metadata" do
  let(:adapter) do
    Class.new(RSpec::Agents::Agents::Base) do
      def self.name = "BookingAdapter"
      def self.run_metadata = { model: "claude-sonnet-5", prompt_digest: "abc123" }
    end
  end

  around do |example|
    original = RSpec::Agents.configuration
    RSpec::Agents.reset_configuration!
    example.run
  ensure
    RSpec::Agents.instance_variable_set(:@configuration, original)
  end

  describe "RSpec::Agents::Agents::Base.run_metadata" do
    it "is empty unless an adapter says otherwise" do
      expect(RSpec::Agents::Agents::Base.run_metadata).to eq({})
    end
  end

  describe "RSpec::Agents.run_metadata" do
    it "always names the versions" do
      expect(RSpec::Agents.run_metadata).to eq(versions: { rspec_agents: RSpec::Agents::VERSION, ruby: RUBY_VERSION })
    end

    it "takes the agent section from the configured adapter class" do
      RSpec::Agents.configure { |config| config.agent = adapter }

      expect(RSpec::Agents.run_metadata[:agent])
        .to eq(adapter: "BookingAdapter", model: "claude-sonnet-5", prompt_digest: "abc123")
    end

    it "names an adapter that has nothing to add" do
      plain = Class.new(RSpec::Agents::Agents::Base) { def self.name = "PlainAdapter" }
      RSpec::Agents.configure { |config| config.agent = plain }

      expect(RSpec::Agents.run_metadata[:agent]).to eq(adapter: "PlainAdapter")
    end

    it "takes the judge section from the configured LLM" do
      llm = double("llm", model_info: "Anthropic claude-sonnet-5")
      RSpec::Agents.configure { |config| config.llm = llm }

      expect(RSpec::Agents.run_metadata[:judge]).to eq(model: "Anthropic claude-sonnet-5")
    end

    it "takes the custom section from config.run_metadata, as a hash or a block" do
      RSpec::Agents.configure { |config| config.run_metadata = { dataset: "benchmark/v1" } }
      expect(RSpec::Agents.run_metadata[:custom]).to eq(dataset: "benchmark/v1")

      RSpec::Agents.configure { |config| config.run_metadata { { dataset: "benchmark/v2" } } }
      expect(RSpec::Agents.run_metadata[:custom]).to eq(dataset: "benchmark/v2")
    end

    it "records a failing source as its error instead of stopping the run" do
      broken = Class.new(RSpec::Agents::Agents::Base) do
        def self.name = "BrokenAdapter"
        def self.run_metadata = raise("no prompt store")
      end
      RSpec::Agents.configure { |config| config.agent = broken }

      header = nil
      expect { header = RSpec::Agents.run_metadata }.to output(/run metadata \(agent\) failed/).to_stderr
      expect(header[:agent]).to eq(adapter: "BrokenAdapter", error: "RuntimeError: no prompt store")
    end
  end

  describe "in the run data" do
    let(:event_bus) { RSpec::Agents::EventBus.new }
    let(:builder) { RSpec::Agents::Serialization::RunDataBuilder.new(event_bus: event_bus) }

    def suite_started(**attributes)
      RSpec::Agents::Events::SuiteStarted.new(example_count: 1, load_time: 0.1, seed: 1, time: Time.now, **attributes)
    end

    it "is stored from the event that starts the suite" do
      builder
      event_bus.publish(suite_started(metadata: { agent: { model: "m" } }))

      expect(builder.run_data.metadata.to_h).to eq(agent: { model: "m" })
    end

    it "is empty for a suite started without one" do
      builder
      event_bus.publish(suite_started)

      expect(builder.run_data.metadata.to_h).to eq({})
    end

    it "keeps the first worker's header when several report in" do
      builder
      event_bus.publish(suite_started(metadata: { agent: { model: "first" } }))
      event_bus.publish(suite_started(metadata: { agent: { model: "second" } }))

      expect(builder.run_data.metadata.to_h).to eq(agent: { model: "first" })
    end

    it "survives a worker's JSON event stream and the run file" do
      event = suite_started(metadata: { agent: { model: "m" }, custom: { dataset: "v1" } })
      revived = RSpec::Agents::Events.from_hash("SuiteStarted", JSON.parse(event.to_h.to_json))
      builder
      event_bus.publish(revived)

      Dir.mktmpdir do |dir|
        path = File.join(dir, "run.json")
        RSpec::Agents::Serialization::JsonFile.write(path, builder.run_data)

        expect(JSON.parse(File.read(path))["metadata"]).to eq("agent" => { "model" => "m" }, "custom" => { "dataset" => "v1" })
        expect(RSpec::Agents::Serialization::JsonFile.read(path).metadata[:custom]).to eq("dataset" => "v1")
      end
    end
  end
end
