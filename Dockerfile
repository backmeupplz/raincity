FROM rust:1.99-slim-bookworm AS build
WORKDIR /src
COPY server/ server/
ARG CARGO_BUILD_JOBS=2
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/server/target \
    cd server && cargo build --locked --release && cp target/release/raincity /raincity

FROM debian:bookworm-slim
RUN apt-get update && apt-get upgrade -y && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /raincity /usr/local/bin/raincity
COPY web/ /web/
ENV WEB_DIR=/web LISTEN=0.0.0.0:8080
EXPOSE 8080
STOPSIGNAL SIGTERM
CMD ["raincity"]
