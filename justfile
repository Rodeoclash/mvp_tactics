app := "docker compose run --rm app"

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
    docker compose --profile e2e down

# Elixir tests; takes a path, or path:line
test *args:
    {{ app }} mix test --warnings-as-errors {{ args }}

# The browser smoke test, in Docker; takes arguments for `playwright test`
e2e *args:
    docker compose run --rm playwright npx playwright test {{ args }}; \
    status=$?; \
    [ $status -eq 0 ] || docker compose --profile e2e logs --tail=50 e2e-server; \
    docker compose --profile e2e rm --stop --force e2e-server; \
    exit $status

# Every test suite
test-all: test e2e

# Time a turn, a preview, a hostile, and a view
bench:
    {{ app }} mix run --no-start bench/sim.exs

# Every static check
check:
    {{ app }} mix format --check-formatted
    {{ app }} mix compile --warnings-as-errors
    {{ app }} mix xref graph --format cycles --label compile-connected --fail-above 0
    {{ app }} mix credo --strict
    {{ app }} mix dialyzer
    {{ app }} assets/node_modules/.bin/biome check --error-on-warnings
    {{ app }} assets/node_modules/.bin/tsc --noEmit --project assets
    {{ app }} assets/node_modules/.bin/tsc --noEmit --project e2e

# Open a shell in the dev container
shell:
    {{ app }} bash
