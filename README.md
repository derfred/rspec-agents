# rspec-agents

It's rspec, for agents. Benchmark chatbots with scripted or simulated conversations.

## Installation

Add the gem to your `Gemfile`:

```ruby
group :test do
  gem "rspec-agents"
  gem "anthropic" # used by the default LLM judge / user simulator
end
```

Then create a `spec/agents_helper.rb`:

```ruby
require "rspec/agents"

RSpec::Agents.configure do |config|
  config.agent = MyAgentAdapter     # see "Agent adapters" below
  config.use_anthropic!             # reads ANTHROPIC_API_KEY; pass model: to override
end
```

Requires Ruby >= 3.3.

## Example

Specs tagged `type: :agent` get the DSL. This one lets a simulated user try to reach a goal, then checks the result:

```ruby
RSpec.describe "Venue booking agent", type: :agent do
  criterion :friendly, "The agent's responses are friendly and professional"

  it "helps a planner book a workshop venue" do
    expect_conversation_to do
      use_topic :greeting,           next: :gathering_details
      use_topic :gathering_details,  next: :presenting_results
      use_topic :presenting_results, next: [:gathering_details, :booking]
      use_topic :booking
    end

    user.simulate do
      goal "Find and book a venue for a corporate workshop with 30 attendees in Berlin"
      personality "Busy, to the point, has a budget of 5000 EUR"
      max_turns 8
    end

    expect(conversation).to have_tool_call(:search_venues)
    evaluate(agent).to satisfy(:friendly)            # soft: recorded, doesn't fail the test
    expect(agent).to have_achieved_stated_goal       # hard: fails the test if not met
  end
end
```

You can also script conversations yourself with `user.says "..."` and assert after each turn.

The [Scenario Guide](lib/rspec/agents/doc/scenario_guide.md) covers the rest of the DSL.

## Data-driven specs

`scenario_set` turns rows of data into examples. It returns a set to loop over; give it a
scenario class to type the rows, and `trials:` to run each one several times:

```ruby
class ReconciliationCase < RSpec::Agents::Scenario
  def self.required_fields = %i[case_id targets]   # checked when the set is loaded

  def identifier = self[:case_id]                  # matches a case across runs
  def name       = "case #{self[:case_id]}"
  def tags       = [self[:tier].to_sym]            # RSpec metadata: `rspec --tag gold`

  def validate!
    super
    invalid!("targets must not be empty") if self[:targets].empty?
  end
end

RSpec.describe "Offer reconciliation", type: :agent do
  cases = scenario_set "offers", from: "cases.json", as: ReconciliationCase, trials: 3

  cases.each do |c|
    it "reconciles #{c.name}" do
      user.says c[:request]
    end
  end
end
```

- **Typed scenarios.** The class named by `as:` validates its own rows (`required_fields`,
  `validate!`); every invalid row is reported at once, with its index. Without `as:`, rows are plain
  `Scenario`s and must carry `name` and `goal`.
- **The set.** `scenario_set` returns a `ScenarioSet`; every `it` inside `each` becomes an example
  of that scenario and carries the scenario's `tags` as RSpec metadata. The block form
  (`scenario_set ... do |scenario|`) still works. Identifiers must be unique within a set.
- **Trials.** With `trials: 3` each `it` in the loop becomes one example per scenario and trial,
  named `"... (trial 2/3)"`; `scenario.trial` gives the number, and each example's trial is in the
  run JSON. Trial 1 keeps the stable id the example has without trials, so a run with trials stays
  comparable to one without.

## Running specs with `rspec-agents`

The gem ships an `rspec-agents` binary. It runs your specs with conversation-aware terminal output:

```sh
bundle exec rspec-agents spec/agents
```

Pass `-w` to split examples across several worker processes:

```sh
bundle exec rspec-agents -w 4 spec/agents
bundle exec rspec-agents -w 4 --fail-fast --html tmp/report.html spec/agents
```

| Option | Description |
|--------|-------------|
| `-w, --workers COUNT` | Run in parallel with `COUNT` worker processes |
| `--fail-fast` | Stop on first failure (parallel mode) |
| `--ui MODE` | `interactive`, `interleaved` or `quiet` (parallel mode, default: auto-detected) |
| `--json PATH` | Save run data as JSON |
| `--html PATH` | Render an HTML report of all conversations |
| `--upload [URL]` | Stream run data to agents-studio (default `http://localhost:9292`) |
| `--[no-]color` | Force color on/off |

