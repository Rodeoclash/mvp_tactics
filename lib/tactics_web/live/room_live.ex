defmodule TacticsWeb.RoomLive do
  @moduledoc false
  use TacticsWeb, :live_view

  alias Tactics.Rooms

  @kinds %{"sentry" => :sentry, "patrol" => :patrol, "hunter" => :hunter}
  @sides %{"a" => :a, "b" => :b}

  @impl true
  def mount(%{"id" => room_id}, session, socket) do
    %{"player_token" => token} = session

    socket =
      assign(socket,
        room_id: room_id,
        token: token,
        name: session["player_name"],
        # :connecting, :name, :lobby, :match, :replaced, or why the player is not in the room
        page: :connecting,
        lobby: nil,
        match: nil,
        # Of the countdown that is running
        tick: nil
      )

    {:ok, enter(socket)}
  end

  @impl true
  def handle_params(_params, uri, socket), do: {:noreply, assign(socket, share_link: uri)}

  defp enter(%{assigns: %{name: nil}} = socket), do: assign(socket, page: :name)

  defp enter(socket) do
    %{room_id: room_id, token: token, name: name} = socket.assigns

    if connected?(socket) do
      case Rooms.join(room_id, token, name, self()) do
        {:ok, snapshot} -> Enum.reduce(snapshot, socket, &room_event/2)
        {:error, reason} -> assign(socket, page: reason)
      end
    else
      socket
    end
  end

  @impl true
  def render(%{page: :match} = assigns) do
    ~H"""
    <main
      id="match"
      phx-window-keydown={can_ready?(@match) && "ready"}
      phx-key="Enter"
      phx-throttle="500"
      phx-value-ready={to_string(not ready?(@match))}
    >
      <header id="match-header" data-phase={@match.phase} data-turn={@match.turn}>
        <span id="turn">Turn {@match.turn} of {@match.max_turns}</span>
        <span id="phase">{phase_text(@match)}</span>
        <span :if={@match.seconds_left} id="seconds-left">{@match.seconds_left} s</span>
        <span :if={@match.phase == :planning} id="ready-list">Ready: {ready_names(@match)}</span>
        <button
          :if={can_ready?(@match)}
          id="ready-button"
          phx-click="ready"
          phx-value-ready={to_string(not ready?(@match))}
        >
          {if ready?(@match), do: "Unready", else: "Ready"} (Enter)
        </button>
        <span :if={not @match.alive} id="dead">You are dead, and watch</span>
        <strong :if={@match.outcome} id="outcome">{outcome_text(@match.outcome)}</strong>
        <button :if={@match.outcome} id="back-to-lobby" phx-click="back_to_lobby">Back to the lobby</button>
      </header>
      <div id="board" phx-hook="Board" phx-update="ignore"></div>
    </main>
    """
  end

  def render(%{page: :lobby} = assigns) do
    assigns = assign(assigns, me: Enum.find(assigns.lobby.players, &(&1.id == assigns.lobby.you)))

    ~H"""
    <main id="lobby">
      <h1>Room {@room_id}</h1>
      <p :if={@lobby.last_outcome} id="last-outcome">
        Last match: {outcome_text(@lobby.last_outcome)}
      </p>
      <p>
        <label for="share-link">Link to share</label>
        <input id="share-link" type="text" readonly value={@share_link} size="50" />
      </p>

      <section
        :for={{side, title} <- [a: "Squad A", b: "Squad B", nil: "No squad yet"]}
        id={"side-#{side || "none"}"}
      >
        <h2>{title}</h2>
        <button
          :if={side}
          id={"join-#{side}"}
          phx-click="side"
          phx-value-side={side}
          disabled={@me.side == side}
        >
          Join {title}
        </button>
        <ul>
          <li :for={player <- @lobby.players} :if={player.side == side} id={"player-#{player.id}"}>
            {player.name}
            <span :if={player.id == @me.id}>(you)</span>
            <span :if={player.ready}>ready</span>
            <span :if={not player.connected}>disconnected</span>
          </li>
        </ul>
      </section>

      <section id="side-hostile">
        <h2>Hostiles</h2>
        <button
          :for={kind <- ["sentry", "patrol", "hunter"]}
          id={"add-#{kind}"}
          phx-click="add_hostile"
          phx-value-kind={kind}
        >
          Add {kind}
        </button>
        <ul>
          <li :for={hostile <- @lobby.hostiles} id={"hostile-#{hostile.id}"}>
            {hostile.kind}
            <button
              id={"remove-hostile-#{hostile.id}"}
              phx-click="remove_hostile"
              phx-value-id={hostile.id}
            >
              Remove
            </button>
          </li>
        </ul>
      </section>

      <p>
        <button
          id="lobby-ready"
          phx-click="ready"
          phx-value-ready={to_string(not @me.ready)}
          disabled={@me.side == nil}
        >
          {if @me.ready, do: "Unready", else: "Ready"}
        </button>
        <button id="leave" phx-click="leave">Leave</button>
      </p>
      <p id="lobby-hint">
        {if @lobby.can_start,
          do: "The match starts when everybody is ready.",
          else: "A match needs everybody in a squad, and somebody on at least two sides."}
      </p>

      <.name_form room_id={@room_id} name={@name} label="Change your name" />
    </main>
    """
  end

  def render(assigns) do
    ~H"""
    <main id="entry" data-page={@page}>
      <h1>Room {@room_id}</h1>
      <.name_form :if={@page == :name} room_id={@room_id} name={@name} label="Your name" />
      <p :if={@page != :name} id="notice">{notice(@page)}</p>
      <.link
        :if={@page in [:full, :match_running, :replaced]}
        id="try-again"
        href={~p"/r/#{@room_id}"}
      >
        {if @page == :replaced, do: "Play here", else: "Try again"}
      </.link>
      <p><.link navigate={~p"/"}>Front page</.link></p>
    </main>
    """
  end

  attr :room_id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true

  defp name_form(assigns) do
    ~H"""
    <.form for={%{}} id="name-form" action={~p"/r/#{@room_id}/name"} method="post">
      <label for="name">{@label}</label>
      <input
        id="name"
        name="name"
        type="text"
        value={@name}
        maxlength="20"
        required
        autocomplete="off"
      />
      <button id="save-name">OK</button>
    </.form>
    """
  end

  defp notice(:connecting), do: "Connecting"
  defp notice(:not_found), do: "There is no such room. It may have closed."
  defp notice(:full), do: "The room is full."
  defp notice(:match_running), do: "A match is running. You can join when it has ended."
  defp notice(:replaced), do: "You opened this room in another tab, and play there now."

  defp phase_text(%{phase: :planning}), do: "Planning"
  defp phase_text(%{phase: :action}), do: "Action"
  defp phase_text(%{phase: :ended}), do: "Ended"

  defp outcome_text(:draw), do: "Draw"
  defp outcome_text({:won, :a}), do: "Squad A won"
  defp outcome_text({:won, :b}), do: "Squad B won"
  defp outcome_text({:won, :hostile}), do: "The hostiles won"

  defp can_ready?(match), do: match.phase == :planning and match.alive
  defp ready?(match), do: match.you in match.ready

  defp ready_names(%{ready: []}), do: "nobody"
  defp ready_names(match), do: Enum.map_join(match.ready, ", ", &match.names[&1])

  ## From the browser

  @impl true
  def handle_event("draft", params, socket), do: {:reply, plan(:draft, params, socket), socket}
  def handle_event("probe", params, socket), do: {:reply, plan(:probe, params, socket), socket}

  def handle_event("ready", %{"ready" => ready}, socket) when ready in ["true", "false"] do
    act(socket, {:ready, ready == "true"})
  end

  def handle_event("side", %{"side" => side}, socket) when is_map_key(@sides, side) do
    act(socket, {:side, @sides[side]})
  end

  def handle_event("add_hostile", %{"kind" => kind}, socket) when is_map_key(@kinds, kind) do
    act(socket, {:add_hostile, @kinds[kind]})
  end

  def handle_event("remove_hostile", %{"id" => id}, socket) do
    act(socket, {:remove_hostile, String.to_integer(id)})
  end

  def handle_event("leave", _params, socket) do
    _ = Rooms.act(socket.assigns.room_id, socket.assigns.token, :leave)
    {:noreply, push_navigate(socket, to: ~p"/")}
  end

  def handle_event("back_to_lobby", _params, socket) do
    {:noreply, assign(socket, page: :lobby, match: nil)}
  end

  # What a refused action would have changed is on the page already, or about to be.
  defp act(socket, action) do
    case Rooms.act(socket.assigns.room_id, socket.assigns.token, action) do
      :ok -> {:noreply, socket}
      {:error, :not_found} -> {:noreply, assign(socket, page: :not_found)}
      {:error, _} -> {:noreply, socket}
    end
  end

  defp plan(kind, params, socket) do
    case Rooms.act(socket.assigns.room_id, socket.assigns.token, {kind, Map.take(params, ["hold", "orders"])}) do
      {:ok, preview} -> %{ok: true, preview: preview}
      {:error, reason} -> %{ok: false, reason: reason}
    end
  end

  ## From the room

  @impl true
  def handle_info({:room, event, payload}, socket), do: {:noreply, room_event({event, payload}, socket)}

  def handle_info({:tick, ref}, %{assigns: %{tick: ref, match: %{seconds_left: seconds}}} = socket) do
    {:noreply, count_down(socket, seconds - 1)}
  end

  # Of a planning phase that is over.
  def handle_info({:tick, _}, socket), do: {:noreply, socket}

  # The outcome and the board stay on the page until the player goes back to the lobby.
  defp room_event({:lobby, lobby}, %{assigns: %{match: %{phase: :ended}}} = socket), do: assign(socket, lobby: lobby)
  defp room_event({:lobby, lobby}, socket), do: assign(socket, page: :lobby, lobby: lobby, match: nil)

  defp room_event({:planning, payload}, socket) do
    match =
      payload
      |> Map.take([:turn, :max_turns, :you, :alive, :names, :ready])
      |> Map.merge(%{phase: :planning, outcome: nil, seconds_left: nil})

    socket
    |> assign(page: :match, match: match)
    |> count_down(payload.seconds_left)
    |> push_event("planning", payload)
    |> push_locked()
  end

  defp room_event({:team_draft, payload}, socket), do: push_event(socket, "team_draft", payload)

  defp room_event({:ready, %{ready: ready}}, socket) do
    socket |> update(:match, &%{&1 | ready: ready}) |> push_locked()
  end

  defp room_event({:action, payload}, socket) do
    socket
    |> assign(tick: nil)
    |> update(:match, &%{&1 | phase: :action, seconds_left: nil})
    |> push_event("action", payload)
  end

  defp room_event({:ended, payload}, socket) do
    %{outcome: outcome, view: view} = payload

    socket
    |> update(:match, &%{&1 | phase: :ended, outcome: outcome})
    |> push_event("ended", %{outcome: with({:won, side} <- outcome, do: side), view: view})
  end

  defp room_event({:replaced, _}, socket), do: assign(socket, page: :replaced, match: nil, tick: nil)

  defp push_locked(socket), do: push_event(socket, "locked", %{locked: ready?(socket.assigns.match)})

  defp count_down(socket, seconds) do
    tick =
      if seconds not in [nil, 0] do
        ref = make_ref()
        Process.send_after(self(), {:tick, ref}, 1000)
        ref
      end

    socket |> assign(tick: tick) |> update(:match, &%{&1 | seconds_left: seconds})
  end
end
