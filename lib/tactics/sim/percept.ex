defmodule Tactics.Sim.Percept do
  # What one character has to plan from. Plans, previews, and hostiles are worked out from
  # this and never from the match state, so they cannot give away what it hides.
  @moduledoc false

  alias Tactics.Sim.Board

  @enforce_keys [:constants, :board, :turn, :self, :doors, :enemies, :sightings, :occupied]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          constants: Tactics.Sim.Rules.constants(),
          board: Board.t(),
          turn: pos_integer,
          # The character itself, as in the match state
          self: map,
          # Doors known to be open
          doors: Board.open(),
          # Enemies in sight
          enemies: [%{id: pos_integer, tile: Board.tile()}],
          # Where each enemy was seen last
          sightings: %{
            pos_integer => %{tile: Board.tile(), facing: Board.direction(), turn: integer, step: integer}
          },
          # Tiles on which somebody else is known to stand
          occupied: MapSet.t(Board.tile())
        }
end
