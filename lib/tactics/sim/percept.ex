defmodule Tactics.Sim.Percept do
  # What one character has to plan from. Plans, previews, and hostiles are worked out from
  # this and never from the match state, so they cannot give away what it hides.
  #
  # For a hostile, each field is what it sees itself now, what it saw itself before, what it
  # knows of itself, or what everybody knows: the rules, the turn, and the layout of the map.
  @moduledoc false

  alias Tactics.Sim.Board
  alias Tactics.Sim.Knowledge
  alias Tactics.Sim.Rules

  @enforce_keys [:constants, :board, :turn, :self, :gun, :doors, :enemies, :sightings, :occupied]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          constants: Rules.constants(),
          # Without the starts and the posts, which say where others may be
          board: Board.t(),
          turn: pos_integer,
          # The character itself, as in the match state
          self: map,
          # The one that it carries
          gun: Rules.gun(),
          # Doors known to be open
          doors: Board.open(),
          # Enemies in sight
          enemies: [%{id: pos_integer, tile: Board.tile()}],
          # Where each enemy was seen last
          sightings: %{pos_integer => Knowledge.sighting()},
          # Tiles on which somebody else is known to stand
          occupied: MapSet.t(Board.tile())
        }
end
