# Candidate Notes

## Top Risks

Ordered by severity. Evidence for each is the offending snippet as found at the start of the session; fixes are described in **Changes Made**.

1. **[CRITICAL] Secrets shipped to the browser.** `app/nuxt.config.js` exposed `jwtSecret`, `redisUrl`, and `paymentToken` inside `runtimeConfig.public`, which Nuxt bundles into every client response.
   ```js
   paymentToken: process.env.PAYMENT_TOKEN || process.env.NUXT_PUBLIC_PAYMENT_TOKEN,
   jwtSecret: process.env.JWT_SECRET,
   redisUrl: process.env.REDIS_URL
   ```

2. **[CRITICAL] Secrets printed to stdout on every boot.** `app/server/utils/config.js` logged raw secret values on process start, which would land in container/CI logs.
   ```js
   console.log("Boot config", {
     databaseUrl: config.databaseUrl,
     redisUrl: config.redisUrl,
     paymentToken: config.paymentToken,
     jwtSecret: config.jwtSecret
   });
   ```

3. **[CRITICAL] Silent fallback to hardcoded secrets.** `app/server/utils/config.js` fell back to hardcoded dev credentials if the real env vars were missing, instead of failing startup. This means a misconfigured prod deploy would boot "successfully" while quietly running on fake secrets.
   ```js
   databaseUrl: process.env.DATABASE_URL || "postgres://bookstore:bookstore_password@localhost:5432/bookstore",
   jwtSecret: process.env.JWT_SECRET || "dev_super_secret_change_me",
   paymentToken: process.env.PAYMENT_TOKEN || "pk_test_fake_local_token",
   internalApiToken: process.env.INTERNAL_API_TOKEN || "fake_internal_token"
   ```

4. **[CRITICAL] Secret echoed in CI logs.** `.github/workflows/ci.yml` had a debug step that printed `PAYMENT_TOKEN` in plaintext to the Actions log (visible to anyone with read access to the repo/logs).
   ```yml
   - name: Print environment for debugging
     run: echo "Debug token is $PAYMENT_TOKEN"
   ```

5. **[HIGH] DB credentials hardcoded in `docker-compose.yml`.** Plaintext, committed to the repo.
   ```yml
   environment:
     POSTGRES_DB: bookstore
     POSTGRES_USER: bookstore
     POSTGRES_PASSWORD: bookstore_password
   ```

6. **[HIGH] Real-looking secrets committed in `.env.example`.** A template file is where developers copy from, but it shipped with actual working-looking values instead of placeholders, encouraging copy-paste-to-prod habits.
   ```
   JWT_SECRET=dev_super_secret_change_me
   PAYMENT_TOKEN=pk_test_fake_bookstore_token_123
   NUXT_PUBLIC_PAYMENT_TOKEN=pk_test_fake_public_token_456
   ```

7. **[CRITICAL, cloud] Postgres security group open to the entire internet.** `infra/terraform/main.tf` allowed inbound `5432` and all outbound traffic from/to `0.0.0.0/0`.
   ```hcl
   ingress {
     description = "temporary postgres access"
     from_port   = 5432
     to_port     = 5432
     protocol    = "tcp"
     cidr_blocks = ["0.0.0.0/0"]
   }
   egress {
     from_port   = 0
     to_port     = 0
     protocol    = "-1"
     cidr_blocks = ["0.0.0.0/0"]
   }
   ```

8. **[CRITICAL, cloud] IAM policy grants full account admin.** `aws_iam_policy.bookstore_deploy` allowed every action on every resource.
   ```hcl
   Statement = [{
     Effect   = "Allow"
     Action   = "*"
     Resource = "*"
   }]
   ```

9. **[MEDIUM] Dockerfile built a bloated, root-user, dev-mode image.** Single-stage build on `node:20`, no non-root user, `CMD npm run dev` used as the "production" entrypoint — larger attack surface and a ~1.87GB image where a few hundred MB was achievable.

## Changes Made In 5 Hours

