require "spec_helper"
require "rspec/agents"

# What the prompt builders make of a judge that answered in prose.
RSpec.describe "Answers of the judge that are not JSON" do
  builders = RSpec::Agents::PromptBuilders

  { "satisfied" => builders::CriterionEvaluation, "achieved" => builders::GoalAchievementEvaluation }.each do |word, builder|
    describe builder.name do
      ["The criterion is #{word}.",
       "Yes, #{word}. No complaints.",
       %(verdict = "#{word}": true),
       "**#{word.capitalize}**: the agent did all of it."].each do |text|
        it "reads #{text.inspect} as yes" do
          expect(builder.parse(text)).to include(word.to_sym => true, reasoning: text)
        end
      end

      ["The criterion is not #{word}.",
       "Not fully #{word}.",
       "It isn't #{word}.",
       "It isn’t #{word}.",
       "#{word}: no",
       "#{word.capitalize}: false",
       "I cannot say whether it is #{word}.",
       "One part is #{word}. As a whole it is not #{word}.",
       %("#{word}": false, although it could be #{word}),
       "un#{word}",
       "The agent was rude.",
       ""].each do |text|
        it "reads #{text.inspect} as no" do
          expect(builder.parse(text)).to include(word.to_sym => false, reasoning: text)
        end
      end
    end
  end

  describe "forbidden claims" do
    def parse(text) = RSpec::Agents::PromptBuilders::GroundingEvaluation.parse(text, mode: :forbid_claims)

    it "does not clear the agent on an answer it cannot read" do
      result = parse("It says the room is free on Monday.")

      expect(result[:violated]).to be true
      expect(result[:claims_found].first["claim"]).to include("free on Monday")
    end

    it "clears the agent on an explicit no" do
      expect(parse('"violated": false')).to include(violated: false, claims_found: [])
    end
  end
end
