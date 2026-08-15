# Tier 2

The full architecture reference for Tier 2. The [README](../README.md) has the summary;
this is the complete picture: components and how they relate, cost, operational notes
found by live-testing the deployed stack, and load testing.

## Architecture

![Tier 2 architecture diagram](images/Tier-2.drawio.png)

**Compute.** One DigitalOcean droplet (`s-2vcpu-4gb`, 2 vCPU / 4GB RAM). Everything runs
as Docker Compose services on one box, one Docker network: Caddy, the app,
Postgres+pgvector, Redis, MinIO (S3-compatible object storage), and Phoenix. The app
image is built from source on the droplet itself (`ansible.builtin.git` clone, then
`docker compose build`), not pulled from a registry, so the tier has zero external
dependencies beyond the LLM provider.

**Provisioning.** Cloud-agnostic, split into two layers. Terraform
(`infra/tier2/digitalocean/`) provisions only the droplet, firewall, and SSH key, the one
cloud-specific, swappable piece (AWS/GCP/Azure root modules land in their own folders as
they're built). Ansible (`infra/tier2/ansible/`) does
everything else, identical regardless of which cloud provisioned the box: OS hardening +
unattended upgrades (`system` role), Docker install (`docker` role), and the app itself
(`app` role: clone, template `.env` from Vault-encrypted secrets, `docker compose up`).
Runs both at first boot (cloud-init) and for redeploys (SSH from a control machine, a
GitHub Actions pipeline is planned but not yet built).

**Networking.** A DigitalOcean Firewall restricts inbound to 22/80/443 and ICMP from
anywhere (`infra/tier2/digitalocean/main.tf`). No subnet segmentation like Tier 1's
two-tier VPC, one box, one network boundary, the firewall itself.

**Routing and TLS.** Caddy is the only thing on the box with a published host port.
`app` has none at all, it's reachable exclusively through Caddy over the internal
Docker network. Caddy runs as its own Compose stack (`roles/caddy/`), separate from the
app's, joining the app's network as `external: true` rather than living in the same
compose file. A single `domain_name` variable (blank by default) controls TLS: blank
serves plain HTTP on `:80`, a real domain gets automatic Let's Encrypt TLS on `:443`
with no extra configuration, that's Caddy's own default behavior once a real hostname
is in its config, not something built manually.

**Data tier.** Postgres+pgvector, Redis, and MinIO all run as containers on the same
droplet, no managed RDS/ElastiCache/S3 equivalent. This is the core tradeoff against
Tier 1: zero additional monthly cost, in exchange for Multi-AZ durability and independent
scaling.

**Secrets.** Ansible Vault (`group_vars/all/vault.yml`, AES256-encrypted) replaces
Tier 1's AWS Secrets Manager, free and cloud-agnostic instead of AWS-specific and billed
per secret. Encrypted, it's safe to commit; the decrypted working copy stays gitignored.

**Observability.** Phoenix here is the same self-hosted setup as Tier 1, same real login
and system API key requirement. But there's no separate private network path: Phoenix is
just another container on the box, and at this scale there's no bastion or internal-ALB
equivalent.

## Cost breakdown

| Component | Cost/mo (USD) |
|---|---|
| Droplet (`s-2vcpu-4gb`, 2 vCPU / 4GB RAM) | $24.00 |
| Postgres, Redis, MinIO, Phoenix (self-hosted containers, no managed equivalents) | $0 |
| **Total** | **$24/mo** |

About a 9x reduction from Tier 1's ~$224/mo. The tradeoff is real: a single point of
failure instead of Multi-AZ everything, self-healing ASG replaced by `restart:
unless-stopped`. The right call for this tier's actual target, a personal server or a
small number of clients, not a wholesale replacement for Tier 1.

## Operational notes

### A blank Vault secret fails loudly, not silently

Deployed with `llm_provider: gemini` but an empty `vault_gemini_api_key`, the app didn't
just skip embeddings, it crash-looped: `docker compose`'s `restart: unless-stopped`
relaunched the container every time it died on startup during the first-boot knowledge
ingestion (`GoogleGenerativeAIEmbeddings` raising a `pydantic` validation error on the
missing key). Externally this looked like intermittent `connection refused`, port 80 was
only bound in the brief windows between crashes. The fix was filling in the real key and
rerunning the playbook. The useful part is diagnostic: a crash-looping container with a
port that flickers open/closed is a strong signal to check `docker compose logs`, not the
firewall or the port mapping. Both were correct the whole time.

### Redis wasn't the source of the droplet's steady-state memory

System memory sat at a consistent ~35-37% under load, and the assumption going in was
Redis (accumulated session history and rate-limit counters across repeated test runs)
was the cause. Checked directly instead of guessing: Redis was using 5.4MB, 0.14%, not
the driver at all. The two real contributors are Phoenix (~433MB baseline process
weight, not accumulated trace data, its span exporter was separately failing on a `401`
the whole time) and the app itself (~330MB). Flushing Redis was still worth doing (stale
test-run session data has no reason to stick around), but it wasn't the fix for the
memory question. ~35-37% is this stack's genuine steady-state footprint, not a leak.

## Load testing

The goal, same as Tier 1's: a defensible answer to "how much load can Tier 2 handle at
its current config" (one `s-2vcpu-4gb` droplet, everything colocated), not a marketing
number.

### Methodology

Same instrument as Tier 1: `loadtest/loadtest.py`, ramping through four concurrency steps
(10, 25, 50, 100 simultaneous sessions), holding each for 2 minutes with a message every
5 seconds per session, measuring p50/p95/p99 latency and error rate per step. Run
directly from an operator machine against the droplet's public IP, no dedicated load-test
compute needed the way Tier 1's on-demand Fargate task was, a single droplet needs
nothing more elaborate to reach.

One thing Tier 1 could assume that Tier 2 can't: that the database and cache stay idle
while only the app strains. Tier 1's RDS and ElastiCache are separate managed services
with their own dedicated resources; Tier 2's Postgres, Redis, and MinIO are containers
competing for the same 2 vCPU / 4GB as the app itself. I track resource utilization
per-container (`docker stats`) for exactly this reason: memory pressure from four
colocated services is a real possibility here, in a way it never was for Tier 1.

I widen the per-IP rate limiter (30 messages/60s default) the same way Tier 1 does, via
`rate_limit_messages_override`/`rate_limit_window_seconds_override`, now in
`group_vars/all/vars.yml` rather than Terraform tfvars, and revert it after the test.

### LLM backend for load testing

Same reasoning as Tier 1, and initially the same plan: run against Fireworks instead of
the app's normally configured provider, to keep the LLM provider's own limits from
confounding the infra numbers. It didn't work cleanly on the first attempt, for a
different reason than Tier 1's Bedrock quota: a freshly funded Fireworks account (real
card, real credit, a 20,000 RPM account ceiling) still throttled hard with `429`s at even
10 concurrent sessions.

