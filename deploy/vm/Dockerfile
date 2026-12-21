# tinker-api for a VM that builds its own image straight from a git checkout (the AWS install, 2026-12-18).
# Unlike server/Dockerfile (Cloud Run), nothing has to be built beforehand: the browser game (/play/) is
# exported here, with Godot's own web templates. The Android download (/download/) is left out: the app
# comes from Google Play. Build context is the REPO ROOT:
#   docker compose -f deploy/vm/docker-compose.yml build
ARG GODOT_VERSION=4.5.1-stable

FROM node:22-bookworm-slim AS godot
ARG GODOT_VERSION
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl unzip libfontconfig1 \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL -o /tmp/godot.zip "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_linux.x86_64.zip" \
 && unzip -q /tmp/godot.zip -d /tmp/g && mv /tmp/g/Godot_v${GODOT_VERSION}_linux.x86_64 /usr/local/bin/godot \
 && chmod +x /usr/local/bin/godot && rm -rf /tmp/godot.zip /tmp/g

FROM godot AS web
ARG GODOT_VERSION
# Only the two web templates are kept from the (large) templates archive.
RUN V=$(echo "$GODOT_VERSION" | tr '-' '.') && D=/root/.local/share/godot/export_templates/$V && mkdir -p $D \
 && curl -fsSL -o /tmp/t.tpz "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_export_templates.tpz" \
 && unzip -j -q /tmp/t.tpz templates/web_nothreads_release.zip templates/web_nothreads_debug.zip templates/version.txt -d $D \
 && rm -f /tmp/t.tpz
WORKDIR /src
COPY game/ /src/game/
RUN rm -f /src/game/levels
COPY levels/ /src/game/levels/
RUN godot --headless --path /src/game --import >/dev/null 2>&1 || true
RUN mkdir -p /out/web && godot --headless --path /src/game --export-release Web /out/web/index.html >/tmp/export.log 2>&1 || true; \
    test -s /out/web/index.wasm && test -s /out/web/index.pck || (tail -40 /tmp/export.log; exit 1)
# Smaller downloads (Bassel, Dec 21 2026: "make loading faster"): the big files are compressed once here,
# at the strongest settings, instead of on every request. The server sends index.wasm.br (or .gz) to
# browsers that accept it; the 38 MB engine goes down to about 6.4 MB with brotli.
RUN node -e 'const z=require("zlib"),fs=require("fs"),C=z.constants; for (const f of ["index.wasm","index.pck","index.js"]) { const p="/out/web/"+f, b=fs.readFileSync(p); fs.writeFileSync(p+".br", z.brotliCompressSync(b,{params:{[C.BROTLI_PARAM_QUALITY]:11,[C.BROTLI_PARAM_LGWIN]:24,[C.BROTLI_PARAM_SIZE_HINT]:b.length}})); fs.writeFileSync(p+".gz", z.gzipSync(b,{level:9})); console.log(f, b.length, fs.statSync(p+".br").size, fs.statSync(p+".gz").size); }'

FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libfontconfig1 && rm -rf /var/lib/apt/lists/*
COPY --from=godot /usr/local/bin/godot /usr/local/bin/godot
WORKDIR /app
COPY game/ /app/game/
RUN rm -f /app/game/levels
COPY levels/ /app/game/levels/
RUN HOME=/tmp godot --headless --path /app/game --import >/dev/null 2>&1 || true \
 && test -f /app/game/.godot/global_script_class_cache.cfg && chown -R node:node /app/game
COPY server/package.json server/package-lock.json /app/server/
RUN cd /app/server && npm ci --omit=dev
COPY server/src/ /app/server/src/
COPY server/static/ /app/server/static/
COPY server/scripts/ /app/server/scripts/
COPY --from=web /out/web/ /app/web/
RUN mkdir -p /data && chown node:node /data
ENV NODE_ENV=production GAME_DIR=/app/game GODOT_BIN=/usr/local/bin/godot HOME=/tmp WEB_DIR=/app/web \
    DB_PATH=/data/tinker.db SCHEDULE_JOBS=1 PUSH_ENABLED=false
USER node
WORKDIR /app/server
CMD ["node", "src/index.js"]
