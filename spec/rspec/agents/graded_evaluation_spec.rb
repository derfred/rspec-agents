require "spec_helper"
require "rspec/agents"
require "tmpdir"

RSpec.describe "Graded evaluations" do
  # A graded matcher: passes within a tolerance, and says how close it was.
  class CloseToMatcher
    def initialize(expected, tolerance:)
      @expected = expected
      @tolerance = tolerance
    end

    def matches?(actual)
      @actual = actual
      (actual - @expected).abs <= @tolerance
    end

    def score
      [1.0 - ((@actual - @expected).abs / @expected.to_f), 0.0].max
    end

    def description = "be close to #{@expected}"
    def failure_message = "expected #{@actual} to be close to #{@expected}"
    def failure_message_when_negated = "expected #{@actual} not to be close to #{@expected}"
  end

  let(:conversation) { RSpec::Agents::Conversation.new }

  def soft(target, **options)
    RSpec::Agents::DSL::SoftExpectationWrapper.new(target, conversation: conversation, **options)
  end

  def recorded
    conversation.evaluation_results.last
  end

  describe "the score of an evaluation" do
    it "is 1 or 0 for a plain matcher" do
      soft(3).to RSpec::Matchers::BuiltIn::Eq.new(3)
      expect(recorded.score).to eq(1.0)

      soft(3).to RSpec::Matchers::BuiltIn::Eq.new(4)
      expect(recorded.score).to eq(0.0)
      expect(recorded.passed).to be false
    end

    it "is the matcher's own score for a graded matcher" do
      soft(90).to CloseToMatcher.new(100, tolerance: 5)

      expect(recorded.passed).to be false
      expect(recorded.score).to be_within(0.001).of(0.9)
    end

    it "leaves pass or fail to the matcher, whatever the score" do
      soft(98).to CloseToMatcher.new(100, tolerance: 5)

      expect(recorded.passed).to be true
      expect(recorded.score).to be_within(0.001).of(0.98)
    end

    it "is clamped to 0..1" do
      soft(500).to CloseToMatcher.new(100, tolerance: 5)
      expect(recorded.score).to eq(0.0)
    end

    it "is inverted for a negated graded evaluation" do
      soft(90).not_to CloseToMatcher.new(100, tolerance: 5)

      expect(recorded.passed).to be true
      expect(recorded.score).to be_within(0.001).of(0.1)
    end

    it "is recorded for hard expectations too" do
      RSpec::Agents::DSL::HardExpectationWrapper.new(98, conversation: conversation)
                                                .to CloseToMatcher.new(100, tolerance: 5)

      expect(recorded.mode).to eq(:hard)
      expect(recorded.score).to be_within(0.001).of(0.98)
    end
  end

  describe "`criterion:` and `weight:`" do
    it "names the criterion and carries the weight" do
      soft(90, name: "lodging.room", weight: 12_000).to CloseToMatcher.new(100, tolerance: 5)

      expect(recorded.name).to eq("lodging.room")
      expect(recorded.weight).to eq(12_000.0)
      expect(recorded.description).to eq("be close to 100")
    end

    it "defaults the criterion to the matcher's description and the weight to none" do
      soft(90).to CloseToMatcher.new(100, tolerance: 5)

      expect(recorded.name).to eq("be close to 100")
      expect(recorded.weight).to be_nil
    end

    it "is what `evaluate` passes through", type: :agent do
      wrapper = evaluate(90, criterion: :grand_total, weight: 2)

      expect(wrapper).to be_a(RSpec::Agents::DSL::SoftExpectationWrapper)
      wrapper.to CloseToMatcher.new(100, tolerance: 5)
      expect(conversation.evaluation_results.last).to have_attributes(name: "grand_total", weight: 2.0)
    end
  end

  describe "the recorded event" do
    it "carries name, score and weight to observers" do
      events = []
      bus = RSpec::Agents::EventBus.new
      bus.subscribe { |event| events << event }
      conversation = RSpec::Agents::Conversation.new(event_bus: bus)

      RSpec::Agents::DSL::SoftExpectationWrapper.new(90, conversation: conversation, name: "total", weight: 3)
                                                .to CloseToMatcher.new(100, tolerance: 5)

      event = events.grep(RSpec::Agents::Events::EvaluationRecorded).last
      expect(event).to have_attributes(name: "total", weight: 3.0)
      expect(event.score).to be_within(0.001).of(0.9)
    end

    it "survives the trip through a worker's JSON event stream" do
      event = RSpec::Agents::Events::EvaluationRecorded.new(
        example_id: "e1", turn_number: 0, mode: :soft, type: :custom, description: "d", passed: false,
        failure_message: nil, metadata: {}, time: Time.now, name: "total", score: 0.4, weight: 3.0
      )

      revived = RSpec::Agents::Events.from_hash("EvaluationRecorded", JSON.parse(event.to_h.to_json))
      expect(revived).to have_attributes(name: "total", score: 0.4, weight: 3.0)
    end

    it "can still be built without the new fields" do
      event = RSpec::Agents::Events::EvaluationRecorded.new(
        example_id: "e1", turn_number: 0, mode: :soft, type: :custom, description: "d", passed: true,
        failure_message: nil, metadata: {}, time: Time.now
      )

      expect(event).to have_attributes(name: nil, score: nil, weight: nil)
    end
  end

  describe "aggregates" do
    S = RSpec::Agents::Serialization

    def evaluation(name, score, weight: nil, passed: score >= 0.95)
      S::EvaluationData.new(name: name, description: name, passed: passed, timestamp: Time.now,
                            mode: :soft, type: :custom, score: score, weight: weight)
    end

    def example(id, scenario_id: nil, evaluations: [])
      S::ExampleData.new(id: id, file: "f", description: id, location: "f:1", started_at: Time.now,
                         status: :passed, scenario_id: scenario_id, evaluations: evaluations)
    end

    def run_data(*examples)
      S::RunData.new(run_id: "r", started_at: Time.now).tap { |run| examples.each { |e| run.add_example(e) } }
    end

    def criteria(run)
      S::RunDataAggregator.new(run).criteria_aggregates
    end

    it "reports the mean score and its standard error per criterion" do
      run = run_data(
        example("e1", evaluations: [evaluation("total", 1.0)]),
        example("e2", evaluations: [evaluation("total", 0.5)]),
        example("e3", evaluations: [evaluation("total", 0.0)])
      )

      stats = criteria(run)["total"]
      expect(stats).to include(evaluated: 3, passed: 1, rate: 33.3, units: 3, mean_score: 0.5)
      # sd of [1, 0.5, 0] is 0.5; over sqrt(3)
      expect(stats[:stderr]).to be_within(0.0001).of(0.2887)
    end

    it "averages a scenario's examples before averaging across scenarios" do
      run = run_data(
        example("a#1", scenario_id: "a", evaluations: [evaluation("total", 1.0)]),
        example("a#2", scenario_id: "a", evaluations: [evaluation("total", 1.0)]),
        example("a#3", scenario_id: "a", evaluations: [evaluation("total", 1.0)]),
        example("b#1", scenario_id: "b", evaluations: [evaluation("total", 0.0)])
      )

      # Three perfect examples of one scenario do not outvote the other scenario
      expect(criteria(run)["total"]).to include(evaluated: 4, units: 2, mean_score: 0.5)
    end

    it "gives no standard error for a single unit" do
      run = run_data(example("e1", evaluations: [evaluation("total", 1.0)]))

      expect(criteria(run)["total"]).to include(units: 1, mean_score: 1.0, stderr: nil)
    end

    it "weights scores by each evaluation's weight" do
      run = run_data(
        example("e1", evaluations: [
          evaluation("money", 1.0, weight: 12_000),
          evaluation("money", 0.0, weight: 900),
          evaluation("money", 0.0, weight: 40)
        ])
      )

      stats = criteria(run)["money"]
      expect(stats[:weighted_mean_score]).to be_within(0.0001).of(12_000 / 12_940.0)
    end

    it "leaves the weighted mean out when nothing is weighted, and unweighted results out of it" do
      run = run_data(
        example("e1", evaluations: [evaluation("plain", 1.0), evaluation("mixed", 0.0), evaluation("mixed", 1.0, weight: 5)])
      )

      expect(criteria(run)["plain"][:weighted_mean_score]).to be_nil
      expect(criteria(run)["mixed"][:weighted_mean_score]).to eq(1.0)
    end

    it "scores evaluations read from an older run file by pass or fail" do
      old = S::EvaluationData.from_h("name" => "total", "description" => "total", "passed" => true,
                                     "timestamp" => Time.now.iso8601)

      expect(old.score).to eq(1.0)
      expect(old.weight).to be_nil
    end

    it "is written to the run JSON and ignored on the way back in" do
      run = run_data(example("e1", evaluations: [evaluation("total", 0.9, weight: 2)]))

      Dir.mktmpdir do |dir|
        path = File.join(dir, "run.json")
        S::JsonFile.write(path, run)

        json = JSON.parse(File.read(path))
        expect(json.dig("aggregates", "criteria", "total")).to include("mean_score" => 0.9, "weighted_mean_score" => 0.9)
        expect(json.dig("examples", "e1", "evaluations", 0)).to include("score" => 0.9, "weight" => 2.0)

        restored = S::JsonFile.read(path)
        expect(restored.example("e1").evaluations.first).to have_attributes(score: 0.9, weight: 2.0)
      end
    end

    it "shows the scores in the HTML report" do
      run = run_data(
        example("e1", evaluations: [evaluation("total", 1.0, weight: 3)]),
        example("e2", evaluations: [evaluation("total", 0.5, weight: 1)])
      )

      html = S::TestSuiteRenderer.new(run).render_to_string
      expect(html).to include("0.75 ± 0.25")
      expect(html).to include("0.88")
    end
  end
end
