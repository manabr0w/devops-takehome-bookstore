FROM node:20-alpine as dependencies

WORKDIR /app
COPY app/package*.json ./
RUN npm ci

FROM node:20-alpine as builder

WORKDIR /app

COPY --from=dependencies /app/node_modules ./node_modules
COPY  /app .

RUN npm run build

FROM node:20-alpine AS runner

WORKDIR /app
ENV NODE_ENV=production

RUN addgroup --system --gid 1001 nuxt
RUN adduser --system --uid 1001 nuxt

COPY --from=builder --chown=nuxt:nuxt /app/.output ./.output
USER nuxt

EXPOSE 3000

CMD ["node", ".output/server/index.mjs"]

FROM node:20-alpine AS worker-runner

WORKDIR /app

ENV NODE_ENV=production

RUN addgroup --system --gid 1001 nuxt \
  && adduser --system --uid 1001 nuxt

COPY --from=dependencies /app/node_modules ./node_modules
COPY --chown=nuxt:nuxt app/package*.json ./
COPY --chown=nuxt:nuxt app/server ./server

USER nuxt

CMD ["node", "server/jobs/worker.js"]
