defmodule Tactics.Sim.Percept do
  # What one character has to plan from. Plans, previews, hostiles, and bots are worked out from
  # this and never from the match state, so they cannot give away what it hides.
  #
  # For a hostile, each field is what it sees itself now, what it saw or heard itself before,
  # what it knows of itself, or what everybody knows: the rules, the turn, and the layout of the
  # map. For a player or a bot it is what the squad knows in the same way.
  @moduledoc false

  alias Tactics.Sim.Board
  alias Tactics.Sim.Knowledge
  alias Tactics.Sim.Rules

  @enforce_keys [:constants, :board, :turn, :self, :gun, :open, :enemies, :sightings, :heard, :mates, :occupied]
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
          # Doors known to be open, and panes known to be broken
          open: Board.open(),
          # Enemies in sight
          enemies: [%{id: pos_integer, tile: Board.tile()}],
          # Where each enemy was seen last
          sightings: %{pos_integer => Knowledge.sighting()},
          # Shots of the turn just played whose shooter was not seen firing. Whoever wants to
          # know of earlier ones has to remember them
          heard: [Knowledge.noise()],
          # The other living members of the squad. Empty for a hostile, which has none
          mates: [%{id: pos_integer, kind: atom, tile: Board.tile(), facing: Board.direction()}],
          # Tiles on which somebody else is known to stand
          occupied: MapSet.t(Board.tile())
        }
end
