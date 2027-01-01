# Isometric tactics

An exploration of a simultaneous-turn tactics game on a grid, played in a browser; [SPEC.md](SPEC.md) says what it is and what gets built.

## Quick start

You need Docker and [mise](https://mise.jdx.dev). Everything else runs in containers.

```sh
mise install     # install just
just install     # build the image, fetch dependencies, create the database
just start       # run the server on http://localhost:4010
```

`just start` also runs new migrations. Run `just install` again only when a dependency changed. `just stop` stops every container. `just check` and `just test-all` run the checks and the tests. `just` lists the rest.

## Play

1. Open <http://localhost:4010>, press **Create room**, and enter a name.
2. Join a squad, and add hostiles to play against. Others join by the link on the page. Whoever shares a browser shares the place in the room, so use a private window or another browser for a second player.
3. Press **Ready**. The match starts when everybody is ready.
4. Each turn, plan 8 steps on the board and press **Ready**, or wait for the clock. Then all plans play out at once.

A match ends when one side is left, or as a draw after 40 turns. Reloading the page gives your place back. The constants are in `config/config.exs`; restart the server after a change.

## Controls

| Key | What it does |
| --- | --- |
| `G`, `S` | Go, or sprint, to the tile that you click next |
| `1`, `2`, `3` | Overwatch towards the tile that you click next: narrow, medium, wide |
| `F` | Shoot at the tile that you click next |
| `T` | Turn on the spot towards the tile that you click next |
| `W` | Wait one step |
| `K` | Hold the cone that is up, or not |
| `Z` or `Backspace` | Take back the last order |
| `C` | Take back all orders |
| `Enter` | Ready, or not |
| `V` | Show the last action phase again; once more to stop |
| `H` | Show or hide the keys |
| Wheel | Zoom |
| Arrow keys, or drag with the right or middle button | Scroll |
| `Q`, `E` | Turn the view by a quarter |
| `Space` | Bring the view back to your character |

Point at a tile to see what a click would do, and at a step of the strip to see where you are then. The tiles with a blue tint are those that you would see from where the plan leaves you, and the yellow arrow is the way you would face.

Zoomed in, the small map shows the whole board. Click on it to look somewhere else.
