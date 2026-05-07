# =============================================================================
# BrowserQuest — Mozilla's classic open-source MMORPG
#
# Built from the upstream archive (mozilla-archive/BrowserQuest). The codebase
# is old but small, so we pin Node 14 (last LTS that runs the original deps
# cleanly) on Alpine for a tiny image. The `start-bq.sh` wrapper boots both the
# game server (websocket) and a tiny static fileserver for the client, then
# reverse-proxies them onto a single port (:8000).
# =============================================================================

FROM node:14-alpine AS build

ARG BQ_REPO=https://github.com/browserquest/BrowserQuest.git
ARG BQ_REF=master

RUN apk add --no-cache git python3 make g++

WORKDIR /opt
RUN git clone --depth=1 --branch ${BQ_REF} ${BQ_REPO} BrowserQuest

WORKDIR /opt/BrowserQuest

# Old code base; allow legacy peer / engine quirks.
ENV npm_config_unsafe_perm=true
RUN npm install --legacy-peer-deps --no-audit --no-fund || npm install --no-audit --no-fund

# Default client config points at localhost; rewrite to use same-origin + ws.
RUN sed -i \
      -e 's#"host": *"[^"]*"#"host": ""#' \
      -e 's#"port": *[0-9]*#"port": 8000#' \
      client/config/config_build.json client/config/config_local.json 2>/dev/null || true

# ---- runtime stage ---------------------------------------------------------

FROM node:14-alpine

RUN apk add --no-cache tini

COPY --from=build /opt/BrowserQuest /opt/BrowserQuest
WORKDIR /opt/BrowserQuest

# Copy our wrapper that runs both the game server and a static fileserver.
COPY start-bq.sh /usr/local/bin/start-bq.sh
RUN chmod +x /usr/local/bin/start-bq.sh \
 && npm install -g http-server@14

EXPOSE 8000 8001
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["/usr/local/bin/start-bq.sh"]