### Security [addresses risks 1–6]
- Moved `jwtSecret`, `redisUrl`, `paymentToken` out of `runtimeConfig.public` in `nuxt.config.js`; `public` now only contains `apiBase`. Secrets stay server-side only.
- `server/utils/config.js` now logs booleans only (e.g. `jwtSecretSet: true`) to confirm a secret is present without leaking its value.
- `server/utils/config.js` no longer falls back to hardcoded secrets — the app now throws on boot if a required env var is missing, so a misconfigured deploy fails loudly instead of silently running on fake credentials.
- Removed the CI step that echoed `$PAYMENT_TOKEN` to the Actions log.
- Rewrote `.env.example` to use `${VAR}` placeholders instead of real-looking values (see **CI** and **.env.example** below).

### Docker / Dockerfile [addresses risk 9]
- Rewrote `docker/Dockerfile` as a proper multi-stage build on `node:20-alpine`:
  - `dependencies` → `npm ci`
  - `builder` → `npm run build`
  - `runner` → copies only `.output/`; final image for `web`; runs as non-root user `nuxt`; `CMD ["node", ".output/server/index.mjs"]`
  - `worker-runner` → separate final stage; copies `node_modules` + `server/`; runs as `nuxt`; `CMD ["node", "server/jobs/worker.js"]`
- Added `.dockerignore` (was missing) — excludes `node_modules`, `.nuxt`, `.output`, `.git`, `.env`, logs. Without it, a host-side `app/node_modules` could silently shadow the image's own `npm ci` install, causing `ERR_MODULE_NOT_FOUND` at runtime.
- Result — image size measured via `docker images`:

  | image | before | after |
  |---|---|---|
  | `worker` | 1.87GB | 342MB |

### docker-compose.yml [addresses risk 5]
- `web`/`worker` now build with explicit `target: runner` / `target: worker-runner`. Previously no `target` was set, so both services silently built whichever stage happened to be *last* in the Dockerfile — a real bug where the worker container could run the web's server or vice versa.
- Removed `command: npm run dev` / `command: npm run worker` overrides, which silently overrode the Dockerfile `CMD` and pointed at `npm` scripts that don't exist in the production image (no `package.json` in the `runner` stage).
- Replaced hardcoded `POSTGRES_*` values with env vars sourced from `.env`.
- Added `restart: unless-stopped` on all services.
- Added `deploy.resources.limits/reservations` (cpu/memory) on all services, sized from measured baseline usage:

  Before limits:
  ```
  NAME                                 CPU %     MEM USAGE / LIMIT
  devops-takehome-bookstore-web-1      0.00%     10.56MiB / 15.33GiB
  devops-takehome-bookstore-worker-1   0.09%     16.21MiB / 15.33GiB
  devops-takehome-bookstore-db-1       0.02%     27.31MiB / 15.33GiB
  devops-takehome-bookstore-redis-1    0.40%     15.09MiB / 15.33GiB
  ```
  After limits (web/worker capped at 512MiB, db/redis at 1GiB):
  ```
  NAME                                 CPU %     MEM USAGE / LIMIT
  devops-takehome-bookstore-web-1      0.00%     10.55MiB / 512MiB
  devops-takehome-bookstore-worker-1   0.04%     12.37MiB / 512MiB
  devops-takehome-bookstore-db-1       0.02%     17.68MiB / 1GiB
  devops-takehome-bookstore-redis-1    0.36%     3.918MiB / 1GiB
  ```
- Added `healthcheck` blocks for `web` (`wget /api/health`), `db` (`pg_isready`), `redis` (`redis-cli ping`). `worker` still has none — see **Skipped Scope**.
- Changed `depends_on` from plain service lists to `condition: service_healthy` for `db`/`redis` on both `web` and `worker`, so the app doesn't start against a Postgres/Redis that's "started" but not yet accepting connections.
- Added a `db-backup` service (`prodrigestivill/postgres-backup-local`) that runs a daily Postgres dump, wired to the same `${POSTGRES_*}` vars, `depends_on: db: condition: service_healthy`, bind-mounted to `./backups` on the host (chosen over a named volume for direct access to dump files without `docker cp`). `./backups` is covered by `.gitignore`.

