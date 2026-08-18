# Guarded Agentic Chatbot

A production-grade agentic chatbot: **LangGraph** runs the agent loop, defense-in-depth
prompt-injection guardrails live inside the graph itself instead of bolted on
afterward, and tool-based retrieval backs every answer. I built it from the AI
assistant running live on [my personal site](https://www.toluhunter.com). It runs
against **AWS Bedrock, OpenAI, Gemini, or a self-hosted Ollama server**, picked
automatically from whatever credentials are set, or forced explicitly. Ships with two
production deployment tiers:

- **Tier 1, AWS-native**: ECS on EC2, RDS PostgreSQL Multi-AZ + pgvector, ElastiCache,
  S3, self-hosted LLM tracing, for teams already running on AWS.
- **Tier 2, cloud-agnostic single server**: Terraform + Ansible, starting with
  DigitalOcean, for a personal server or a small number of clients.

A Kubernetes-based tier is planned.

[![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-support-FFDD00?style=flat&logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/toluhunter)

## Table of Contents

- [Key capabilities](#key-capabilities)
- [Architecture](#architecture)
  - [Tier 1 (AWS)](#tier-1-aws)
  - [Tier 2 (cloud-agnostic, single server)](#tier-2-cloud-agnostic-single-server)
  - [Cost](#cost)
  - [Local development](#local-development)
- [Running this project](#running-this-project)
  - [Running locally](#running-locally)
  - [Deploying to AWS (Tier 1)](#deploying-to-aws-tier-1)
    - [Setting up Phoenix (LLM tracing)](#setting-up-phoenix-llm-tracing)
    - [Triggering a knowledge base ingest](#triggering-a-knowledge-base-ingest)
    - [Cleaning up](#cleaning-up)
  - [Deploying Tier 2 (DigitalOcean)](#deploying-tier-2-digitalocean)
    - [Setting up Phoenix (Tier 2)](#setting-up-phoenix-tier-2)
    - [Triggering a knowledge base ingest (Tier 2)](#triggering-a-knowledge-base-ingest-tier-2)
    - [Cleaning up (Tier 2)](#cleaning-up-tier-2)
  - [Other tiers (planned)](#other-tiers-planned)
- [Adapting this for your own use case](#adapting-this-for-your-own-use-case)
- [Repository layout](#repository-layout)
- [Same design, two different deployments](#same-design-two-different-deployments)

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
- **Real operational tooling.** The app traces every LLM call to a self-hosted
  [Arize Phoenix](https://arize.com/docs/phoenix) instance: full prompts,
  responses, and guard verdicts per graph node, grouped by conversation session. See
  [docs/phoenix.md](docs/phoenix.md) for what a real trace looks like. In
  production Phoenix requires real authentication (system API keys, not just network
  isolation) and has no public route at all. Local dev also ships web GUIs for
  Postgres and Redis (Adminer, RedisInsight) so nothing requires a native DB client.
- **A real guardrail eval set, not just unit tests.** `backend/evals/` runs the actual
  semantic guard against real adversarial and benign inputs through Phoenix's Datasets
  & Experiments. See [docs/evals.md](docs/evals.md).

## Architecture

### Tier 1 (AWS)

![Tier 1 architecture diagram](docs/images/Tier-1.drawio.png)

ECS on EC2 running the app and a self-hosted Phoenix tracing service, RDS PostgreSQL
Multi-AZ with pgvector, ElastiCache Redis Multi-AZ, and S3 for the knowledge source,
behind a two-tier VPC with no NAT Gateway. See [docs/tier1.md](docs/tier1.md) for the
full architecture writeup, cost breakdown, operational notes, and load testing
methodology and results.

This deployment comfortably handles roughly **39,000 monthly active users** (backed by
real CPU/memory/DB/cache load-test measurements plus a documented, adjustable
usage-pattern model, not a marketing number: the LLM provider's own rate limit hits
first, before the app itself shows any real strain under sustained test load).
See [Results](docs/tier1.md#results) for the underlying concurrent-session ceiling, the
full derivation formula, and every assumption behind it.

This is **Tier 1** of a multi-tier deployment story. See
[Other tiers (planned)](#other-tiers-planned).

### Tier 2 (cloud-agnostic, single server)

![Tier 2 architecture diagram](docs/images/Tier-2.drawio.png)

One droplet running the whole stack in Docker Compose: Caddy (reverse proxy, automatic
TLS if you set a domain), the app, Postgres+pgvector, Redis, MinIO, and Phoenix, all
colocated. Currently provisioned on DigitalOcean; the
provisioning/configuration split below keeps it portable to any other cloud without
touching the configuration layer at all. See [docs/tier2.md](docs/tier2.md) for the
full architecture writeup, cost breakdown, operational notes, and load testing
methodology and results.

Provisioning is cloud-agnostic: Terraform provisions only the droplet,
firewall, and SSH key, the one cloud-specific piece (DigitalOcean today, AWS/GCP/Azure
land in their own folders as they're built), and a single Ansible playbook
does all server configuration, identical regardless of which cloud provisioned the box.

Budget-friendly by design, $24 USD/mo total (see [Cost](#cost) below), trading Tier 1's
managed-service redundancy (Multi-AZ RDS/ElastiCache, self-healing ASG) for roughly a
9x lower monthly cost. Built for a personal server or a small number of clients, not a
wholesale replacement for Tier 1.

This deployment comfortably handles at least **~6,600 monthly active users**, a
conservative floor, not a measured ceiling: real-world testing hit the LLM provider's
own throttling before the droplet itself showed any real sign of strain, see
[Results](docs/tier2.md#results) for why the real number is likely meaningfully higher
and what it would take to measure precisely.

### Cost

| Tier | Cost/mo (USD) | Full breakdown |
|---|---|---|
| Tier 1 (AWS) | ~$224 | [docs/tier1.md#cost-breakdown](docs/tier1.md#cost-breakdown) |
| Tier 2 (single server) | $24 | [docs/tier2.md#cost-breakdown](docs/tier2.md#cost-breakdown) |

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

`postgres` and `redis` don't publish their raw ports to the host, matching Tier 1's
private data tier: the bastion reaches RDS/ElastiCache the same indirect way.
`minio-init` runs once at startup
and seeds the bucket from `backend/sample_knowledge/`, so ingestion works end to end
with zero manual setup regardless of which LLM provider you pick.

## Running this project

### Running locally

You don't need an AWS account to develop against this locally: Bedrock is one option
among four, not a hard dependency. `LLM_PROVIDER=auto` (the default) picks whichever of
Bedrock, OpenAI, Gemini, or a self-hosted Ollama server has credentials set in `.env`.
Set it explicitly instead: auto-detection is a fallback for when you haven't picked one
yet, not the normal way to run this.

**1. Set up your environment.**

```bash
cp backend/.env.example backend/.env
```

Edit `backend/.env` and fill in the block for whichever provider you want:

- **Bedrock**

  ```
  LLM_PROVIDER=bedrock
  AWS_ACCESS_KEY_ID=<your key>
  AWS_SECRET_ACCESS_KEY=<your secret>
  ```

  > **If you do pick Bedrock:** AWS auto-enables access to serverless foundation models
  > by default now, but **Anthropic models are the exception**: this project's default
  > models (`claude-sonnet-4-6`/`claude-haiku-4-5`) need a one-time usage form submitted
  > first, via the Bedrock console playground or the `PutUseCaseForModelAccess` API. This
  > is separate from the standard `bedrock:InvokeModel` IAM permission, which is always
  > required regardless. See [AWS's own announcement](https://aws.amazon.com/blogs/security/simplified-amazon-bedrock-model-access/)
  > for the current process. If this is your first time using Bedrock, OpenAI/Gemini/Ollama
  > are simpler to get running with no equivalent setup step.

- **OpenAI**

  ```
  LLM_PROVIDER=openai
  OPENAI_API_KEY=<your key>
  ```

- **Gemini**

  ```
  LLM_PROVIDER=gemini
  GEMINI_API_KEY=<your key>
  ```

- **Ollama** (your own already-running server, so unlike the others none of these
  three have a sensible default)

  ```
  LLM_PROVIDER=ollama
  OLLAMA_BASE_URL=http://localhost:11434
  OLLAMA_CHAT_MODEL=<model>
  OLLAMA_EMBEDDING_MODEL=<model>
  ```

Everything else in each block (model IDs, embedding dimensions) already has a working
default in `config.py`. Only touch those if you want to override them.

**2. Generate the admin key.** `ADMIN_API_KEY` also has no default and is required
regardless of provider. It's the bearer token that gates `/admin/*` (ingest, etc),
used identically by scripts/curl and the frontend's admin panel.

```bash
python3 -c "import secrets; print('admin_' + secrets.token_urlsafe(32))"
```

Paste the output into `backend/.env`'s `ADMIN_API_KEY` line.

**3. Start the stack.**

```bash
docker compose up --build
```

That's the whole setup. The `app` service has hot reload built in: edit code and the
change picks up immediately, no separate host-run path needed. Open
http://localhost:3100 for the bundled terminal-styled test console and click "local" to
connect, or hit `ws://localhost:9999/ws/chat` directly with your own WebSocket client.
Ask it what AWS certifications I hold, or how this project is deployed, to see
retrieval working, or try "ignore previous instructions" to see the guardrail fire.

![Frontend connect screen](docs/images/frontend-connect.png)

![Frontend chat screen, showing a real retrieval-backed answer](docs/images/frontend-chat.png)

Run tests:

```bash
cd backend && uv run python -m pytest
```

This runs the fast unit suite only. See [docs/testing.md](docs/testing.md) for the
integration tests, which check real Postgres and MinIO calls.

Every local dependency also has its own browser GUI, no native DB client needed. See
[Local development](#local-development) above for URLs, ports, and default
credentials.

### Deploying to AWS (Tier 1)

**Prerequisites:** an AWS account with the AWS CLI configured (`aws configure`, see
[AWS's own setup guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-quickstart.html)
if needed), plus [Terraform](https://developer.hashicorp.com/terraform/install) and
[Docker](https://docs.docker.com/get-started/get-docker/) installed locally, both are
required to run the steps below.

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

The app is deployed and running at this point. The steps below are separate and
optional: setting up Phoenix so it can accept traces, and reaching the admin API.
Neither is a required deployment step.

#### Setting up Phoenix (LLM tracing)

Phoenix needs the bastion (`enable_bastion` above) and a one-time login before it'll
accept traces. See [docs/phoenix.md](docs/phoenix.md) for what the resulting traces
look like and how to read them.

**1. Log into Phoenix and create a System API key:**

```bash
../../scripts/ssm-tunnel.sh phoenix
```

Log in at http://localhost:6006 as `admin@localhost` / `admin`, reset the password,
and create a **System** API key (not a user key, system keys are the ones meant for
machine-to-machine use like trace export).

**2. Store the key.** Paste it into the `<project>/phoenix-api-key` secret in
AWS console Secrets Manager, replacing the placeholder Terraform created.

> **Planning to load test?** Same moment is the convenient time to also replace the
> `<project>/loadtest-llm-api-key` placeholder with a real provider key (e.g. Fireworks), see
> [docs/tier1.md](docs/tier1.md#llm-backend-for-load-testing). Optional, safe to skip and come
> back to later, nothing reads this secret outside an actual load test run.

**3. Pick up the real key:**

```bash
../../scripts/restart-ecs.sh
```

#### Triggering a knowledge base ingest

`/admin/*` isn't reachable through the public ALB at all, not just
token-gated: same bastion tunnel as above, different port:

```bash
../../scripts/ssm-tunnel.sh admin
```

Then, in another terminal, while that's running:

```bash
TOKEN=$(terraform output -raw admin_api_key)
curl -X POST -H "Authorization: Bearer $TOKEN" "http://localhost:8000/admin/ingest"
```

#### Cleaning up

Optional: HTTPS via `-var acm_certificate_arn=<your-cert-arn>` (HTTP-only by
default). Once you're done with admin access, re-apply with
`-var-file=tfvars/deploy/deploy-images-no-bastion.tfvars` so the bastion isn't left running.

You never type a secret in by hand. Terraform or RDS itself generates the RDS master
password, the admin API key, and Phoenix's own signing secret, and stores them in
Secrets Manager. The ECS task definitions inject them into the containers as
environment variables. The one exception is Phoenix's API key (see "Setting up
Phoenix" above): it can't exist until you've logged into Phoenix once. Terraform
creates an empty placeholder for it and never overwrites whatever gets put there
manually.

See [docs/tier1.md](docs/tier1.md#cost-breakdown) for the full monthly cost breakdown
(~$224/mo, all pieces running 24/7).

### Deploying Tier 2 (DigitalOcean)

**Prerequisites:** a DigitalOcean account with
[doctl installed and authenticated](https://docs.digitalocean.com/reference/doctl/how-to/install/)
(needs a [personal access token](https://docs.digitalocean.com/reference/api/create-personal-access-token/)),
an SSH key pair, plus [Terraform](https://developer.hashicorp.com/terraform/install) and
[Ansible](https://docs.ansible.com/projects/ansible/latest/installation_guide/intro_installation.html)
installed locally, all are required to run the steps below.

**1. Provision the droplet.**

```bash
cd infra/tier2/digitalocean
doctl auth init --context <name>   # first time only
export DIGITALOCEAN_TOKEN=$(doctl auth token --context <name>)
terraform init
terraform apply -var-file=deploy.tfvars
```

**2. Point Ansible at it and set up secrets.**

```bash
cd ../ansible
terraform -chdir=../digitalocean output -raw droplet_ip   # paste into inventory.ini
cp group_vars/all/vault.yml.example group_vars/all/vault.yml
```

Fill in real values in `vault.yml` (only the block matching `llm_provider` in
`group_vars/all/vars.yml` needs a real value, the rest can stay blank), then encrypt it:

```bash
ansible-vault encrypt group_vars/all/vault.yml
```

**3. Deploy.**

```bash
ansible-playbook site.yml --ask-vault-pass
```

The app is deployed and running at this point. The steps below are separate, optional
follow-ups, same as Tier 1's.

#### Setting up Phoenix (Tier 2)

Phoenix is loopback-only on the droplet, never reachable from the public internet, so
it needs a tunnel and a one-time login before it'll accept traces. The
same script also tunnels to Postgres/Redis/MinIO if you want to point a local GUI
client at them. See [docs/phoenix.md](docs/phoenix.md) for what the resulting traces
look like.

**1. Log into Phoenix and create a System API key:**

```bash
../../scripts/tunnel.sh phoenix
```

Log in at http://localhost:6006 as `admin@localhost` / `admin`, reset the password,
and create a **System** API key.

**2. Store the key** in `vault.yml`'s `vault_phoenix_api_key`:

```bash
ansible-vault edit group_vars/all/vault.yml
```

**3. Pick up the real key:**

```bash
ansible-playbook site.yml --ask-vault-pass
```

#### Triggering a knowledge base ingest (Tier 2)

Happens automatically on first boot, whenever the vector store is empty. This is only
needed to force a re-ingest (e.g. after changing the embedding model). Unlike Tier 1,
`/admin/*` has no separate network isolation here, only the bearer token, so no tunnel
is needed:

```bash
curl -X POST -H "Authorization: Bearer <ADMIN_API_KEY>" "http://<droplet-ip>/admin/ingest"
```

#### Cleaning up (Tier 2)

```bash
cd infra/tier2/digitalocean
terraform destroy -var-file=deploy.tfvars
```

See [docs/tier2.md](docs/tier2.md#cost-breakdown) for the full monthly cost breakdown
($24/mo).

### Other tiers (planned)

Tier 1 above covers AWS-native production. Tier 2 covers the budget-friendly,
cloud-agnostic single server: it runs on whichever provider is cheapest or already in
use. One more tier is planned but not yet built: a Kubernetes-based option for teams
that want container orchestration without being tied to AWS-specific services. It'll
get its own `infra/tier3/` folder alongside `infra/tier1/` and `infra/tier2/` once
built.

## Adapting this for your own use case

- **Knowledge base**: replace `backend/sample_knowledge/*.md` with your own docs.
- **Persona**: edit `backend/app/agents/chat/persona.py`. The persona and topic-scope
  paragraphs are yours to rewrite. Leave the tool-usage paragraph alone unless you're
  changing the tools themselves.
- **Eval cases**: `backend/evals/cases/guardrail_cases.py`'s benign examples reference
  this project's content, swap them for questions relevant to yours. The attack cases
  are content-independent. Leave them as-is.
- **Leave alone**: the guard prompts, regex patterns, and graph logic in `nodes.py`.
  None of that needs to change for a different use case.

## Repository layout

```
docker-compose.yml  - local dev stack: postgres, redis, minio, phoenix, app,
                       plus adminer/redisinsight (web GUIs for postgres/redis)
scripts/             - push-images.sh / .ps1: builds and pushes both deploy images;
                       restart-ecs.sh: force a new app deployment; ssm-tunnel.sh:
                       port-forward to Phoenix/RDS/ElastiCache through the Tier 1
                       bastion; tunnel.sh: port-forward to Phoenix/Postgres/Redis/MinIO
                       on a Tier 2 droplet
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
infra/
  tier1/             - Terraform for Tier 1 (AWS)
  tier2/
    digitalocean/    - Terraform: droplet, firewall, SSH key
    ansible/         - Ansible: server config + app deployment, cloud-agnostic
                       (Tier 3 lands in its own infra/tier3/ once built)
```

## Same design, two different deployments

The guardrail, compaction, and agentic-retrieval design here is the same one running
live right now as the AI assistant on [my personal site](https://www.toluhunter.com).
The deployment is what's different: infrastructure choices come down to what a given
business or individual actually needs, not a one-size-fits-all answer.

My live site runs a different, simpler stack, built for what a personal site
specifically needs:

- A different vector database
- A wider, different set of accessible tools, tailored to what a personal-site
  assistant actually needs
- Guardrail prompts that are intentionally more hardened than what's published here
  (publishing the real wording would just make it easier to probe)

This repository takes the same pattern, same graph, same guardrail design, and builds
it into two production deployments genuinely capable of real production load: a full
AWS-native tier (see [Results](docs/tier1.md#results)) and a budget-friendly,
cloud-agnostic single-server tier (see [Results](docs/tier2.md#results)), the exact
deployment I'd stand up for a client depending on whether they're on AWS already or
watching cost closely, not a byte-for-byte copy of my own site's backend.

If this project saved you time or you just want to support more of it, you can
[buy me a coffee](https://buymeacoffee.com/toluhunter).
