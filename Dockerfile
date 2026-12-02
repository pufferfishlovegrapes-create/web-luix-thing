# SPDX-License-Identifier: MIT
# Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
FROM node:24-bookworm-slim AS build
WORKDIR /app
RUN corepack enable

COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY web/package.json web/package.json
COPY wisp-server/package.json wisp-server/package.json
RUN pnpm install --frozen-lockfile --ignore-scripts

COPY . .
RUN pnpm --filter unkernel-wisp-server deploy --prod --ignore-scripts --legacy /tmp/wisp-runtime
ARG KW_KERNEL_RELEASE
# Use the matching released assets as local inputs so Nitro serves them itself.
RUN node docker/download-release.mjs /tmp/unkernel-release-assets "${KW_KERNEL_RELEASE}" \
	&& KW_KERNEL=/tmp/unkernel-release-assets/unkernel.wasm \
		KW_DISTROS=/tmp/unkernel-release-assets \
		KW_GL="$(if test -f /tmp/unkernel-release-assets/virgl.mjs; then printf /tmp/unkernel-release-assets; fi)" \
		KW_VK="$(if test -f /tmp/unkernel-release-assets/kwvk-naga.wasm; then printf /tmp/unkernel-release-assets; fi)" \
		KW_WISP=/wisp/ \
		pnpm --filter unkernel-web build

FROM caddy:2-alpine AS caddy

FROM node:24-alpine
WORKDIR /app
ENV NODE_ENV=production \
	NITRO_HOST=127.0.0.1 \
	NITRO_PORT=3000 \
	WISP_HOST=127.0.0.1 \
	WISP_PORT=3001

RUN apk add --no-cache bash ca-certificates

COPY --from=caddy /usr/bin/caddy /usr/bin/caddy
COPY --from=build /app/web/.output /app/web/.output
COPY --from=build /tmp/wisp-runtime /app/wisp-server
COPY proxy/Caddyfile /app/proxy/Caddyfile
COPY start.sh /app/start.sh

EXPOSE 80 443 443/udp
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
	CMD ["node", "-e", "fetch('http://127.0.0.1:3000/').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
ENTRYPOINT ["/app/start.sh"]
