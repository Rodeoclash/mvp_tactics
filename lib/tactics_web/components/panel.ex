defmodule TacticsWeb.Panel do
  @moduledoc false
  # The lower part of the screen in a match. It shows what the page knows; docs/hud.md says
  # what its buttons tell the canvas hook, and what of them the hook owns.

  use TacticsWeb, :html

  alias Phoenix.LiveView.JS

  @sides %{a: "Squad A", b: "Squad B"}

  attr :match, :map, required: true

  def panel(assigns) do
    %{squad: squad, you: you} = assigns.match
    {[me], mates} = Enum.split_with(squad, &(&1.id == you))
    assigns = assign(assigns, me: me, mates: mates)

    ~H"""
    <section id="panel">
      <div id="who" class={"side-#{@match.side}"}>
        <strong id="who-name">{@match.names[@me.id]}</strong>
        <span id="who-side">{side_text(@match.side)}</span>
        <.health id="health" value={@me.health} max={@match.max_health} />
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
      </div>

      <div id="plan">
        <.ended :if={@match.phase == :ended} outcome={@match.outcome} />
        <div :if={@match.phase != :ended and not @match.alive} id="dead" class="big-notice">
          <strong>You are dead</strong>
          <span>You watch what your squad sees until the match ends.</span>
        </div>
        <.plan :if={@match.phase != :ended and @match.alive} match={@match} cone?={@me.cone?} />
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
          </li>
        </ul>
      </div>

      <div id="turn-box">
        <span id="turn">Turn {@match.turn} of {@match.max_turns}</span>
        <span id="phase">{phase_text(@match.phase)}</span>
        <span
          :if={@match.seconds_left}
          id="seconds-left"
          class={@match.seconds_left <= 5 && "urgent"}
        >
          {@match.seconds_left} s
        </span>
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
  attr :cone?, :boolean, required: true

  defp plan(assigns) do
    %{match: %{phase: phase, draft: draft, preview: preview, constants: constants} = match} = assigns

    assigns =
      assign(assigns,
        open?: phase == :planning and not ready?(match),
        no_orders?: draft["orders"] == [],
        costs: constants,
        # After the last step
        left: List.last(preview.steps),
        rows: rows(draft["orders"], preview)
      )

    ~H"""
    <div id="points">
      <span id="dots" class="dots" role="img" aria-label={points_text(@match.preview, @left)}>
        <.dots state="left" count={@left.points} />
        <.dots state="spent" count={@match.preview.start.points - @left.points} />
        <.dots state="upkeep" count={@match.preview.upkeep} />
      </span>
      <span id="points-text">{points_text(@match.preview, @left)}</span>
      <span :if={@match.preview.start.bank > 0} id="bank">
        Bank
        <span class="dots">
          <.dots state="banked" count={@left.bank} />
          <.dots state="banked-spent" count={@match.preview.start.bank - @left.bank} />
        </span>
      </span>
      <span id="banks">Next turn's bank: {@match.preview.banks}</span>
    </div>

    <p :if={@match.refusal} id="refusal" role="alert">{refusal_text(@match.refusal)}</p>
    <p :if={!@match.refusal} id="status">{status_text(@match)}</p>

    <ol id="orders">
      <li :if={@match.preview.upkeep > 0} id="upkeep-row">
        <span>Hold the cone</span>
        <small>from step 1</small>
        <b>{points(@match.preview.upkeep)}</b>
      </li>
      <li :for={row <- @rows} id={"order-#{row.number}"} data-step={row.last_step}>
        <span>{row.number}. {row.text}</span>
        <small>{row.when}</small>
        <em :if={not row.complete}>cut short</em>
        <b>{cost_text(row)}</b>
      </li>
    </ol>

    <div id="actions">
      <.action
        command="move"
        key="G"
        label="Move"
        cost="1 a step"
        title="Click a tile to walk there. 1 point for each step. Banked points make the first steps two tiles long"
        disabled={not @open?}
        choice
      />
      <fieldset>
        <legend>Overwatch</legend>
        <.action
          :for={
            {width, key, setup} <- [
              {"narrow", "1", @costs.cone_narrow_setup},
              {"medium", "2", @costs.cone_medium_setup},
              {"wide", "3", @costs.cone_wide_setup}
            ]
          }
          command={width}
          key={key}
          label={String.capitalize(width)}
          cost={points(setup)}
          title={"Watch towards the tile you click, with a #{width} cone. #{points(setup)}, and as many steps"}
          disabled={not @open?}
          choice
        />
      </fieldset>
      <.action
        command="shot"
        key="F"
        label="Shoot"
        cost={points(1)}
        title="Fire once at the tile you click. 1 point"
        disabled={not @open?}
        choice
      />
      <.action
        command="face"
        key="T"
        label="Turn"
        cost={points(@costs.face_points)}
        title={"Turn on the spot towards the tile you click. #{points(@costs.face_points)}"}
        disabled={not @open?}
        choice
      />
      <.action
        command="wait"
        key="X"
        label="Wait"
        cost="free"
        title="Wait one step. Free, and points that are left go to the bank"
        disabled={not @open?}
      />
      <.action
        command="hold"
        key="K"
        label="Hold cone"
        cost={hold_text(@match, @cone?)}
        title={hold_title(@match, @cone?)}
        disabled={not @open? or not @cone?}
        aria-pressed={to_string(@match.preview.upkeep > 0)}
      />
      <.action
        command="undo"
        key="Z"
        keys="z backspace"
        label="Undo"
        cost=""
        title="Take back the last order. Free. Backspace does it too"
        disabled={not @open? or @no_orders?}
      />
      <.action
        command="clear"
        key="C"
        label="Clear"
        cost=""
        title="Take back all orders. Free"
        disabled={not @open? or @no_orders?}
      />
    </div>
    """
  end

  attr :state, :string, required: true
  attr :count, :integer, required: true

  defp dots(assigns) do
    ~H"""
    <i :for={_ <- 1..@count//1} data-state={@state}></i>
    """
  end

  attr :command, :string, required: true
  attr :key, :string, required: true
  attr :keys, :string, default: nil
  attr :label, :string, required: true
  attr :cost, :string, required: true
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
      class="action"
      data-command={@command}
      data-keys={@keys || String.downcase(@key)}
      title={@title}
      {@hook_owns}
      {@rest}
    >
      <kbd>{@key}</kbd>
      <span>{@label}</span>
      <small class="cost">{@cost}</small>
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
      <dd>Move there, or what you chose below</dd>
      <dt>Right click, Esc</dt>
      <dd>Back to moving</dd>
      <dt>W A S D, arrows, right drag</dt>
      <dd>Scroll</dd>
      <dt>Wheel</dt>
      <dd>Zoom</dd>
      <dt>Q, E</dt>
      <dd>Turn the view</dd>
      <dt>Space</dt>
      <dd>Back to your character</dd>
      <dt>G</dt>
      <dd>Move</dd>
      <dt>1, 2, 3</dt>
      <dd>Overwatch: narrow, medium, wide</dd>
      <dt>F</dt>
      <dd>Shoot</dd>
      <dt>T</dt>
      <dd>Turn on the spot</dd>
      <dt>X</dt>
      <dd>Wait one step</dd>
      <dt>K</dt>
      <dd>Hold the cone, or not</dd>
      <dt>Z, Backspace</dt>
      <dd>Undo</dd>
      <dt>C</dt>
      <dd>Clear the plan</dd>
      <dt>Enter</dt>
      <dd>Ready</dd>
      <dt>V</dt>
      <dd>Replay the last turn</dd>
      <dt>H</dt>
      <dd>This list</dd>
    </dl>
    """
  end

  ## Words

  @doc "Why the server refused an order."
  def refusal_text(:no_such_character), do: "You have no character in this match"
  def refusal_text(:dead), do: "You are dead"
  def refusal_text(:invalid_draft), do: "The server did not understand the order"
  def refusal_text(:no_cone), do: "You have no cone up to hold"
  def refusal_text(:not_enough_points), do: "Not enough points"
  def refusal_text(:no_steps_left), do: "No steps left in this turn"
  def refusal_text(:outside_map), do: "Outside the map"
  def refusal_text(:not_walkable), do: "Nobody can stand there"
  def refusal_text(:no_path), do: "No way there"
  def refusal_text(:own_tile), do: "You will be standing there yourself"
  def refusal_text(:out_of_range), do: "Out of range"
  def refusal_text(:out_of_arc), do: "Not in front of you at that step: turn first (T)"
  def refusal_text(:not_now), do: "Not now: the plan is locked, or the turn is playing"
  def refusal_text(:not_found), do: "The room has closed"

  def outcome_text(:draw), do: "Draw"
  def outcome_text({:won, :hostile}), do: "The hostiles won"
  def outcome_text({:won, squad}), do: "#{side_text(squad)} won"

  defp side_text(side), do: Map.fetch!(@sides, side)

  defp phase_text(:planning), do: "Planning"
  defp phase_text(:action), do: "Action"
  defp phase_text(:ended), do: "Over"

  defp ready?(match), do: match.you in match.ready

  defp mate_state(%{alive: false}, _match), do: "dead"
  defp mate_state(_mate, %{phase: phase}) when phase != :planning, do: nil
  defp mate_state(%{id: id}, %{ready: ready}), do: if(id in ready, do: "ready", else: "planning")

  defp points(1), do: "1 point"
  defp points(count), do: "#{count} points"

  defp points_text(preview, left) do
    spent = preview.start.points - left.points
    upkeep = if preview.upkeep > 0, do: ", #{preview.upkeep} upkeep"
    "#{left.points} left, #{spent} spent#{upkeep}"
  end

  defp status_text(%{phase: :action}), do: "The turn is playing."

  defp status_text(match) do
    %{preview: preview, names: names, squad: squad, ready: ready} = match
    short = Enum.find_index(preview.orders, &(not &1.complete))
    waiting = for %{id: id, alive: true} <- squad, id not in ready, do: names[id]

    cond do
      ready?(match) and waiting == [] -> "Your plan is locked in. Waiting for the others."
      ready?(match) -> "Your plan is locked in. Waiting for #{Enum.join(waiting, ", ")}."
      short -> "Order #{short + 1} is cut short: no steps or points left."
      preview.orders == [] -> "Click a tile to move there, or choose an action below."
      true -> ""
    end
  end

  # Only a cone that is paid for is held, whatever the plan asks for.
  defp hold_text(_match, false), do: "no cone"
  defp hold_text(%{preview: %{upkeep: upkeep}}, true) when upkeep > 0, do: points(upkeep)
  defp hold_text(%{draft: %{"hold" => true}}, true), do: "drops"
  defp hold_text(_match, true), do: "off"

  defp hold_title(_match, false), do: "You have no cone up"

  defp hold_title(%{preview: %{upkeep: upkeep}}, true) when upkeep > 0 do
    "The cone stays up from step 1, for #{points(upkeep)}. Press to drop it"
  end

  defp hold_title(%{draft: %{"hold" => true}}, true) do
    "The cone drops and costs nothing, because the plan does not begin with a wait"
  end

  defp hold_title(_match, true), do: "The cone drops as the turn begins. Press to hold it, for its upkeep"

  ## The orders, with what the preview says about each

  defp rows(orders, preview) do
    {rows, _} =
      orders
      |> Enum.zip(preview.orders)
      |> Enum.with_index()
      |> Enum.map_reduce(preview.start, fn {{order, %{complete: complete}}, index}, before ->
        steps = Enum.filter(preview.steps, &(&1.order == index))
        last = List.last(steps, before)

        row = %{
          number: index + 1,
          text: order_text(order, steps, preview),
          when: when_text(steps),
          complete: complete,
          points: before.points - last.points,
          bank: before.bank - last.bank,
          last_step: last[:step]
        }

        {row, last}
      end)

    rows
  end

  defp order_text(["go", _], steps, _preview) do
    tiles = steps |> Enum.map(&length(&1.path)) |> Enum.sum()
    opens = if Enum.any?(steps, &(&1.action == "open")), do: "open a door"

    case {tiles, opens} do
      {0, nil} -> "Move"
      {0, opens} -> String.capitalize(opens)
      {1, opens} -> Enum.join(["Move 1 tile" | List.wrap(opens)], ", ")
      {tiles, opens} -> Enum.join(["Move #{tiles} tiles" | List.wrap(opens)], ", ")
    end
  end

  defp order_text(["wait"], _steps, _preview), do: "Wait"
  defp order_text(["face", _], _steps, _preview), do: "Turn"
  defp order_text(["shot", _], [%{hit_pct: pct}], _preview), do: "Shoot, #{pct}% to hit"

  defp order_text(["overwatch", _, width], steps, preview) do
    %{steps: all_steps, cones: cones} = preview
    step_count = length(all_steps)
    armed = List.last(steps).step + 1

    up =
      cond do
        not Enum.any?(cones, &(&1.from_step == armed)) -> "never up"
        armed > step_count -> "up next turn"
        true -> "up from step #{armed}"
      end

    "Overwatch #{width}, #{up}"
  end

  defp when_text([]), do: ""
  defp when_text([%{step: step}]), do: "step #{step}"
  defp when_text([%{step: first} | rest]), do: "steps #{first} to #{List.last(rest).step}"

  defp cost_text(%{points: 0, bank: 0}), do: "free"
  defp cost_text(%{points: points, bank: 0}), do: points(points)
  defp cost_text(%{points: points, bank: bank}), do: "#{points(points)} + #{bank} banked"
end
