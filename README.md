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

`just e2e` builds the production image from the working tree and plays in it with a browser, so the first run takes longer. To look for a test that fails now and then, repeat it: `just e2e --repeat-each 30 --workers 4`. What a failed test leaves is in `e2e/test-results/`: a trace, a screenshot, and `server.log`, the log of the server.

## Play

1. Open <http://localhost:4010>, press **Create room**, and enter a name.
2. Join a squad, pick a gun, and add hostiles to play against. Others join by the link on the page. Whoever shares a browser shares the place in the room, so use a private window or another browser for a second player.
3. Press **Ready**. The match starts when everybody is ready.
4. Each turn, plan one move and one aim on the board and press **Ready**, or wait for the clock. Then all plans play out at once, in 8 steps.

A match ends when one side is left, or as a draw after 40 turns. Reloading the page gives your place back. The constants, the guns among them, are in `config/config.exs`; restart the server after a change.

## Controls

The panel at the bottom has a button for everything that a character can do, with its key and its cost. Click a tile to move there. For anything else, press a button and then click a tile; the next click is a move again.

| Key | What it does |
| --- | --- |
| `G` | Move to the tile that you click next. That is also what a click does when nothing is chosen |
| `1`, `2`, `3` | Overwatch towards the tile that you click next: narrow, medium, wide |
| `F` | Shoot at the tile that you click next |
| `T` | Turn on the spot towards the tile that you click next |
| `Esc`, right click | Back to moving |
| `X` | Wait one step |
| `K` | Hold the cone that is up, or not |
| `Z` or `Backspace` | Take back the last order |
| `C` | Take back all orders |
| `Enter` | Ready, or not |
| `V` | Show the last action phase again; once more to stop |
| `H` | Show or hide the keys |
| Wheel | Zoom |
| `W`, `A`, `S`, `D`, the arrow keys, or drag with the right or middle button | Scroll |
| `Q`, `E` | Turn the view by a quarter |
| `Space` | Bring the view back to your character |

Each dot is a point of this turn: a full one is left, an empty one is spent by your plan, and a crossed one pays for the cone that you hold. The green diamonds are banked points. They are spent by themselves: the first steps of a move take one each and cover two tiles.

Point at a tile to see what a click would do, and at an order of the list to see where you are after it. The tiles with a blue tint are those that you would see from where the plan leaves you, and the yellow arrow is the way you would face.

Zoomed in, the small map shows the whole board. Click on it to look somewhere else.

## Demos

Every match is recorded when it ends. <http://localhost:4010/demos>, or `/demos` on the live site, lists the last 100, newest first, and each can be downloaded as a JSON file. There is no password, and no names of players are in the files.

A demo holds the constants, the map, the seed, who was on which side with which gun, every plan of every turn, and a hash of the state after each turn. It names the version of its `format` and the `build`, the git commit that recorded it, which is `dev` outside the production image. It plays again exactly only on that build, or on one with the same rules. A demo of format 1 is from before guns: it is still listed and can be downloaded, but it cannot be played again. There is no viewer. To check that one plays again the same, put the file in the repository and run:

```sh
docker compose run --rm app mix run --no-start -e 'File.read!("demo.json") |> Tactics.Matches.read_demo!() |> Tactics.Matches.verify() |> IO.inspect()'
```

## Deploy

Every push to `main` goes live through GitHub Actions (`.github/workflows/cd.yml`), unless it changes only Markdown files:

1. It builds the root `Dockerfile` and pushes the image to `ghcr.io/<owner>/<repo>`, in lower case, tagged with the commit SHA and `main`.
2. It sets that SHA as the image tag of the application in Coolify, starts a deployment, and waits until Coolify has finished it and `https://<DEPLOY_HOST>/health/live` answers `ok`.

The server only pulls and runs the image; it builds nothing. The image runs the pending migrations each time it starts, before the server. No tests run in Actions, so run them before you push. To try the production image here first, run `just image-smoke`. To deploy `main` again, run the CD workflow by hand from the Actions tab.

| What | Value |
| --- | --- |
| Public domain | `mvp-isometric.richardson.co.nz`, an A record in Route 53 |
| Coolify team and server | team "Samuel Richardson", server `personal` |
| GitHub repository, `<owner>/<repo>` | `Rodeoclash/mvp_tactics` |

