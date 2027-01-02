defmodule TacticsWeb.Panel do
  @moduledoc false
  # The three boxes over the board in a match: the character, the squad, and the round. They
  # show what the page knows; docs/hud.md says what the buttons tell the canvas hook, and what
  # of them the hook owns. A state is a shape or a colour here, and never a text.

  use TacticsWeb, :html

  alias Phoenix.LiveView.JS

  # What a character does in a step, for the legend of the bar.
  @actions [
    {"move", "Moving"},
    {"open", "Opening a door"},
    {"arm", "Arming"},
    {"armed", "Armed"},
    {"idle", "Standing"}
  ]
  # Places for what is to come.
  @to_come ["Grenade", "Reload", "Crouch", "Use", "Inventory"]

  attr :match, :map, required: true

  @doc "Top left: the phase, the turn, and how long there is to plan it."
  def round_box(assigns) do
    ~H"""
    <section
      id="round"
      class={["box", @match.seconds_left && @match.seconds_left <= 5 && "urgent"]}
      data-hud
      data-phase={@match.phase}
    >
      <.phase_sign phase={@match.phase} />
      <span id="turn" title="Turn">
        Turn <strong>{@match.turn}</strong> / {@match.max_turns}
      </span>
      <strong :if={@match.seconds_left} id="seconds-left" title="Seconds left to plan">
        {@match.seconds_left}
      </strong>
      <dl :if={@match.outcome} id="outcome">
        <dt>Winner</dt>
        <dd data-side={winning_squad(@match.outcome)}>{winner_text(@match.outcome)}</dd>
      </dl>
    </section>
    """
  end

  attr :phase, :atom, required: true

  # As on a player of films: the board stands still, plays, or is at its end.
  defp phase_sign(assigns) do
    ~H"""
    <svg id="phase" viewBox="0 0 10 10" role="img" aria-label={"Phase: #{@phase}"}>
      <path :if={@phase == :planning} d="M1 0h3v10h-3z M6 0h3v10h-3z" />
      <path :if={@phase == :action} d="M1 0L10 5L1 10z" />
      <path :if={@phase == :ended} d="M1 1h8v8h-8z" />
    </svg>
    """
  end

  attr :match, :map, required: true

  @doc "Top right: everybody of the squad, and the small map, which the hook draws."
  def squad_box(assigns) do
    ~H"""
    <section id="squad" class="box" data-side={@match.side} data-hud>
      <h2>{side_text(@match.side)}</h2>
      <ul>
        <li
          :for={member <- @match.squad}
          id={"member-#{member.id}"}
          data-state={member_state(member, @match)}
          data-you={member.id == @match.you}
        >
          <.member_sign state={member_state(member, @match)} />
          <span class="member-name">{@match.names[member.id]}</span>
          <span class="member-gun">{find_gun(@match.guns, member.gun).name}</span>
          <.health id={"member-#{member.id}-health"} value={member.health} max={@match.max_health} />
        </li>
      </ul>
      <div id="minimap-slot" phx-update="ignore"></div>
    </section>
    """
  end

  attr :state, :string, required: true

  # An empty ring, a tick, or a cross. Nothing while a turn is played.
  defp member_sign(assigns) do
    ~H"""
    <svg class="member-sign" viewBox="0 0 12 12" role="img" aria-label={@state}>
      <circle :if={@state == "planning"} cx="6" cy="6" r="4.5" />
      <path :if={@state == "ready"} d="M1 6L5 10L11 2" />
      <path :if={@state == "dead"} d="M2 2L10 10M10 2L2 10" />
    </svg>
    """
  end

  attr :match, :map, required: true

  @doc "Bottom centre: the character, and what it can do."
  def panel(assigns) do
    %{phase: phase, squad: squad, you: you, guns: guns, draft: draft} = match = assigns.match
    me = Enum.find(squad, &(&1.id == you))

    assigns =
      assign(assigns,
        me: me,
        draft: draft,
        gun: find_gun(guns, me.gun),
        can_ready?: phase == :planning and match.alive,
        can_plan?: phase == :planning and match.alive and not ready?(match),
        empty?: draft["move"] == nil and draft["aim"] == nil,
        to_come: @to_come
      )

    ~H"""
    <section
      id="panel"
      class="box"
      data-side={@match.side}
      data-hud
      data-alive={to_string(@me.alive)}
      data-move={tile_text(@draft["move"])}
      data-aim={tile_text(@draft["aim"])}
    >
      <div id="gun" class="hand" aria-describedby="gun-tooltip">
        <.gun_shape gun={@gun} />
        <div id="gun-tooltip" role="tooltip">
          <strong>{@gun.name}</strong>
          <.gun_numbers gun={@gun} />
        </div>
      </div>

      <div id="character">
        <div id="who">
          <strong id="who-name">{@match.names[@me.id]}</strong>
          <.health id="health" value={@me.health} max={@match.max_health} />
        </div>
        <ol id="steps">
          <li
            :for={step <- (@match.preview && @match.preview.steps) || []}
            data-step={step.step}
            data-state={step.action}
            title={"Step #{step.step}"}
          >
          </li>
        </ol>
        <div id="actions">
          <.action
            command="move"
            key="G"
            label="Move"
            title={"Click a tile to walk there, up to #{@match.constants.move_max} tiles"}
            disabled={not @can_plan?}
            hook_presses
          />
          <.action
            command="aim"
            key="F"
            label="Aim"
            title="Click a tile to aim at from where the move ends. The gun fires by itself at enemies in its cone"
            disabled={not @can_plan?}
            hook_presses
          />
          <.action
            command="clear"
            key="C"
            label="Clear"
            title="Take back the move and the aim"
            disabled={not @can_plan? or @empty?}
          />
          <button
            :if={@match.phase != :ended}
            id="ready-button"
            type="button"
            data-keys="enter"
            title="Lock the plan in, or unlock it. The turn plays when everybody is ready"
            phx-click="ready"
            phx-value-ready={to_string(not ready?(@match))}
            aria-pressed={to_string(@can_ready? and ready?(@match))}
            disabled={not @can_ready?}
          >
            <kbd>Enter</kbd>Ready
          </button>
          <button
            :if={@match.phase == :ended}
            id="back-to-lobby"
            type="button"
            data-keys="l"
            title="Back to the lobby"
            phx-click="back_to_lobby"
          >
            <kbd>L</kbd>Lobby
          </button>
          <.action
            command="view-left"
            key="Q"
            label="Left"
            title="Turn the view to the left"
          />
          <.action
            command="view-right"
            key="E"
            label="Right"
            title="Turn the view to the right"
          />
          <.action
            command="centre"
            key="Space"
            label="Centre"
            title="Bring the view back to your character"
            disabled={not @me.alive}
          />
          <button
            :for={label <- @to_come}
            id={"to-come-#{String.downcase(label)}"}
            type="button"
            title={"#{label}: to come"}
            disabled
          >
            {label}
          </button>
          <.action
            command="replay"
            key="V"
            label="Replay"
            title="Show the last turn again, or stop showing it"
            disabled={not @match.played? or @match.phase == :action}
            hook_presses
          />
          <button
            id="help-button"
            type="button"
            data-keys="h"
            title="Show or hide the list of keys and colours"
            phx-click={JS.toggle(to: "#keys-help", display: "grid")}
          >
            <kbd>H</kbd>Keys
          </button>
        </div>
      </div>

      <div id="other-hand" class="hand" title="The other hand, empty"></div>
    </section>
    """
  end

  attr :gun, :map, required: true

  # The longer the barrel, the farther it reaches, and the thicker, the wider its cone.
  defp gun_shape(assigns) do
    assigns = assign(assigns, bore: Map.fetch!(%{"narrow" => 1, "medium" => 2, "wide" => 3}, assigns.gun.cone))

    ~H"""
    <svg class="gun-shape" viewBox="0 0 32 11" role="img" aria-label={@gun.name}>
      <path d="M0 3h5v5h-5z M5 2h9v4h-9z M8 6h3v5h-3z" />
      <rect x="14" y={4 - @bore / 2} width={@gun.range} height={@bore} />
    </svg>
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
      <div title="How many tiles away a shot is heard">
        <dt>Loud</dt>
        <dd>{@gun.loud}</dd>
      </div>
    </dl>
    """
  end

  attr :id, :string, required: true
  attr :value, :integer, required: true
  attr :max, :integer, required: true

  defp health(assigns) do
    ~H"""
    <div id={@id} class="health" title="Health">
      <svg viewBox={"0 0 #{@max} 1"} preserveAspectRatio="none" aria-hidden="true">
        <rect width={@value} height="1" />
      </svg>
      <span class="health-number">{@value}</span>
    </div>
    """
  end

  attr :command, :string, required: true
  attr :key, :string, required: true
  attr :label, :string, required: true
  attr :title, :string, required: true
  attr :hook_presses, :boolean, default: false, doc: "the hook says whether it is pressed"
  attr :rest, :global, include: ~w(disabled)

  defp action(assigns) do
    hook_owns =
      if assigns.hook_presses, do: [{"aria-pressed", "false"}, {"phx-mounted", JS.ignore_attributes("aria-pressed")}]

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
      <kbd>{@key}</kbd>{@label}
    </button>
    """
  end

  @doc "The keys, what the mouse does on the board, and the colours of the steps. Hidden until somebody asks for it."
  def keys_help(assigns) do
    assigns = assign(assigns, actions: @actions)

    ~H"""
    <dl id="keys-help" class="box" data-hud>
      <dt>Click</dt>
      <dd>Move there. The next click is the aim</dd>
      <dt>Right click, Esc</dt>
      <dd>From the aim back to the move</dd>
      <dt>G, F, C</dt>
      <dd>Move, aim, clear the plan</dd>
      <dt>Enter</dt>
      <dd>Ready</dd>
      <dt>W A S D, arrows, right drag</dt>
      <dd>Scroll. So does the edge of the window</dd>
      <dt>Wheel</dt>
      <dd>Zoom</dd>
      <dt>Q, E</dt>
      <dd>Turn the view</dd>
      <dt>Space</dt>
      <dd>Back to your character</dd>
      <dt>V</dt>
      <dd>Replay the last turn</dd>
      <dt>L</dt>
      <dd>To the lobby, after the match</dd>
      <dt>H</dt>
      <dd>This list</dd>
      <dd id="steps-legend">
        <span :for={{action, word} <- @actions}><i data-state={action}></i>{word}</span>
      </dd>
    </dl>
    """
  end

  ## Words

  def outcome_text(:draw), do: "Draw"
  def outcome_text({:won, :hostile}), do: "The hostiles won"
  def outcome_text({:won, squad}), do: "#{side_text(squad)} won"

  # Whose colour an outcome has: that of the squad that won, if one did.
  def winning_squad(:draw), do: nil
  def winning_squad({:won, :hostile}), do: nil
  def winning_squad({:won, squad}), do: squad

  def side_text(squad), do: "Squad #{squad |> Atom.to_string() |> String.upcase()}"

  def find_gun(guns, id), do: Enum.find(guns, &(&1.id == id))

  defp winner_text(:draw), do: "None, a draw"
  defp winner_text({:won, :hostile}), do: "Hostiles"
  defp winner_text({:won, squad}), do: side_text(squad)

  defp ready?(match), do: match.you in match.ready

  defp member_state(%{alive: false}, _match), do: "dead"
  defp member_state(_member, %{phase: phase}) when phase != :planning, do: nil
  defp member_state(%{id: id}, %{ready: ready}), do: if(id in ready, do: "ready", else: "planning")

  defp tile_text(nil), do: nil
  defp tile_text(tile), do: Enum.join(tile, ",")

  defp steps(1), do: "1 step"
  defp steps(count), do: "#{count} steps"
end
