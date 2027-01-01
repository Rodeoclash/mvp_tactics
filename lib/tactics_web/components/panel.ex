defmodule TacticsWeb.Panel do
  @moduledoc false
  # The lower part of the screen in a match, and the clock over the board. They show what the
  # page knows; docs/hud.md says what the buttons tell the canvas hook, and what of them the
  # hook owns.

  use TacticsWeb, :html

  alias Phoenix.LiveView.JS

  @sides %{a: "Squad A", b: "Squad B"}
  # What a character does in a step, in the words of the bar.
  @actions [
    {"move", "moving"},
    {"open", "opening a door"},
    {"arm", "arming"},
    {"armed", "armed"},
    {"idle", "standing"}
  ]
  @action_words Map.new(@actions)

  attr :match, :map, required: true

  @doc "The turn, and how long there is to plan it."
  def clock(assigns) do
    ~H"""
    <div id="clock" class={@match.seconds_left && @match.seconds_left <= 5 && "urgent"}>
      <span id="turn">Turn {@match.turn} of {@match.max_turns}</span>
      <strong :if={@match.seconds_left} id="seconds-left">{@match.seconds_left}</strong>
      <strong :if={!@match.seconds_left} id="phase">{phase_text(@match.phase)}</strong>
    </div>
    """
  end

  attr :match, :map, required: true

  def panel(assigns) do
    %{squad: squad, you: you, guns: guns} = assigns.match
    {[me], mates} = Enum.split_with(squad, &(&1.id == you))
    assigns = assign(assigns, me: me, mates: mates, gun: find_gun(guns, me.gun))

    ~H"""
    <section id="panel">
      <div id="who" class={"side-#{@match.side}"}>
        <strong id="who-name">{@match.names[@me.id]}</strong>
        <span id="who-side">{side_text(@match.side)}</span>
        <.health id="health" value={@me.health} max={@match.max_health} />
        <div id="gun">
          <strong>{@gun.name}</strong>
          <.gun_numbers gun={@gun} />
        </div>
      </div>

      <div id="plan">
        <.ended :if={@match.phase == :ended} outcome={@match.outcome} />
        <div :if={@match.phase != :ended and not @match.alive} id="dead" class="big-notice">
          <strong>You are dead</strong>
          <span>You watch what your squad sees until the match ends.</span>
        </div>
        <.plan :if={@match.phase != :ended and @match.alive} match={@match} />
      </div>

      <div id="view-buttons">
        <.view_button
          command="view-left"
          key="Q"
          label="View left"
          title="Turn the view to the left"
        />
        <.view_button
          command="view-right"
          key="E"
          label="View right"
          title="Turn the view to the right"
        />
        <.view_button
          command="centre"
          key="Space"
          label="Find me"
          title="Bring the view back to your character"
          disabled={not @me.alive}
        />
        <.view_button
          command="replay"
          key="V"
          label="Replay"
          title="Show the last turn again, or stop showing it"
          disabled={not @match.played? or @match.phase == :action}
          aria-pressed="false"
          phx-mounted={JS.ignore_attributes("aria-pressed")}
        />
        <button
          id="help-button"
          type="button"
          data-keys="h"
          title="Show or hide the list of keys"
          phx-click={JS.toggle(to: "#keys-help", display: "grid")}
        >
          <kbd>H</kbd> Keys
        </button>
      </div>

      <div id="squad">
        <h2>Squad</h2>
        <p :if={@mates == []}>Nobody but you</p>
        <ul>
          <li
            :for={mate <- @mates}
            id={"mate-#{mate.id}"}
            data-state={mate_state(mate, @match)}
            class={"side-#{@match.side}"}
          >
            <span class="mate-name">{@match.names[mate.id]}</span>
            <span class="mate-state">{mate_state(mate, @match)}</span>
            <.health id={"mate-#{mate.id}-health"} value={mate.health} max={@match.max_health} />
            <span class="mate-gun">{find_gun(@match.guns, mate.gun).name}</span>
          </li>
        </ul>
      </div>

      <div id="ready-box">
        <button
          :if={@match.phase == :planning and @match.alive}
          id="ready-button"
          type="button"
          data-keys="enter"
          phx-click="ready"
          phx-value-ready={to_string(not ready?(@match))}
          aria-pressed={to_string(ready?(@match))}
          title={
            if ready?(@match),
              do: "Unlock the plan and change it",
              else: "Lock the plan in. The turn plays when everybody is ready"
          }
        >
          {if ready?(@match), do: "Unready", else: "Ready"} <kbd>Enter</kbd>
        </button>
      </div>
    </section>
    """
  end

  attr :gun, :map, required: true

  def gun_numbers(assigns) do
    ~H"""
    <dl class="gun-numbers">
      <div title="How wide the cone is">
        <dt>Cone</dt>
        <dd>{@gun.cone}</dd>
      </div>
      <div title="How many tiles the cone reaches">
        <dt>Range</dt>
        <dd>{@gun.range}</dd>
      </div>
      <div title="Steps of standing and aiming before it is armed">
        <dt>Arms in</dt>
        <dd>{steps(@gun.arm)}</dd>
      </div>
      <div title="How often it fires once it is armed">
        <dt>Fires every</dt>
        <dd>{if @gun.cycle == 1, do: "step", else: steps(@gun.cycle)}</dd>
      </div>
      <div title="Health that a hit takes">
        <dt>Damage</dt>
        <dd>{@gun.damage}</dd>
      </div>
    </dl>
    """
  end

  attr :id, :string, required: true
  attr :value, :integer, required: true
  attr :max, :integer, required: true

  defp health(assigns) do
    ~H"""
    <div id={@id} class="health">
      <svg viewBox={"0 0 #{@max} 1"} preserveAspectRatio="none" aria-hidden="true">
        <rect width={@value} height="1" />
      </svg>
      <span class="health-number">{@value}</span>
    </div>
    """
  end

  attr :outcome, :any, required: true

  defp ended(assigns) do
    ~H"""
    <div class="big-notice">
      <strong id="outcome">{outcome_text(@outcome)}</strong>
      <span>The match is over.</span>
      <button id="back-to-lobby" type="button" phx-click="back_to_lobby">Back to the lobby</button>
    </div>
    """
  end

  attr :match, :map, required: true

  defp plan(assigns) do
    %{match: %{phase: phase, draft: draft} = match} = assigns

    assigns =
      assign(assigns,
        open?: phase == :planning and not ready?(match),
        empty?: draft["move"] == nil and draft["aim"] == nil,
        actions: @actions
      )

    ~H"""
    <p id="plan-words">{plan_text(@match.preview)}</p>
    <p :if={@match.refusal} id="refusal" role="alert">{refusal_text(@match.refusal)}</p>
    <p :if={!@match.refusal} id="status">{status_text(@match)}</p>

    <ol id="steps">
      <li
        :for={step <- @match.preview.steps}
        data-step={step.step}
        data-state={step.action}
        title={"Step #{step.step}: #{action_word(step.action)}"}
      >
      </li>
    </ol>
    <ul id="steps-legend">
      <li :for={{action, word} <- @actions}><i data-state={action}></i>{word}</li>
    </ul>

    <div id="actions">
      <.action
        command="move"
        key="G"
        label="Move"
        title={"Click a tile to walk there, up to #{@match.constants.move_max} tiles"}
        disabled={not @open?}
        choice
      />
      <.action
        command="aim"
        key="F"
        label="Aim"
        title="Click a tile to aim at from where the move ends. The gun fires by itself at enemies in its cone"
        disabled={not @open?}
        choice
      />
      <.action
        command="clear"
        key="C"
        label="Clear"
        title="Take back the move and the aim"
        disabled={not @open? or @empty?}
      />
    </div>
    """
  end

  attr :command, :string, required: true
  attr :key, :string, required: true
  attr :label, :string, required: true
  attr :title, :string, required: true
  attr :choice, :boolean, default: false, doc: "it is for the next click, and the hook says whether it is chosen"
  attr :rest, :global, include: ~w(disabled)

  defp action(assigns) do
    hook_owns = if assigns.choice, do: [{"aria-pressed", "false"}, {"phx-mounted", JS.ignore_attributes("aria-pressed")}]
    assigns = assign(assigns, hook_owns: hook_owns || [])

    ~H"""
    <button
      id={"action-#{@command}"}
      type="button"
      data-command={@command}
      data-keys={String.downcase(@key)}
      title={@title}
      {@hook_owns}
      {@rest}
    >
      {@label} <kbd>{@key}</kbd>
    </button>
    """
  end

  attr :command, :string, required: true
  attr :key, :string, required: true
  attr :label, :string, required: true
  attr :title, :string, required: true
  attr :rest, :global, include: ~w(disabled)

  defp view_button(assigns) do
    ~H"""
    <button
      id={@command}
      type="button"
      data-command={@command}
      data-keys={String.downcase(@key)}
      title={@title}
      {@rest}
    >
      <kbd>{@key}</kbd> {@label}
    </button>
    """
  end

  @doc "The keys and what the mouse does on the board. Hidden until somebody asks for it."
  def keys_help(assigns) do
    ~H"""
    <dl id="keys-help">
      <dt>Click</dt>
      <dd>Move there. The next click is the aim</dd>
      <dt>Right click, Esc</dt>
      <dd>From the aim back to the move</dd>
      <dt>G</dt>
      <dd>Move</dd>
      <dt>F</dt>
      <dd>Aim</dd>
      <dt>C</dt>
      <dd>Clear the plan</dd>
      <dt>Enter</dt>
      <dd>Ready</dd>
      <dt>W A S D, arrows, right drag</dt>
      <dd>Scroll</dd>
      <dt>Wheel</dt>
      <dd>Zoom</dd>
      <dt>Q, E</dt>
      <dd>Turn the view</dd>
      <dt>Space</dt>
      <dd>Back to your character</dd>
      <dt>V</dt>
      <dd>Replay the last turn</dd>
      <dt>H</dt>
      <dd>This list</dd>
    </dl>
    """
  end

  ## Words

  @doc "Why the server refused a plan."
  def refusal_text(:no_such_character), do: "You have no character in this match"
  def refusal_text(:dead), do: "You are dead"
  def refusal_text(:invalid_draft), do: "The server did not understand the plan"
  def refusal_text(:outside_map), do: "Outside the map"
  def refusal_text(:not_walkable), do: "Nobody can stand there"
  def refusal_text(:no_path), do: "No way there"
  def refusal_text(:own_tile), do: "You will be standing there yourself"
  def refusal_text(:out_of_range), do: "Out of range of your gun"
  def refusal_text(:not_now), do: "Not now: the plan is locked, or the turn is playing"
  def refusal_text(:not_found), do: "The room has closed"

  def outcome_text(:draw), do: "Draw"
  def outcome_text({:won, :hostile}), do: "The hostiles won"
  def outcome_text({:won, squad}), do: "#{side_text(squad)} won"

  def find_gun(guns, id), do: Enum.find(guns, &(&1.id == id))

  defp side_text(side), do: Map.fetch!(@sides, side)

  defp phase_text(:planning), do: "Planning"
  defp phase_text(:action), do: "Action"
  defp phase_text(:ended), do: "Over"

  defp action_word(action), do: Map.fetch!(@action_words, action)

  defp ready?(match), do: match.you in match.ready

  defp mate_state(%{alive: false}, _match), do: "dead"
  defp mate_state(_mate, %{phase: phase}) when phase != :planning, do: nil
  defp mate_state(%{id: id}, %{ready: ready}), do: if(id in ready, do: "ready", else: "planning")

  defp steps(1), do: "1 step"
  defp steps(count), do: "#{count} steps"

  # Such as "Move 4 tiles, then aim. Armed in step 6. Up to 2 shots."
  defp plan_text(%{move: nil, cone: nil}), do: "No plan yet. You stay where you are, and do not aim."
  defp plan_text(%{move: nil, cone: %{kept: true}} = preview), do: "Holding your aim. #{cone_text(preview)}"
  defp plan_text(%{move: nil} = preview), do: "Stay and aim. #{cone_text(preview)}"
  defp plan_text(%{cone: nil} = preview), do: "#{move_text(preview)}, without an aim."
  defp plan_text(preview), do: "#{move_text(preview)}, then aim. #{cone_text(preview)}"

  defp move_text(%{move: %{path: path, complete: complete}, steps: steps}) do
    tiles = length(path)
    door = if Enum.any?(steps, &(&1.action == "open")), do: " through a door"
    short = if not complete, do: " (cut short)"
    "Move #{tiles} #{if tiles == 1, do: "tile", else: "tiles"}#{door}#{short}"
  end

  defp cone_text(%{cone: %{from_step: step}, steps: steps}) when step > length(steps) do
    "Not armed before the next turn."
  end

  defp cone_text(%{cone: %{from_step: step}, shots: shots}) do
    "Armed in step #{step}. Up to #{shots} #{if shots == 1, do: "shot", else: "shots"}."
  end

  defp status_text(%{phase: :action}), do: "The turn is playing."

  defp status_text(match) do
    %{names: names, squad: squad, ready: ready} = match
    waiting = for %{id: id, alive: true} <- squad, id not in ready, do: names[id]

    cond do
      not ready?(match) -> "Click a tile to move there, then a tile to aim at. You can leave out either."
      waiting == [] -> "Your plan is locked in. Waiting for the others."
      true -> "Your plan is locked in. Waiting for #{Enum.join(waiting, ", ")}."
    end
  end
end
