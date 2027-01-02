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

1. Open <http://localhost:4010> and press **Create room**. The first time, the room asks for your name. The browser remembers it, and **Change** in the lobby changes it.
2. Pick a map, the yard or the office. Anybody in the room can, and everybody has to press Ready again after it. Join a squad, pick a gun, and add hostiles to play against. Bots fill up a squad: they fight on your side, and plan anew whenever you change your plan. Others join by the link on the page. Whoever shares a browser shares the place in the room, so use a private window or another browser for a second player.
3. Press **Ready**. The match starts when everybody is ready.
4. Each turn, plan one move and one aim on the board and press **Ready**, or wait for the clock. Then all plans play out at once, in 8 steps.

A match ends when one side is left, or as a draw after 40 turns. Reloading the page gives your place back. The constants, the guns among them, are in `config/config.exs`; restart the server after a change.

## Controls

Pick a gun in the lobby: it decides how wide and how far you aim, and how fast you fire. In a match, a plan is one move and then one aim. Click a tile to move there, then click a tile to aim at. The gun fires by itself at enemies in its cone once it is armed, so the shorter the move, the sooner and the more often it fires. Either can be left out: a move alone aims ahead, the way that you walked. For an aim without a move, press **Aim** first. A plan without both keeps the cone that is up.

| Key | What it does |
| --- | --- |
| Click | Moves to the tile, and with Aim chosen, aims at it. Another click with Aim chosen moves the aim |
| `G` | Choose Move, to replace the move. The aim stays if it is still in range |
| `F` | Choose Aim |
| `Esc`, right click | Back from Aim to Move |
| `C` | Clear the plan |
| `Enter` | Ready, or not |
| `V` | Show the last action phase again; once more to stop |
| `L` | Back to the lobby, after the match |
| `H` | Show or hide the keys, and what the colours of the steps mean |
| Wheel | Zoom |
| `W`, `A`, `S`, `D`, the arrow keys, the pointer at the edge of the window, or drag with the right or middle button | Scroll. The edge does nothing while the pointer is over a box |
| `Q`, `E` | Turn the view by a quarter |
| `Space` | Bring the view back to your character |

On the tiles, blue is movement, yellow is firing, and red is what your squad knows of enemies:

- **With Move chosen:** the tiles that you can reach, and your way in a stronger blue.
- **With Aim chosen:** your cone, and the tile where your way ends. A cone that is not armed before the turn ends is much paler. The cone that a click would set is pale too, around the bright tile under the pointer. A grey tile under the pointer means that a click would do nothing useful there: the cone would cover nothing, or with Move chosen, the way would end sooner.
- **After Ready:** your way and your cone together.
- **Your squad:** everybody stands where their plan ends, with a short yellow wedge for the way they will aim. The wedges are not there while Move is chosen.
- **Enemies:** a red tile under each that is in sight and under the ghost of each that was seen before, and red arrows along the way that one was seen to walk.
- **Dark floor** is what nobody of your squad sees.

The board fills the window, with three boxes over it:

- **Top left, the round:** two bars while you plan and a triangle while the turn plays, the turn, and the seconds left.
- **Top right, the squad:** everybody with health and gun, bots included. A ring is still planning, a tick is ready, a cross is dead. Under them is the small map. Click on it to look somewhere else.
- **Bottom centre, your character:** your gun, with its numbers when you point at it, your health, the steps of the turn, and the buttons. The grey ones are places for what is to come.

The bar of steps has a cell for each step of the turn, coloured by what your character does in it: moving, opening a door, arming, armed, or standing. Point at a cell to see where you are after that step, and at a tile to see what a click would do. A pointer with a cross means that the click would do nothing. Your plan is walked once when it changes, and your character then stands where it ends.

`Loud` of a gun is how many tiles away its shots are heard. A red disc on the floor is a shot that your squad heard and whose shooter it did not see. It stays for two turns.

Glass stops a shot and breaks. After that, people and shots go through.

## Demos

Every match is recorded when it ends. <http://localhost:4010/demos>, or `/demos` on the live site, lists the last 100, newest first, and each can be downloaded as a JSON file. There is no password, and no names of players are in the files.

A demo holds the constants, the map, the seed, who was on which side with which gun, every plan of every turn, and a hash of the state after each turn. It names the version of its `format` and the `build`, the git commit that recorded it, which is `dev` outside the production image. It plays again exactly only on that build, or on one with the same rules. A demo of format 1 is from before guns, and one of format 2 from before bots: they are still listed and can be downloaded, but they cannot be played again. There is no viewer. To check that one plays again the same, put the file in the repository and run:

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
