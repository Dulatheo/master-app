# Production image for the API, the migrations and the send-SMS hook.
# Build context: the folder that holds backend/, web/ and deploy/ (see deploy/compose.yaml).
FROM node:22-bookworm-slim AS build
WORKDIR /app/backend
COPY backend/package.json backend/package-lock.json ./
RUN npm ci --include=dev --no-audit --no-fund
COPY backend/tsconfig.json ./
COPY backend/src ./src
COPY backend/test ./test
RUN npm run build && npm prune --omit=dev

FROM node:22-bookworm-slim
ENV NODE_ENV=production
WORKDIR /app/backend
COPY --from=build /app/backend/node_modules ./node_modules
COPY --from=build /app/backend/dist ./dist
COPY backend/package.json ./
COPY backend/migrations ./migrations
COPY backend/scripts/migrate.mjs ./scripts/migrate.mjs
# App update prompts are managed from the server: docker compose exec -T api node scripts/app-updates.mjs ...
COPY backend/scripts/app-updates.mjs ./scripts/app-updates.mjs
# The API serves the booking page from ../../../web relative to dist/src.
COPY web /app/web
# The WhatsApp answers to clients are read from ../../../localization/strings.json.
COPY localization/strings.json /app/localization/strings.json
USER node
EXPOSE 3000
CMD ["node", "dist/src/main.js"]
