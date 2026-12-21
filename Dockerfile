FROM node:22-alpine AS styles

WORKDIR /styles
COPY package.json package-lock.json ./
RUN npm ci
COPY scripts/build-css.mjs ./scripts/
COPY pages/styles/ ./pages/styles/
COPY pages/assets/js/home.js ./pages/assets/js/
COPY pages/*.html ./pages/
RUN npm run css:build

FROM alpine:3.22 AS builder

ENV V_COMMIT=172b0512ed7728d31df573c582aae08e092c1994 \
    VC_COMMIT=d49f0ca903a494d4251e23d8fc8912b7a7e22bf7 \
    VEEMARKER_COMMIT=0679eaebd1651eee82a22df00342f84c1c2df2ed \
    DOTENV_COMMIT=623e0dc5f14c76fb850adfc587928e7d9f86421c \
    V_STRIPE_COMMIT=50a25a69352c3d64335d3a1c3835c567e69190cb \
    VMODULES=/root/.vmodules

RUN apk add --no-cache \
    build-base \
    ca-certificates \
    gc-dev \
    git \
    openssl-dev \
    pax-utils \
    pkgconf \
    postgresql-dev \
    sqlite-dev

# Busca somente o commit pinado de vlang/v e vlang/vc: um clone completo de vlang/vc
# baixa ~1,8 GB de historico e era o maior custo desta layer (~4,5 min).
RUN git init -q /opt/v \
    && git -C /opt/v remote add origin https://github.com/vlang/v.git \
    && git -C /opt/v fetch --depth 1 --quiet origin "${V_COMMIT}" \
    && git -C /opt/v checkout --detach --quiet FETCH_HEAD \
    && git init -q /opt/v/vc \
    && git -C /opt/v/vc remote add origin https://github.com/vlang/vc.git \
    && git -C /opt/v/vc fetch --depth 1 --quiet origin "${VC_COMMIT}" \
    && git -C /opt/v/vc checkout --detach --quiet FETCH_HEAD \
    && make -C /opt/v fresh_tcc \
    && make -C /opt/v local=1 \
    && test "$(git -C /opt/v rev-parse HEAD)" = "${V_COMMIT}" \
    && test "$(git -C /opt/v/vc rev-parse HEAD)" = "${VC_COMMIT}" \
    && /opt/v/v version | grep -F 'V 0.5.3'

RUN mkdir -p /root/.vmodules/ddiidev /root/.vmodules/ken0x0a \
    && git clone https://github.com/ddiidev/veemarker.git /root/.vmodules/ddiidev/veemarker \
    && git -C /root/.vmodules/ddiidev/veemarker checkout --detach "${VEEMARKER_COMMIT}" \
    && git clone https://github.com/Ddiidev/v-dotenv.git /root/.vmodules/ken0x0a/dotenv \
    && git -C /root/.vmodules/ken0x0a/dotenv checkout --detach "${DOTENV_COMMIT}" \
    && git clone https://github.com/ddiidev/v-stripe.git /root/.vmodules/v_stripe \
    && git -C /root/.vmodules/v_stripe checkout --detach "${V_STRIPE_COMMIT}" \
    && test "$(git -C /root/.vmodules/ddiidev/veemarker rev-parse HEAD)" = "${VEEMARKER_COMMIT}" \
    && test "$(git -C /root/.vmodules/ken0x0a/dotenv rev-parse HEAD)" = "${DOTENV_COMMIT}" \
    && test "$(git -C /root/.vmodules/v_stripe rev-parse HEAD)" = "${V_STRIPE_COMMIT}"

WORKDIR /src
COPY . .
COPY --from=styles /styles/pages/assets/css ./pages/assets/css

RUN /opt/v/v \
    -cc gcc \
    -ldflags "-Wl,--gc-sections -ffunction-sections -fdata-sections" \
    -gc boehm_incr_opt \
    -d using_sqlite \
    -d use_openssl \
    -d new_veb \
    -prod \
    . \
    -o TabuaMareAPI \
    && sha256sum taubinha.sqlite | awk '{ print $1 }' > taubinha.sqlite.sha256 \
    && scanelf --needed --nobanner TabuaMareAPI \
    && ldd TabuaMareAPI | tee /tmp/ldd.txt \
    && ! grep -Fq 'not found' /tmp/ldd.txt

FROM alpine:3.22 AS runtime

LABEL org.opencontainers.image.source="https://github.com/ddiidev/tabua_mare_api"

RUN apk add --no-cache \
    ca-certificates \
    curl \
    gc \
    libcrypto3 \
    libgcc \
    libpq \
    libssl3 \
    sqlite \
    sqlite-libs \
    su-exec \
    tini \
    tzdata \
    && addgroup -S -g 10001 app \
    && adduser -S -D -H -u 10001 -G app app \
    && mkdir -p /app/data /app/seed \
    && chown app:app /app/data \
    && chmod 0750 /app/data \
    && chmod 0555 /app/seed

WORKDIR /app

COPY --from=builder /src/TabuaMareAPI /app/TabuaMareAPI
COPY --from=builder /src/pages /app/pages
COPY --from=builder /src/taubinha.sqlite /app/seed/taubinha.sqlite
COPY --from=builder /src/taubinha.sqlite.sha256 /app/seed/taubinha.sqlite.sha256
COPY dockerfiles/entrypoint-alpine.sh /usr/local/bin/entrypoint-alpine.sh

RUN chmod 0755 /app/TabuaMareAPI /usr/local/bin/entrypoint-alpine.sh \
    && chown -R root:root /app/seed \
    && chmod -R a=rX /app/pages /app/seed

ENV PORT=3330 \
    DB_SQLITE_PATH=/app/data/taubinha.sqlite \
    URL_ENV=https://tabuamare.api.br \
    TZ=America/Sao_Paulo

VOLUME ["/app/data"]

EXPOSE 3330

HEALTHCHECK --interval=10s --timeout=3s --start-period=30s --retries=3 \
    CMD curl -fsS -o /dev/null http://127.0.0.1:${PORT}/health/ready || exit 1

ENTRYPOINT ["/sbin/tini", "--", "/usr/local/bin/entrypoint-alpine.sh"]