### One-time setup

**1. Coolify Postgres.** On [Coolify Cloud](https://app.coolify.io), create a resource of type PostgreSQL, in the project, environment, server, and destination (Docker network) that the application will be in. Start it before the first deploy.

| Setting | Value |
| --- | --- |
| Image | `postgres:18.7-trixie`, the version used in development. Set it when you create the database, because the path of the volume depends on it |
| Initial database | `tactics` |
| User and password | `postgres`, and the password that Coolify generates |
| Persistent storage | the volume that Coolify adds. Check that its destination path is `/var/lib/postgresql` |
| Port mappings, public access | none |
| SSL | off. The traffic stays inside the Docker network |

**2. Coolify application.** Create a resource of type Docker Image.

| Setting | Value |
| --- | --- |
| Image | `ghcr.io/<owner>/<repo>`, in lower case |
| Tag | `main`; the first deploy replaces it with a commit SHA |
| Domain | `https://` and the public domain |
| Ports exposes | `4000` |
| Port mappings | empty. With one, Coolify stops the old container before it knows that the new one works |
| Health check | Coolify's own is off, as for the FPS prototype, so it goes by the `HEALTHCHECK` of the image. With Coolify's switched on, the first deploy worked and the next two failed after 5 and 9 minutes, with the old container left running. Why is not known: the API token cannot read deployment logs |

The image is built for `linux/amd64`, so the server must be x86-64.

Environment variables. The container does not start without the first three:

| Variable | Value |
| --- | --- |
| `DATABASE_URL` | the internal URL that Coolify shows for the database, such as `postgres://postgres:<password>@<database UUID>:5432/tactics` |
| `SECRET_KEY_BASE` | output of `docker compose run --rm app mix phx.gen.secret` |
| `PHX_HOST` | the public domain, without `https://`. It must be the one that players open, or the server refuses their connections to the pages |
| `POOL_SIZE` | optional, connections to the database (10) |
| `ECTO_IPV6` | optional, `true` if the database is reached over IPv6 |
| `PORT` | optional, the port that the server listens on (4000) |

**3. GitHub.** In the repository, under Settings > Secrets and variables > Actions, create:

| Kind | Name | Value |
| --- | --- | --- |
| Secret | `COOLIFY_TOKEN` | a Coolify API token with the permissions `read`, `write`, and `deploy`, from Keys & Tokens > API tokens |
| Variable | `COOLIFY_APP_UUID` | the UUID of the application, the last part of its address in Coolify |
| Variable | `DEPLOY_HOST` | the public domain, without `https://`, the same as `PHX_HOST` |

**4. Image access.** The first run of the CD workflow creates the package in GHCR. GitHub makes new packages private, so that run's deploy fails until the server can pull the image. Either make the package public (on GitHub, open the package > Package settings > Change visibility), or run `docker login ghcr.io` on the server, as the user that Coolify connects with, using a personal access token that has only `read:packages`. Then re-run the failed job.

If the repository gets another name, so does the image: change it in the application in Coolify, and see to the access of the new package.

### Roll back

Run the Rollback workflow from the Actions tab with the full SHA of an earlier commit on `main` that the CD workflow has built. It puts that commit's image live without a build. The next deploy puts the newest commit live again, so revert the bad one first.

If a new container does not become healthy, for example because a migration failed, Coolify keeps the old one running and the workflow fails. The application still has the new tag then, so roll back before you restart it in Coolify.

A rollback does not undo migrations.

### Good to know

- Every deploy or restart closes all rooms and ends their matches. Recorded matches are in Postgres and survive. A match is recorded when it ends, so one that a deploy cuts short is not.
- Run one instance only. Each room lives in the memory of one server, and a second one would not know it.
- During a deploy, the old container still runs while the new one migrates the database. Write migrations that the previous commit can live with.
- Pages connect to the server by WebSocket, under the path `/live`. A proxy or firewall in front of Coolify has to let that through.
- The volume is not a backup. Set up scheduled backups of the database in Coolify if the recorded matches matter.
