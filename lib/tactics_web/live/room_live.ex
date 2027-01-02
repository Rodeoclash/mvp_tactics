defmodule TacticsWeb.RoomLive do
  @moduledoc false
  use TacticsWeb, :live_view

  import TacticsWeb.Panel

  alias Phoenix.LiveView.JS
  alias Tactics.Rooms

  @kinds %{"patrol" => :patrol, "hunter" => :hunter}

  @impl true
  def mount(%{"id" => room_id}, session, socket) do
    %{"player_token" => token} = session

    socket =
      assign(socket,
        room_id: room_id,
        token: token,
        name: session["player_name"],
        # Whether the form with the new name goes on to the session
        renamed?: false,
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
    <main id="match">
      <div id="board" phx-hook="Board" phx-update="ignore"></div>
      <.round_box match={@match} />
      <.squad_box match={@match} />
      <.panel match={@match} />
      <.keys_help />
    </main>
    """
  end

  def render(%{page: :lobby} = assigns) do
    assigns = assign(assigns, me: Enum.find(assigns.lobby.players, &(&1.id == assigns.lobby.you)))

    ~H"""
    <main id="lobby">
      <h1>Room {@room_id}</h1>
      <div id="your-name">
        You are <strong>{@me.name}</strong>
        <button
          id="change-name"
          phx-click={
            JS.toggle(to: "#lobby #name-form", display: "inline-block") |> JS.focus(to: "#name")
          }
        >
          Change
        </button>
        <.name_form
          room_id={@room_id}
          name={@name}
          label="New name"
          phx-submit="rename"
          phx-trigger-action={@renamed?}
        />
      </div>
      <p :if={@lobby.last_outcome} id="last-outcome">
        Last match:
        <strong data-side={winning_squad(@lobby.last_outcome)}>
          {outcome_text(@lobby.last_outcome)}
        </strong>
      </p>
      <p>
        <label for="share-link">Link to share</label>
        <input id="share-link" type="text" readonly value={@share_link} size="50" />
      </p>

      <div id="squads">
        <section :for={side <- @lobby.squads} id={"side-#{side}"} data-side={side}>
          <h2>{side_text(side)}</h2>
          <button
            id={"join-#{side}"}
            phx-click="side"
            phx-value-side={side}
            disabled={@me.side == side}
          >
            Join {side_text(side)}
          </button>
          <button id={"add-bot-#{side}"} phx-click="add_bot" phx-value-side={side}>
            Add bot
          </button>
          <ul>
            <.player_item
              :for={player <- @lobby.players}
              :if={player.side == side}
              player={player}
              lobby={@lobby}
            />
            <li :for={bot <- @lobby.bots} :if={bot.side == side} id={"bot-#{bot.id}"}>
              Bot <span class="player-gun">{find_gun(@lobby.guns, bot.gun).name}</span>
              <button id={"remove-bot-#{bot.id}"} phx-click="remove_bot" phx-value-id={bot.id}>
                Remove
              </button>
            </li>
          </ul>
        </section>
      </div>

      <section id="side-none">
        <h2>No squad yet</h2>
        <ul>
          <.player_item
            :for={player <- @lobby.players}
            :if={player.side == nil}
            player={player}
            lobby={@lobby}
          />
        </ul>
      </section>

      <div class="columns">
        <section id="maps" class="choices">
          <h2>Map</h2>
          <button
            :for={map <- @lobby.maps}
            id={"map-#{map.id}"}
            phx-click="map"
            phx-value-map={map.id}
            aria-pressed={to_string(@lobby.map == map.id)}
          >
            <strong>{map.name}</strong>
          </button>
        </section>

        <section id="guns" class="choices">
          <h2>Your gun</h2>
          <button
            :for={gun <- @lobby.guns}
            id={"gun-#{gun.id}"}
            phx-click="gun"
            phx-value-gun={gun.id}
            aria-pressed={to_string(@me.gun == gun.id)}
          >
            <strong>{gun.name}</strong>
            <.gun_numbers gun={gun} />
          </button>
        </section>
      </div>

      <section id="side-hostile">
        <h2>Hostiles</h2>
        <button
          :for={kind <- ["patrol", "hunter"]}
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
          else: "A match needs every player in a squad, and somebody on at least two sides."}
      </p>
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

  attr :player, :map, required: true
  attr :lobby, :map, required: true

  defp player_item(assigns) do
    ~H"""
    <li id={"player-#{@player.id}"}>
      {@player.name}
      <span :if={@player.id == @lobby.you}>(you)</span>
      <span class="player-gun">{find_gun(@lobby.guns, @player.gun).name}</span>
      <span :if={@player.ready}>ready</span>
      <span :if={not @player.connected}>disconnected</span>
    </li>
    """
  end

  attr :room_id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :rest, :global

  # Goes to the controller, because a LiveView cannot write to the session.
  defp name_form(assigns) do
    ~H"""
    <.form for={%{}} id="name-form" action={~p"/r/#{@room_id}/name"} method="post" {@rest}>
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

  ## From the browser

  @impl true
  def handle_event("draft", params, socket) do
    draft = Map.take(params, ["move", "aim"])
    reply = plan(:draft, draft, socket)

    changes =
      case reply do
        %{ok: true, preview: preview} -> %{draft: draft, preview: preview}
        # The board shows that, and the plan before it stands.
        %{ok: false} -> %{}
      end

    {:reply, reply, update_match(socket, changes)}
  end

  def handle_event("probe", params, socket) do
    {:reply, plan(:probe, Map.take(params, ["move", "aim"]), socket), socket}
  end

  def handle_event("ready", %{"ready" => ready}, socket) when ready in ["true", "false"] do
    act(socket, {:ready, ready == "true"})
  end

  def handle_event("side", %{"side" => side}, socket), do: act(socket, {:side, squad_named(socket, side)})

  def handle_event("gun", %{"gun" => gun}, socket), do: act(socket, {:gun, gun})
  def handle_event("map", %{"map" => map}, socket), do: act(socket, {:map, map})

  # The room knows the new name at once. Then the page sends the form on to the session, without
  # which the next load of a page would bring the old name back.
  def handle_event("rename", %{"name" => name}, socket) do
    case Rooms.act(socket.assigns.room_id, socket.assigns.token, {:name, name}) do
      :ok -> {:noreply, assign(socket, name: name, renamed?: true)}
      {:error, :not_found} -> {:noreply, assign(socket, page: :not_found)}
      {:error, _} -> {:noreply, socket}
    end
  end

  def handle_event("add_hostile", %{"kind" => kind}, socket) when is_map_key(@kinds, kind) do
    act(socket, {:add_hostile, @kinds[kind]})
  end

  def handle_event("remove_hostile", %{"id" => id}, socket) do
    act(socket, {:remove_hostile, String.to_integer(id)})
  end

  def handle_event("add_bot", %{"side" => side}, socket), do: act(socket, {:add_bot, squad_named(socket, side)})

  def handle_event("remove_bot", %{"id" => id}, socket) do
    act(socket, {:remove_bot, String.to_integer(id)})
  end

  def handle_event("leave", _params, socket) do
    _ = Rooms.act(socket.assigns.room_id, socket.assigns.token, :leave)
    {:noreply, push_navigate(socket, to: ~p"/")}
  end

  def handle_event("back_to_lobby", _params, socket) do
    {:noreply, assign(socket, page: :lobby, match: nil)}
  end

  # Raises for a side that no column of the lobby has.
  defp squad_named(socket, name) do
    [side] = Enum.filter(socket.assigns.lobby.squads, &(Atom.to_string(&1) == name))
    side
  end

  # What a refused action would have changed is on the page already, or about to be.
  defp act(socket, action) do
    case Rooms.act(socket.assigns.room_id, socket.assigns.token, action) do
      :ok -> {:noreply, socket}
      {:error, :not_found} -> {:noreply, assign(socket, page: :not_found)}
      {:error, _} -> {:noreply, socket}
    end
  end

  defp plan(kind, draft, socket) do
    case Rooms.act(socket.assigns.room_id, socket.assigns.token, {kind, draft}) do
      {:ok, preview} -> %{ok: true, preview: preview}
      {:error, reason} -> %{ok: false, reason: reason}
    end
  end

  # A draft can still be on its way when the match leaves the page.
  defp update_match(%{assigns: %{match: nil}} = socket, _changes), do: socket
  defp update_match(socket, changes), do: update(socket, :match, &Map.merge(&1, changes))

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
    %{match: last_match} = socket.assigns

    match =
      payload
      |> Map.take([:turn, :max_turns, :max_health, :constants, :guns, :you, :alive, :names, :ready, :draft, :preview])
      |> Map.merge(%{
        phase: :planning,
        side: payload.view.side,
        squad: squad(payload.view),
        outcome: nil,
        seconds_left: nil,
        # Whether there is a turn to show again
        played?: last_match != nil and last_match.played?
      })

    socket
    |> assign(page: :match, match: match)
    |> count_down(payload.seconds_left)
    |> push_event("planning", payload)
    |> push_locked()
  end

  defp room_event({:team_draft, payload}, socket), do: push_event(socket, "team_draft", payload)

  defp room_event({:ready, %{ready: ready}}, socket) do
    socket |> update_match(%{ready: ready}) |> push_locked()
  end

  defp room_event({:action, payload}, socket) do
    socket
    |> assign(tick: nil)
    |> update_match(%{phase: :action, seconds_left: nil, played?: true})
    |> push_event("action", payload)
  end

  defp room_event({:ended, payload}, socket) do
    %{outcome: outcome, view: view} = payload

    socket
    |> update_match(%{phase: :ended, outcome: outcome, squad: squad(view)})
    |> push_event("ended", %{outcome: with({:won, side} <- outcome, do: side), view: view})
  end

  defp room_event({:replaced, _}, socket), do: assign(socket, page: :replaced, match: nil, tick: nil)

  # Health changes only once a turn has been played, so the boxes never run ahead of the board.
  defp squad(view) do
    for character <- view.own, do: Map.take(character, [:id, :health, :alive, :gun])
  end

  defp push_locked(socket) do
    %{you: you, ready: ready} = socket.assigns.match
    push_event(socket, "locked", %{locked: you in ready})
  end

  defp count_down(socket, seconds) do
    tick =
      if seconds not in [nil, 0] do
        ref = make_ref()
        Process.send_after(self(), {:tick, ref}, 1000)
        ref
      end

    socket |> assign(tick: tick) |> update_match(%{seconds_left: seconds})
  end
end
