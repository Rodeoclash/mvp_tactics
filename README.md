# Isometric tactics

An exploration of a simultaneous-turn tactics game on a grid, played in a browser; [SPEC.md](SPEC.md) says what it is and what gets built.

## Quick start

You need Docker and [mise](https://mise.jdx.dev). Everything else runs in containers.

```sh
mise install     # install just
just install     # build the image, fetch dependencies, create the database
just start       # run the server on http://localhost:4010
```

`just stop` stops every container. `just check` and `just test-all` run the checks and the tests. `just` lists the rest.
