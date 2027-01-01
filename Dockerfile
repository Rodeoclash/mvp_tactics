ARG NODE_VERSION=26.15.1-trixie-slim@sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e
# The same as in docker/dev.Dockerfile
ARG ELIXIR_VERSION=1.20.5-erlang-29.2.1-debian-trixie-20261218@sha256:b51d552ca94777715279a436ab50898627a01b2e08eedfb3079acb6b2d598a58
# The Debian that the Elixir image is made from, because the release brings its Erlang along
ARG DEBIAN_VERSION=trixie-20261218-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

FROM node:${NODE_VERSION} AS node_modules

WORKDIR /build

COPY assets/package.json assets/package-lock.json ./
RUN npm ci --omit=dev

FROM hexpm/elixir:${ELIXIR_VERSION} AS build

ENV MIX_ENV=prod

WORKDIR /app

RUN apt-get update && \
    apt-get install -yq --no-install-recommends ca-certificates && \
    rm -rf /var/lib/apt/lists/*

RUN mix local.hex --force && \
    mix local.rebar --force

COPY mix.exs mix.lock ./
RUN mix deps.get --only prod --check-locked

# Only compile-time config, so a change to runtime.exs does not recompile the dependencies.
COPY config/config.exs config/prod.exs config/
RUN mix deps.compile
RUN mix assets.setup

COPY priv priv
COPY lib lib
COPY assets assets
COPY --from=node_modules /build/node_modules assets/node_modules
RUN mix assets.deploy
RUN mix compile

COPY config/runtime.exs config/
COPY rel rel
RUN mix release

FROM debian:${DEBIAN_VERSION}

RUN apt-get update && \
    apt-get install -yq --no-install-recommends \
    ca-certificates \
    curl \
    libncurses6 \
    libstdc++6 \
    locales \
    openssl && \
    rm -rf /var/lib/apt/lists/* && \
    sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && \
    locale-gen

ENV LANG=en_US.UTF-8 \
    PORT=4000

WORKDIR /app

# The release writes its evaluated runtime config under /app at boot.
RUN chown nobody /app
COPY --from=build --chown=nobody:root /app/_build/prod/rel/tactics ./

# The full git commit. Late, so that it leaves the layers above cached.
ARG BUILD_SHA=dev
ENV BUILD_SHA=${BUILD_SHA}

USER nobody

EXPOSE 4000

HEALTHCHECK CMD curl --fail "http://localhost:$PORT/health/live" || exit 1

CMD ["/app/bin/server"]