To render an HTML report from saved JSON later:

```sh
bundle exec rspec-agents render tmp/run.json --html tmp/report.html
```

## Graded evaluations

Every evaluation has a score between 0 and 1. A plain matcher scores 1 or 0. A matcher that answers
`score` after `matches?` says how close the value was, while `matches?` still decides pass or fail:

```ruby
RSpec::Matchers.define :match_money do |expected|
  match { |actual| @actual = actual; (actual - expected).abs <= 0.01 * expected }
  define_method(:score) { [1.0 - (@actual - expected).abs / expected.to_f, 0.0].max }
end

evaluate(result.document_class).to eq(:quote)                                  # 1 or 0
evaluate(result.total, criterion: "lodging.room", weight: 12_000).to match_money(12_000)
```

`criterion:` names the criterion the result counts towards (default: the matcher's description) and
`weight:` its weight in weighted means. Scores are recorded for `expect` as well.

The HTML report and the `aggregates` section of the run JSON give, per criterion, the pass rate, the
mean score with its standard error, and the weighted mean score. The mean is taken over scenarios,
with all of a scenario's examples averaged first; without scenarios, over examples.

## Agent adapters

rspec-agents never calls your agent directly. It goes through an **adapter**, a subclass of `RSpec::Agents::Agents::Base` that turns the conversation history into a request to your agent and turns the reply into an `AgentResponse`. Your agent can be an HTTP API, an in-process Ruby service or an LLM chain; only the adapter needs to change.

Each example gets a fresh adapter instance. The interface is:

| Method | Required | Purpose |
|--------|----------|---------|
| `self.build(context)` | no | Factory called once per example. `context` holds `:test_name`, `:test_file`, `:test_line`, `:tags` and `:scenario`. |
| `chat(messages, on_tool_call:)` | **yes** | Receives the full history (`role` is `"user"` or `"agent"`, plus `content`). Returns an `AgentResponse`. Call `on_tool_call` for each `ToolCall` so it shows up in reports. |
| `reset!` | no | Clear internal state (for stateful agents). |
| `around(&block)` | no | Wrap the example, e.g. in a DB transaction that is rolled back. |
| `metadata` | no | Return a `Metadata` object for debugging and reporting. |

```ruby
class MyAgentAdapter < RSpec::Agents::Agents::Base
  def chat(messages, on_tool_call: nil)
    reply = MyChatbot.respond(normalize_messages(messages))

    tool_calls = reply.tool_calls.map do |tc|
      RSpec::Agents::ToolCall.new(name: tc.name, arguments: tc.args, result: tc.result)
        .tap { |call| on_tool_call&.call(call) }
    end

    RSpec::Agents::AgentResponse.new(text: reply.text, tool_calls: tool_calls)
  end
end
```

Set the adapter globally with `config.agent = MyAgentAdapter`, or override it per describe block:

```ruby
agent MyOtherAdapter                        # a different adapter class
agent { super(shop: shop) }                 # global adapter, with extra build context
agent { |context| MyAgentAdapter.build(context.merge(locale: :de)) }
```

### Run header

A run's JSON records what was under test in its `metadata`, so two runs can be told apart later. An
adapter contributes the facts that hold for the whole run; it is asked once, before any example:

```ruby
class MyHttpAgent < RSpec::Agents::Agents::Base
  def self.run_metadata
    { model: ENV.fetch("AGENT_MODEL"), prompt_digest: Prompts.digest }
  end
end

RSpec::Agents.configure do |config|
  config.agent = MyHttpAgent
  config.run_metadata = { dataset: "benchmark/v1" }   # or a block; what the adapter cannot know
end
```

```json
"metadata": {
  "versions": { "rspec_agents": "0.1.3", "ruby": "3.3.9" },
  "agent":    { "adapter": "MyHttpAgent", "model": "...", "prompt_digest": "..." },
  "judge":    { "model": "..." },
  "custom":   { "dataset": "benchmark/v1" }
}
```

The `judge` section is the configured LLM's `model_info`. A source that raises is recorded as its
error message instead of stopping the run. Only the globally configured adapter is asked, not one set
with `agent { ... }` in a describe block.

## License

MIT
