app := "docker compose run --rm app"
image_compose := "docker compose -f compose.image.yaml"
e2e_compose := "docker compose -f compose.e2e.yaml"

# Dashes, curly quotes, and the ellipsis
punctuation := "\u{2013}|\u{2014}|\u{2018}|\u{2019}|\u{201c}|\u{201d}|\u{2026}"

# List every recipe
[private]
default:
    @just --list

# Build the dev image
build:
    docker compose build

# Build the image, fetch dependencies, create the database
install: build
    {{ app }} mix deps.get --check-locked
    {{ app }} npm ci --prefix assets
    {{ app }} npm ci --prefix e2e
    {{ app }} mix assets.setup
    {{ app }} mix ecto.setup

# Run pending migrations, then the server on http://localhost:4010
start:
    {{ app }} mix ecto.migrate
    docker compose up app

# Stop and remove every container of this project; the data stays
stop:
    docker compose down

# Elixir tests; takes a path, or path:line
test *args:
    {{ app }} mix test --warnings-as-errors {{ args }}

# The browser tests against the production image, in Docker; takes arguments for `playwright test`
e2e *args:
    {{ e2e_compose }} build app
    {{ e2e_compose }} run --rm playwright npx playwright test {{ args }}; \
    status=$?; \
    [ $status -eq 0 ] || { mkdir -p e2e/test-results; {{ e2e_compose }} logs --no-color app; } | tee e2e/test-results/server.log | tail -50; \
    {{ e2e_compose }} down; \
    exit $status

# Every test suite
test-all: test e2e

# Time a turn, a preview, a hostile, and a view
bench:
    {{ app }} mix run --no-start bench/sim.exs

# Play matches of bots, and print who won and what the guns did; explains itself without arguments
sim *args:
    {{ app }} mix run --no-start -e 'Tactics.Simulations.main(System.argv())' -- {{ args }}

# The runtime cycles leave out the router: every page links through it, and it names every
# page, which is a cycle that Phoenix makes. Any other cycle is ours.

# Every static check, the cheap ones first. The audits need the network
check: check-punctuation
    {{ app }} mix deps.get --check-locked
    {{ app }} mix deps.unlock --check-unused
    {{ app }} mix format --check-formatted
    {{ app }} assets/node_modules/.bin/biome check --error-on-warnings
    {{ app }} assets/node_modules/.bin/tsc --noEmit --project assets
    {{ app }} assets/node_modules/.bin/tsc --noEmit --project e2e
    {{ app }} mix compile --warnings-as-errors --all-warnings
    docker compose run --rm -e MIX_ENV=test app mix compile --warnings-as-errors --all-warnings
    {{ app }} mix xref graph --format cycles --label compile-connected --fail-above 0
    {{ app }} mix xref graph --format cycles --exclude lib/tactics_web/router.ex --fail-above 0
    {{ app }} mix credo
    {{ app }} mix sobelow
    {{ app }} mix excellent_migrations.check_safety
    {{ app }} mix hex.audit
    {{ app }} mix deps.audit
    {{ app }} npm audit --prefix assets --audit-level=high
    {{ app }} npm audit --prefix e2e --audit-level=high
    {{ app }} mix dialyzer

# ASCII punctuation in every file, because Credo only reads .ex and .exs. The checks that
# look for these characters have to name them. git grep exits with 1 if it finds nothing
[private]
check-punctuation:
    git grep --untracked -nE "{{ punctuation }}" -- ':!.credo/checks'; [ $? -eq 1 ]

# Build the production image
image:
    {{ image_compose }} build

# Run the production image with a database of its own, check what it serves, and remove both
image-smoke: image
    {{ image_compose }} up --abort-on-container-exit --exit-code-from smoke; \
    status=$?; \
    {{ image_compose }} down; \
    exit $status

# Put the image of a commit live through Coolify; GitHub Actions runs this, see README.md
deploy sha:
    scripts/deploy.sh {{ quote(sha) }}

# Open a shell in the dev container
shell:
    {{ app }} bash
