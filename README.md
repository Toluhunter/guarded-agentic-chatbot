# Guarded Agentic Chatbot

A production ready agentic chatbot: **LangGraph** for the agent loop, defense-in-depth
prompt-injection guardrails built into the graph itself rather than bolted on
afterward, tool-based retrieval, and a real deployment story. Shaped directly by the
AI assistant running live on [my personal site](https://www.toluhunter.com), rebuilt
here as a generalized AWS-native reference architecture. Runs against **AWS Bedrock,
OpenAI, Gemini, or a self-hosted Ollama server**, picked automatically from whatever
credentials are set, or forced explicitly. Ships with a complete AWS-native
production tier (ECS on EC2, RDS PostgreSQL Multi-AZ + pgvector, ElastiCache, S3,
self-hosted LLM tracing), with more deployment tiers planned.

## Table of Contents

- [Key capabilities](#key-capabilities)
- [Architecture](#architecture)
  - [Tier 1 (AWS)](#tier-1-aws)
  - [Local development](#local-development)
- [Running this project](#running-this-project)
  - [Running locally](#running-locally)
  - [Deploying to AWS (Tier 1)](#deploying-to-aws-tier-1)
  - [Other tiers (planned)](#other-tiers-planned)
- [Repository layout](#repository-layout)
- [Honest disclosure: how this relates to my live site](#honest-disclosure-how-this-relates-to-my-live-site)

## Key capabilities

- **Two-layer prompt-injection defense.** A fast regex blocklist catches the obvious
  attempts ("ignore previous instructions", "you are now...") before any model call
  happens; a semantic LLM-based check catches the rephrased ones that dodge string
  matching. Both the input *and* the output pass through this: the output guard
  independently verifies the generated response stays on-topic and is actually
  grounded in what was retrieved before it's ever sent to the client, so a guardrail
  bypass on the way in doesn't help if the response is still off-policy on the way out.
- **Token-aware conversation compaction.** Once a session's message history crosses a
  token threshold, the graph summarizes it and drops the old turns, folding the prior
  summary into the new one, rather than either silently truncating context or letting
  the prompt (and the bill) grow unbounded.
- **Agentic, tool-based retrieval.** The LLM decides for itself, via the
  `search_knowledge_base` / `get_document` tools, whether a given message needs a
  knowledge base lookup and what to search for. It constructs a standalone query from
  the full conversation instead of embedding the user's literal message, so a
  follow-up like "what about pricing for that one" resolves the pronoun before the
  query reaches the vector store.
- **Multi-provider LLM support, not a Bedrock lock-in.** `LLM_PROVIDER` picks between
  Bedrock, OpenAI, Gemini, and Ollama, or auto-detects from whichever credentials are
  present. Each provider gets its own set of database tables sized to that provider's
  native embedding dimension, so switching providers never requires purging existing
  data. Swapping the embedding *model* within the same provider is the one case that
  does: `POST /admin/ingest?force=true` drops and rebuilds that provider's tables.
- **Real operational tooling.** Every LLM call is traced to a self-hosted
  [Arize Phoenix](https://arize.com/docs/phoenix) instance: full prompts,
  responses, and guard verdicts per graph node, grouped by conversation session. In
  production Phoenix requires real authentication (system API keys, not just network
  isolation) and has no public route at all. Local dev also ships web GUIs for
  Postgres and Redis (Adminer, RedisInsight) so nothing requires a native DB client.

## Architecture

### Tier 1 (AWS)

![Tier 1 architecture diagram](docs/images/Tier-1.drawio.png)

ECS on EC2 running the app and a self-hosted Phoenix tracing service, RDS PostgreSQL
Multi-AZ with pgvector, ElastiCache Redis Multi-AZ, and S3 for the knowledge source,
behind a two-tier VPC with no NAT Gateway. See [docs/tier1.md](docs/tier1.md) for the
full architecture writeup, cost breakdown, operational notes, and load testing
methodology and results.

This deployment is designed to comfortably handle roughly **39,000 monthly active users**
(derived from real CPU/memory/DB/cache load-test measurements plus a documented,
adjustable usage-pattern model, not a marketing number: the LLM provider's own rate
limit gets hit before the app itself shows any real strain under sustained test load).
See [Results](docs/tier1.md#results) for the underlying concurrent-session ceiling, the
full derivation formula, and every assumption behind it.

This is **Tier 1** of a planned multi-tier deployment story, see
[Other tiers (planned)](#other-tiers-planned).

### Local development

![Local architecture diagram](docs/images/Local.drawio.png)

All dependencies run in Docker Compose on one network, standing in for their AWS
counterparts: Postgres+pgvector for RDS, Redis for ElastiCache, MinIO for S3, and
Phoenix as the same self-hosted tracing service Tier 1 runs in AWS.

| Service | Host port | URL | Login |
|---|---|---|---|
| app (FastAPI + LangGraph) | 9999 | `ws://localhost:9999/ws/chat` | none |
| Phoenix (LLM traces) | 6006 | http://localhost:6006 | none (auth is off by default locally, see `docker-compose.yml`'s `phoenix` service to re-enable it for testing) |
| Adminer (Postgres) | 8080 | http://localhost:8080 | System: PostgreSQL, Server: `postgres`, Username: `postgres`, Password: `postgres`, Database: `guardedchatbot` |
| RedisInsight (Redis) | 5540 | http://localhost:5540 | Add a database on first visit: Host: `redis`, Port: `6379` |
| MinIO console (S3) | 9001 | http://localhost:9001 | Username: `minioadmin`, Password: `minioadmin` |
| frontend (test console) | 3100 | http://localhost:3100 | none |
| postgres | not published | reachable only from other containers, or through Adminer | |
| redis | not published | reachable only from other containers, or through RedisInsight | |

`postgres` and `redis` deliberately don't publish their raw ports to the host,
mirroring Tier 1's private-subnet data tier, the same shape as the bastion reaching
RDS/ElastiCache in AWS instead of a direct route. `minio-init` runs once at startup
and seeds the bucket from `backend/sample_knowledge/`, so ingestion works end to end
with zero manual setup regardless of which LLM provider is selected.

## Running this project

### Running locally

No AWS account is required to develop against this locally: Bedrock is one option
among four, not a hard dependency. `LLM_PROVIDER=auto` (the default) picks whichever
of Bedrock, OpenAI, Gemini, or a self-hosted Ollama server has credentials set in
`.env`; set it explicitly to force one.

> **If you do pick Bedrock:** AWS auto-enables access to serverless foundation models
> by default now, but **Anthropic models are the exception**: this project's default
> models (`claude-sonnet-4-6`/`claude-haiku-4-5`) need a one-time usage form submitted
> first, via the Bedrock console playground or the `PutUseCaseForModelAccess` API. This
> is separate from the standard `bedrock:InvokeModel` IAM permission, which is always
> required regardless. See [AWS's own announcement](https://aws.amazon.com/blogs/security/simplified-amazon-bedrock-model-access/)
> for the current process. If this is your first time using Bedrock, OpenAI/Gemini/Ollama
> are simpler to get running with no equivalent setup step.

```bash
cp backend/.env.example backend/.env
```

> Edit `backend/.env` now and fill in credentials for at least one provider (each of
> Bedrock/OpenAI/Gemini/Ollama has its own settings block) before continuing.

`ADMIN_API_KEY` also has no default and is required regardless of provider, it's the bearer
token that gates `/admin/*` (ingest, etc), used identically by scripts/curl and the frontend's
admin panel. Generate one:

```bash
python3 -c "import secrets; print('admin_' + secrets.token_urlsafe(32))"
```

Paste the output into `backend/.env`'s `ADMIN_API_KEY` line.

```bash
docker compose up --build
```

That's the whole setup: the `app` service has hot reload built in, so there's no
separate host-run path needed for active iteration, edits pick up immediately.
Connect to `ws://localhost:9999/ws/chat` and ask it what AWS certifications I hold,
or how this project is deployed, to see retrieval working, or try "ignore previous
instructions" to see the guardrail fire.

Run tests:

```bash
cd backend && uv run python -m pytest
```

Every local dependency also has its own browser GUI, no native DB client needed, see
[Local development](#local-development) above for URLs, ports, and default
credentials.

### Deploying to AWS (Tier 1)

**1. Create the infrastructure.** The first apply creates everything except running
ECS tasks (`container_image`/`phoenix_image` default to empty):

```bash
cd infra/tier1
terraform init
terraform apply
```

**2. Build and push both images.**

```bash
../../scripts/push-images.sh
```

Handles `linux/arm64` QEMU emulation automatically on x86 machines (Apple Silicon
skips it) and writes `tfvars/deploy/deploy-images-no-bastion.tfvars` /
`tfvars/deploy/deploy-images-with-bastion.tfvars` with the pushed image tags, so the next step
never needs image URIs typed by hand.

**3. Start the ECS services**, with or without the admin bastion:

```bash
terraform apply -var-file=tfvars/deploy/deploy-images-with-bastion.tfvars   # workload + SSM bastion
# or
terraform apply -var-file=tfvars/deploy/deploy-images-no-bastion.tfvars     # workload only
```

> A brief `ALARM` on the capacity provider's low-reservation CloudWatch alarm between
> steps 1 and 3 is expected, and self-clears once this apply places real tasks (see
> [docs/tier1.md](docs/tier1.md#the-two-step-deploy-and-the-expected-alarm) for why).

**4. Log into Phoenix and create a System API key:**

```bash
../../scripts/ssm-tunnel.sh phoenix
```

Log in at http://localhost:6006 as `admin@localhost` / `admin`, reset the password,
and create a **System** API key (not a user key, system keys are the ones meant for
machine-to-machine use like trace export).

**5. Store the key.** Paste it into the `<project>/phoenix-api-key` secret in
AWS console Secrets Manager, replacing the placeholder Terraform created.

> **Planning to load test?** Same moment is the convenient time to also replace the
> `<project>/loadtest-llm-api-key` placeholder with a real provider key (e.g. Fireworks), see
> [docs/tier1.md](docs/tier1.md#llm-backend-for-load-testing). Optional, safe to skip and come
> back to later, nothing reads this secret outside an actual load test run.

**6. Pick up the real key:**

```bash
../../scripts/restart-ecs.sh
```

**7. Ingest the knowledge base.** `/admin/*` isn't reachable through the public ALB at all,
by design, not just token-gated: same bastion tunnel as step 4, different port:

```bash
../../scripts/ssm-tunnel.sh admin
```

Then, in another terminal, while that's running:

```bash
TOKEN=$(terraform output -raw admin_api_key)
curl -X POST -H "Authorization: Bearer $TOKEN" "http://localhost:8000/admin/ingest"
```

**8. Optional:** HTTPS via `-var acm_certificate_arn=<your-cert-arn>` (HTTP-only by
default). Once you're done with admin access, re-apply with
`-var-file=tfvars/deploy/deploy-images-no-bastion.tfvars` so the bastion isn't left running.

No secrets are ever typed in by hand: the RDS master password, the admin API key, and
Phoenix's own signing secret are all generated by Terraform or RDS itself and stored
in Secrets Manager, injected into the containers as environment variables through the
ECS task definitions' `secrets` blocks. The one exception is Phoenix's API key (steps
4 to 5 above), which by nature can't exist until Phoenix has already been logged into
once. Terraform creates an empty placeholder for it and deliberately never overwrites
whatever gets put there manually.

See [docs/tier1.md](docs/tier1.md#cost-breakdown) for the full monthly cost breakdown
(~$224/mo, all pieces running 24/7).

### Other tiers (planned)

Tier 1 above is AWS-specific by design, meant to demonstrate real AWS architecture
decisions. Two more tiers are planned but not yet built: a cloud-agnostic
Kubernetes-based option for teams that don't want AWS-specific services, and a
lowest-cost single-server option for anyone just trying this out cheaply. Each will
get its own `infra/<tier>/` folder alongside `infra/tier1/` once built.

## Repository layout

```
docker-compose.yml  - local dev stack: postgres, redis, minio, phoenix, app,
                       plus adminer/redisinsight (web GUIs for postgres/redis)
scripts/             - push-images.sh / .ps1: builds and pushes both deploy images;
                       restart-ecs.sh: force a new app deployment; ssm-tunnel.sh:
                       port-forward to Phoenix/RDS/ElastiCache through the bastion
frontend/            - Next.js terminal-styled test console for /ws/chat (an alternative
                       to wscat) plus an admin panel for /admin/ingest (see frontend/README.md)
backend/
  app/
    agents/chat/     - the LangGraph graph: state, nodes (guardrails, compaction,
                        retrieval, generation), tools, graph wiring
    routers/         - FastAPI routes: /health, /ws/chat, /admin/ingest
    services/        - vectorstore (pgvector), history (ElastiCache), ingestion (S3)
  sample_knowledge/  - placeholder example docs so the repo is demoable out of the box
                       (my real background, plus documentation of this project itself)
  tests/
infra/tier1/         - Terraform for this tier (Tier 2/Tier 3 land in their own
                       infra/ subfolders as they're built)
```

## Honest disclosure: how this relates to my live site

The guardrail/compaction/agentic-retrieval design here is the same one running live
right now as the AI assistant on [my personal site](https://www.toluhunter.com).
Infrastructure choices always come down to what a given business or individual
actually needs, and this reference deployment is no exception: my live site runs on
a deliberately different, simpler stack (a different vector database, a narrower set
of accessible tools, and guardrail prompts that are intentionally more hardened than
what's published here, since publishing the real wording would just hand anyone a
head start on probing it), since it doesn't need to double as an AWS architecture
demonstration. This repository generalizes the same pattern, same graph, same
guardrail design, into an AWS-native reference implementation, built to show how I'd
deploy it for a client on AWS specifically, not a byte-for-byte copy of my site's
backend.
