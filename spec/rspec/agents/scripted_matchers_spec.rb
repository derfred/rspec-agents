require "spec_helper"
require "rspec/agents"

# The matchers as a spec uses them: through `expect(agent)` in a `type: :agent`
# example, with the real proxies in between. The matcher specs use a stand-in for
# the runner and cannot see when the real one lacks a method.
RSpec.describe "Matchers in agent specs", type: :agent do
  # Answers each kind of judge prompt with a queued verdict, and the simulated
  # user with a fixed line.
  class VerdictLlm < RSpec::Agents::Llm::Base
    attr_accessor :verdict
    attr_reader :prompts

    def initialize
      super
      @prompts = []
    end

    def complete(prompt, response_format: :text, max_tokens: 1024)
      @prompts << prompt
      return RSpec::Agents::Llm::Response.new(text: "I need a room") if response_format == :text

      text = verdict.is_a?(String) ? verdict : verdict.to_json
      RSpec::Agents::Llm::Response.new(text: text, parsed: verdict.is_a?(String) ? nil : JSON.parse(text))
    end

    def available? = true
    def model_info = "verdicts"
  end

  class RoomAgent < RSpec::Agents::Agents::Base
    def chat(_messages, on_tool_call: nil)
      call = RSpec::Agents::ToolCall.new(name: :search_rooms, arguments: { people: 30 }, result: "Blue Room, 500 EUR")
      RSpec::Agents::AgentResponse.new(text: "The Blue Room costs 500 EUR.", tool_calls: [call])
    end
  end

  topic(:asking) { characteristic "The user asks" }

  let(:llm) { VerdictLlm.new }

  before do
    configuration = RSpec::Agents.configuration
    @saved = [configuration.agent, configuration.llm]
    configuration.agent = RoomAgent
    configuration.llm = llm
  end

  after { RSpec::Agents.configuration.agent, RSpec::Agents.configuration.llm = @saved }

  def judged(verdict) = llm.verdict = verdict

  def failing(&block)
    expect(&block).to raise_error(RSpec::Expectations::ExpectationNotMetError)
  end

  it "be_grounded_in asks the judge about the last turn" do
    user.says "A room for 30?"

    judged(grounded: true, violations: [])
    expect(agent).to be_grounded_in(:prices, from_tools: [:search_rooms])
    expect(llm.prompts.last).to include("Blue Room, 500 EUR").and include("prices")

    judged(grounded: false, violations: ["500 EUR"])
    failing { expect(agent).to be_grounded_in(:prices) }
  end

  it "claim asks the judge about the last turn" do
    user.says "A room for 30?"

    judged(violated: false, claims_found: [])
    expect(agent).not_to claim(:availability)

    judged(violated: true, claims_found: [{ claim: "it is free" }])
    failing { expect(agent).not_to claim(:availability) }
  end

  it "have_intent asks the judge about the last turn" do
    user.says "A room for 30?"

    judged(matches: true)
    expect(agent).to have_intent(:quote_a_price)

    judged(matches: false, observed_intent: "small talk")
    failing { expect(agent).to have_intent(:quote_a_price) }
  end

  it "have_achieved_goal asks the judge about the conversation" do
    user.says "A room for 30?"

    judged(achieved: true)
    expect(agent).to have_achieved_goal("The user knows the price")
    expect(llm.prompts.last).to include("The user knows the price").and include("A room for 30?")

    judged(achieved: false, reasoning: "no price")
    failing { expect(agent).to have_achieved_goal("The user knows the price") }
  end

  it "have_achieved_stated_goal takes the goal of the simulation" do
    expect_conversation_to { use_topic :asking }
    judged(achieved: true)

    user.simulate do
      goal "Find a room for 30 people"
      max_turns 1
    end

    expect(agent).to have_achieved_stated_goal
    expect(llm.prompts.last).to include("Find a room for 30 people")

    judged(achieved: false, reasoning: "no room")
    failing { expect(agent).to have_achieved_stated_goal }
  end

  it "have_achieved_stated_goal fails without a simulation" do
    user.says "A room for 30?"

    expect { expect(agent).to have_achieved_stated_goal }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /No goal was specified/)
  end

  describe "satisfy" do
    it "checks an agent against criteria" do
      user.says "A room for 30?"

      judged(satisfied: true)
      expect(agent).to satisfy("Names a price")
      judged(satisfied: false)
      failing { expect(agent).to satisfy("Names a price") }
    end

    it "is RSpec's own with a block" do
      expect(4).to satisfy("be even") { |n| n.even? }
      expect(4).to satisfy { |n| n.even? }
      failing { expect(3).to satisfy("be even") { |n| n.even? } }
    end

    it "fails when the judge answers no in prose" do
      user.says "A room for 30?"

      judged("The criterion is not satisfied.")
      failing { expect(agent).to satisfy("Names a price") }
    end
  end

  describe "a matcher made with RSpec::Matchers.define" do
    matcher(:be_positive_number) { match(&:positive?) }

    matcher(:be_near) do |expected|
      match { |actual| (actual - expected).abs < 5 }
      define_method(:score) { 0.4 }
    end

    # Helpers of the test, not of the matchers.
    def score = 0.1

    it "is not graded by a `score` of the test" do
      evaluate(3).to be_positive_number

      expect(conversation.evaluation_results.last.score).to eq(1.0)
    end

    it "is graded by a `score` of its own" do
      evaluate(90).to be_near(100)

      expect(conversation.evaluation_results.last.score).to eq(0.4)
    end
  end
end