### Makefile (new file)
Single source of truth for commands, so local dev and CI call the exact same thing instead of duplicating shell snippets in `ci.yml`: `install`, `dev`, `build`, `start`, `worker`, `migrate`, `seed`, `test`, `compose-up`, `compose-down`, `compose-build`, `build-runner`, `build-worker`, `docker-clean`, `clean-artifacts`, `clean`.

Caught and fixed a real bug along the way: an earlier `ci:` target ran `npm run ci` (no such script exists — the intent was `npm ci`, the install command). Renamed to `install:`; also removed a redundant `working-directory: app` in `ci.yml` that combined with the Makefile's own `cd app` to produce a non-existent `app/app` path.

### CI (`.github/workflows/ci.yml`)
- Added `permissions: contents: read` (least privilege for `GITHUB_TOKEN`).
- Added `concurrency: group: ci-${{ github.ref }}, cancel-in-progress: true` to cancel superseded runs on the same branch/PR.
- All steps now call `make <target>` instead of inlining `npm`/`docker` commands.
- Added a step to generate `.env` from `.env.example` via `envsubst` (`gettext-base` explicitly installed on the runner). Job-level `env:` expanded to cover every variable referenced in `.env.example`, pulled from repo `vars.*`/`secrets.*`.
- Both `docker build --target runner` and `--target worker-runner` now run and get tagged with `${{ github.sha }}` — previously only one untargeted build ran, which (due to the missing `--target` bug above) never validated the second stage at all.
- Readiness check before tests uses `iFaxity/wait-on-action@v1` polling `/api/health`.

### .env.example
- Rewritten to use `${VAR}` shell-style placeholders, rendered into a real `.env` via `envsubst` in CI; locally, the developer creates their own `.env`.
- Fixed a real bug found along the way: `DATABASE_URL` was set to just `${POSTGRES_DB}` (would literally resolve to the DB name, not a connection string) — corrected to a full `postgres://user:pass@host:port/db` string.

### Dependencies
- Pinned exact versions for core dependencies (`nuxt`, `vue`, `vue-router`, `pg`, `ioredis`) instead of ranges.
- Committed `app/package-lock.json`, which was previously gitignored — without it, `npm ci` in CI/Docker builds could resolve different transitive versions between runs.

