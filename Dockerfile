FROM rust:1.100-slim-bookworm@sha256:e3036f29d25b7c8ff3f27766a8cf672ccb288e352a830952b027cd8bd929476e AS build
WORKDIR /src
COPY server/ server/
ARG CARGO_BUILD_JOBS=2
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/server/target \
    cd server && cargo build --locked --release && cp target/release/raincity /raincity

FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c
RUN apt-get update && apt-get upgrade -y && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /raincity /usr/local/bin/raincity
COPY web/ /web/
ENV WEB_DIR=/web LISTEN=0.0.0.0:8080
EXPOSE 8080
STOPSIGNAL SIGTERM
CMD ["raincity"]