The account ceiling isn't the same thing as the *current* limit. Fireworks' [rate limits
are adaptive](https://docs.fireworks.ai/serverless/rate-limits): they start at a low
baseline per account/model pair and grow with sustained usage. They don't jump straight
to the tier ceiling just because billing is active. A cold account sending a sudden burst
at 10+ concurrent sessions hits 429s during that growth phase regardless of the nominal
ceiling.

I fixed it with a warmup before each real attempt: low, sustained traffic (starting
at 3 concurrent sessions, then a graduated 5/10/20 ramp, several minutes each) run ahead
of the real benchmark, letting the adaptive limit grow before asking for the full ramp.
This moved the clean-success ceiling from "throttled almost immediately" to a
consistently reproducible **10 concurrent sessions at 0% errors**, confirmed across three
separate runs. 25+ concurrent still hit Fireworks' `429`s in every attempt. I confirmed
this by directly correlating each app-side error with the matching `openai.RateLimitError`
traceback in the logs: 100% of errors above 10 concurrent were provider-side, none were
app, database, or cache failures.

### Running a load test

Assumes Tier 2 is already deployed, see the README's
[Deploying Tier 2](../README.md) steps first.

1. In `group_vars/all/vars.yml`, set `loadtest_llm_base_url` and friends (see the
   comments above them) to an external OpenAI-compatible provider, and
   `rate_limit_messages_override`/`rate_limit_window_seconds_override` to widen the
   limiter. Set the matching `vault_loadtest_llm_api_key` in `vault.yml`.
2. `ansible-playbook site.yml --ask-vault-pass`: this redeploys with the load-test
   config. A fresh provider/dimension pairing triggers an automatic re-ingest on startup.
3. Optional but recommended for a cold provider account: run `loadtest.py` once at low
   concurrency first (`CONCURRENCY_STEPS=3 STEP_DURATION_SECONDS=180`) as a warmup.
4. `TARGET_WS_URL=ws://<droplet-ip>/ws/chat python3 loadtest.py` for the real run.
5. Blank the `loadtest_llm_*`/rate-limit fields in `vars.yml` back out and rerun the
   playbook to restore the normal configured provider.

### Results

**10 concurrent sessions, 0% error rate, p50 ≈ 5-6.6s**, reproduced cleanly across three
separate runs.

![Tier 2 load test results](images/tier2-load-test-results.png)

Resource utilization during that window, isolated from the throttled
higher-concurrency steps:

| Container | CPU avg | CPU max | Mem avg |
|---|---|---|---|
| app | 15.47% | 68.51% | 8.08% |
| phoenix | 1.06% | 2.14% | 11.06% |
| postgres | 2.64% | 15.02% | 0.83% |
| minio | 1.79% | 10.01% | 2.07% |
| redis | 1.85% | 7.18% | 0.12% |

System memory: ~1.4GB of 3.9GB, ~36%. CPU is measured against a 2 vCPU box (200% = both
cores saturated), so 68.51% max on the app container is well under a third of total
capacity, at the one concurrency level actually verified clean.

**No defensible higher-concurrency number exists yet.** Tier 1's approach at this point
was to extrapolate a ceiling from CPU utilization at 100 concurrent, trustworthy there
because every request in that test actually completed and exercised the full pipeline.
That doesn't hold here: above 10 concurrent, most requests failed fast on Fireworks'
`429` before reaching the guard/generate/tool-use pipeline at all. Resource usage at
the higher steps reflects a lot of failed-request overhead, not real sustained load, so
an honest extrapolation can't rest on it. For reference only, not as a measurement: even
across that confounded higher-concurrency traffic, the app's CPU never exceeded 106.58%
(of 200%) and system memory never moved from its ~36% baseline, suggestive of real
headroom above 10 concurrent, not a substitute for actually measuring it.

Getting a real ceiling needs either a Fireworks account with more sustained usage history
(the adaptive limit keeps growing over time) or a support-granted limit increase for a
one-time benchmark, neither pursued for this pass.

### From concurrent sessions to monthly active users

Same formula as Tier 1 (Little's Law), same usage-pattern assumptions (`S`=3 sessions/user/month,
`D`=5 min/session, `W`=13,200 min/month, `P`=4x peak-to-average), see
[Tier 1's derivation](tier1.md#from-concurrent-sessions-to-monthly-active-users) for the
full formula and reasoning. With `S x D x P = 60`, `MAU = peak_concurrency x 220`:

- **~2,200 MAU**, using the verified 10-concurrent ceiling.

![Tier 1 vs Tier 2 MAU comparison](images/tier2-mau-comparison.png)

This is a **floor, not a ceiling**. Unlike Tier 1's 39,000, which came from extrapolating
real, unconfounded resource data up to the app's own limit, this number stops exactly
where the test's ability to measure cleanly stopped, not where the droplet itself would
actually struggle. The resource data above (CPU well under half of capacity, memory flat,
even under confounded higher-concurrency traffic) points to real headroom past 10, just
not a quantified one. Expect the true number to land meaningfully higher than 2,200, and
substantially lower than Tier 1's 39,000 regardless. A $24/mo single box sharing its 2
vCPUs across five services was never going to match a dedicated ECS fleet with Multi-AZ
RDS and ElastiCache. That gap is the price difference doing exactly what it should.