### Terraform (`infra/terraform/`) [addresses risks 7–8]
- Split the original single `main.tf` into `providers.tf`, `variables.tf`, `datasources.tf`, `main.tf` for readability.
- `aws_security_group.bookstore_db`:
  - `ingress` CIDR changed from `0.0.0.0/0` to `var.allowed_db_cidr_blocks` — a required variable with no default, so `terraform plan` fails loudly if it isn't explicitly set.
  - `egress` CIDR changed from `0.0.0.0/0` to `[data.aws_vpc.selected.cidr_block]`, restricting DB egress to its own VPC.
  - Added `vpc_id = var.vpc_id` (the original resource had no VPC association, meaning it would land in the account's default VPC).
- `aws_iam_policy.bookstore_deploy`: replaced `Action: "*", Resource: "*"` with a scoped policy covering only the ECR push actions and a narrow set of ECS deploy actions actually needed.
- Added `.gitignore` entries for `.terraform/`, `*.tfstate*`, `*.tfvars` (except `*.tfvars.example`), `.terraform.lock.hcl` — none of this existed before, so Terraform state (which can contain sensitive attributes) had no protection against being committed.

## Skipped Scope

Time-boxed to 5 hours; the subset below was found but deliberately not fixed, with the reasoning for each.

### Product-level (out of scope — this is a DevOps/SRE exercise, not application refactoring)
- **Client dictates order price.** `price_cents` is built client-side in `localStorage` (`index.vue`) and sent to `POST /api/orders` unchecked. `orders.post.js` stores `items` as-is with no cross-check against `books.price_cents` — anyone can tamper with the price via DevTools, including setting it to 0.
- **`stock` is purely decorative.** `books.stock` exists in the DB and is shown on the frontend, but no code path ever decrements it — a book with `stock: 1` can be bought unlimited times.
- **No authorization on API endpoints.** `/api/orders`, `/api/cart` are fully open, `cors: true` is set globally on `/api/**` — any external site can create orders under any email, unauthenticated.
- **`JWT_SECRET` exists but is never used.** A secret clearly intended for auth is configured, but no route verifies a token with it — false sense of protection.
- **No idempotency in worker order processing.** Reprocessing the same `order_id` just re-runs `UPDATE orders SET status = 'confirmed'`. Harmless today; would cause duplicates once side effects (emails, stock decrement) are added.
- **Order loss on repeated worker failure.** Each job has a simulated 15% failure chance; two failures in a row crash the worker (`process.exit(1)`) *after* the order was already popped off the Redis queue (`rpop`) — that order is lost permanently, stuck at `status: created`, with no alert.
- **Email is not validated.** `orders.post.js` accepts any string (`body.email || "reader@example.com"`), no format check.
- **Cart is not persisted server-side.** Lives only in client `localStorage`, not tied to a user or session.

### DevOps/infra-level (in scope, but cut for time)
- **No worker healthcheck.** `web`/`db`/`redis` have Docker healthchecks; `worker` doesn't (it's not an HTTP service). A Redis-heartbeat-key-with-TTL approach was designed but not implemented — a crashed worker currently goes unnoticed except via `docker compose ps`.
- **CORS still fully open** (`cors: true` globally on `/api/**` in `nuxt.config.js`) — tied to the "no auth" product gap above, so restricting it meaningfully needs an auth story first.
- **No observability stack** (Prometheus/Grafana/Loki). Postgres/Redis exporters plus `prom-client` business metrics (`orders_created_total` vs `orders_confirmed_total`) were identified as the highest-value addition, since they'd directly surface the worker-crash/order-loss issue above — full stack setup is a multi-hour effort on its own.
- **No alerting.** Even with healthchecks in place, nothing notifies anyone (Slack/PagerDuty) when a container goes `unhealthy`.
- **No image vulnerability scanning in CI** (Trivy was the intended tool) before an image tagged `${{ github.sha }}` is considered "good."
- **`logger.js` still emits unstructured string logs** (`` `${timestamp} ${message} ${JSON.stringify(data)}` ``) instead of JSON, which would make future log aggregation (Loki, CloudWatch Logs Insights) harder to query than necessary.
- **No `timeout-minutes` on the CI job** — a hang in the readiness-wait step would run for the platform default timeout instead of failing fast.
- Full observability stack, full cloud deployment, and a fully wired CI/CD (push-to-registry, deploy) were all explicitly deprioritized given the 5-hour cap and no provisioned cloud infra/registry to target — see **Next 30/60/90 Plan**.

## How To Run And Test

Local run, full stack:
```bash
cp .env.example .env      # fill in real values for local use — see app/server/utils/config.js for the required vars
make install
make compose-up           # docker compose up -d --build
docker compose ps          # confirm web/db/redis report healthy
curl -sf http://localhost:3000/api/health
make test                 # node --test tests/*.test.js
make compose-down         # docker compose down -v --remove-orphans
```

Local run, web only (no Docker):
```bash
make install
make build
make start
```

Build images individually and inspect size/target:
```bash
make build-worker   # docker build --target worker-runner
make build-runner   # docker build --target runner
docker images | grep bookstore
```

Sanity checks worth re-running after any change to secrets/config handling:
```bash
grep -n "public:" -A5 app/nuxt.config.js   # confirm no secret keys under runtimeConfig.public
grep -n "console.log" app/server/utils/config.js  # confirm only booleans are logged, never raw values
```

## Rollback / Cleanup Notes

- **Application rollback.** Docker images are tagged by `${{ github.sha }}` in CI, so rollback is: redeploy the previous known-good tag rather than rebuilding from a reverted commit. Locally/in a PR, `git revert` is the standard path since no destructive history rewrite is needed.
- **Local teardown, non-destructive.** `make compose-down` stops containers and removes the `-v` (named) volumes created by compose — this **does drop the Postgres data volume**, so don't run it if you need to keep local data between sessions. Use plain `docker compose stop` instead if you just want to pause services.
- **Full local reset.** `make docker-clean` tears down containers/volumes, removes local `bookstore-*` images, and prunes dangling images/build cache — does not touch `node_modules` or `.env`. `make clean` additionally runs `clean-artifacts` (wipes `app/node_modules`, `app/.nuxt`, `app/.output`, and `.env`) for a fully clean slate.
- **Database backup/restore.** The `db-backup` service dumps to `./backups` (host-mounted, gitignored) on a daily schedule. **Not yet verified end-to-end** — before relying on this for a real rollback, manually confirm a dump file is produced and that it restores cleanly (`psql < dump.sql` against a scratch DB) before trusting it in an incident.
- **Secret rotation.** The hardcoded dev secrets that existed before this session (`dev_super_secret_change_me`, `pk_test_fake_local_token`, the DB password) should be treated as burned even though they were only ever used locally — rotate all of `JWT_SECRET`, `PAYMENT_TOKEN`, `INTERNAL_API_TOKEN`, `POSTGRES_PASSWORD` before any real deployment, since they're visible in this repo's git history.
- **Terraform.** No `terraform apply` was run against real infra this session (Docker Compose only, per the take-home's constraints) — there is no live cloud state to roll back. If applied later, standard `terraform plan`/state-file review before `terraform destroy` applies; nothing bookstore-specific beyond that yet.
- **CI.** If the new `make`-based CI steps break a run, the previous inline-command workflow is recoverable from git history (`.github/workflows/ci.yml` before this branch) — no external state to clean up, GitHub Actions runs are already isolated/ephemeral per job.

## Next 30 / 60 / 90 Plan

### 30 days
1. Align with the product/dev team on the product-level issues found in **Skipped Scope**:
   - Improve test coverage and quality.
   - Fix the already-noticed correctness issues (price tampering, stock enforcement, idempotency, order loss).
   - Evaluate RabbitMQ vs Redis for the queue now that order-loss-on-crash is a known failure mode.
   - Evaluate bumping the Node version.
2. Stand up real AWS infrastructure:
   - ECS cluster for `web` and `worker` services, each with its own security group and IAM task role.
   - Load balancer / reverse proxy (e.g. Envoy) in front of `web`.
   - ECR for image storage.
   - AWS RDS (Postgres) as the managed database, with automated backups every 7 days.
   - Evaluate SQS in place of self-managed Redis for the queue — Redis-as-ElastiCache still needs infra coordination, and SQS removes an operational dependency.
   - Move all infrastructure under Terraform 
3. Harden CI/CD:
   - Add image security scanning and linting.
   - Build out full test stages (unit/smoke/integration), coordinated with dev/QA.
   - Push images to the new ECR registry.
   - Add a deploy step that forces an ECS service deployment.
   - Add post-deploy verification (synthetic tests, health checks).
   - Decide on a deployment strategy (blue-green, canary, or rolling).
   - Build an emergency-rollback pipeline.

### 60 days
1. Stand up an observability stack:
   - A TSDB (VictoriaMetrics or Prometheus — final choice depends on whether the topology favors push or pull).
   - Grafana for dashboards/visualization, Loki for logs.
   - Define SLOs for the project.
   - Alerting via PagerDuty/Slack.
   - Log retention policy.
   - Synthetic checks that mirror real user flows (browse → cart → checkout).
2. Define a disaster-recovery strategy (RTO/RPO targets, tested restore procedure for the RDS backups above).
3. Automate infra/config review using AI-assisted tooling (Claude Code, Codex, etc.) as a standing CI check.
4. Set up ProxySQL (or equivalent) for connection pooling/proxying to the database from inside the ECS cluster.
5. Run load tests, collect metrics, and decide on scaling strategy (horizontal ECS task scaling, RDS read replicas, etc.).

### 90 days
1. Set up an MCP-connected agent against the observability stack to assist with incident triage and root-cause analysis.
2. Automate infra/config review using AI-assisted tooling (Claude Code, Codex, etc.) as a standing CI check.
3. Set up ProxySQL (or equivalent) for connection pooling/proxying to the database from inside the ECS cluster.
4. Run load tests, collect metrics, and decide on scaling strategy (horizontal ECS task scaling, RDS read replicas, etc.).
