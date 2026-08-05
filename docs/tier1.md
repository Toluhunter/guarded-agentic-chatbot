# Tier 1

The full architecture reference for Tier 1. The [README](../README.md) has the summary;
this is the complete picture: components and how they relate, cost, operational notes
found by live-testing the deployed stack, and load testing.

## Architecture

![Tier 1 architecture diagram](images/Tier-1.drawio.png)

**Compute.** ECS on EC2 (not Fargate), two `t4g.medium` instances, one per Availability
Zone, behind a fixed-size Auto Scaling Group (self-healing, not autoscaling): ECS
reschedules a dead task, the ASG replaces a dead instance, either AZ can go down.
Subnets span 3 AZs even though only 2 instances run, see [Operational notes](#operational-notes)
below for why. Bedrock (Claude Sonnet 4.6 + Haiku 4.5 guard model + Titan embeddings) is called
directly from the ECS task, no separate hop; OpenAI/Gemini/Ollama are called the same
way when selected instead.

**Networking.** Two-tier, deliberately with no NAT Gateway (see `infra/tier1/vpc.tf`):
the ECS EC2 instances sit in public subnets with a security group that only accepts
traffic from the ALB, and RDS + ElastiCache sit in private subnets for added security.

**Data tier.** RDS PostgreSQL, Multi-AZ with the pgvector extension, holds documents and
their embeddings. ElastiCache Redis, a Multi-AZ replication group with automatic
failover, holds session and conversation history. An S3 bucket holds the source
knowledge documents that get ingested into the vector store.

**Observability and admin access** are a separate, private path, not bolted onto the
request path above: the ECS task exports every LLM call to a self-hosted Phoenix
instance running as its own single-replica ECS service, and `/admin/*` (knowledge base
ingestion, etc) is blocked outright on the public ALB. Both are reachable only through
one shared internal (non-internet-facing) ALB, never the public one, on separate
listeners/ports. Phoenix requires real login and a system API key, not just network
isolation; `/admin/*` requires its own bearer token, not just network isolation either.
Phoenix's trace data lives on an EFS filesystem mounted from either instance, so it
survives task restarts and rescheduling instead of starting from an empty database each
time. Admins reach Phoenix, `/admin/*`, RDS, and ElastiCache the same way: a small
SSM-only bastion instance (no SSH, no open inbound ports at all, gated behind a
Terraform variable so it isn't running unless someone actually needs it) that
port-forwards through Session Manager.

## Cost breakdown

All pieces running 24/7 (verified against AWS's Pricing API for `ca-central-1`, not
estimated):

| Component | Cost/mo |
|---|---|
| EC2 (2× `t4g.medium`, ECS compute, Multi-AZ) | $53.73 |
| RDS PostgreSQL (`db.t4g.medium`, Multi-AZ) | $104.20 |
| ElastiCache (2× `cache.t4g.micro`, Multi-AZ) | $26.28 |
| ALB × 2 (app, internet-facing + Phoenix, internal) | $36.14 |
| Secrets Manager (5 secrets) | $2.00 |
| S3 + ECR | ~$1.50 |
| EFS (Phoenix trace data, Standard storage) | ~$0.50 |
| **Total** | **~$224/mo** |
| Bastion (`t4g.nano`, only while `enable_bastion=true`) | +$3.36 |

## Operational notes

### The two-step deploy and the expected `ALARM`

Deploying Tier 1 is structurally a two-step process: the first `terraform apply` creates
the ECR repos and the rest of the infrastructure with both ECS services at
`desired_count=0`, since there's no image to run yet; the second apply, after images are
built and pushed, starts them for real. The ECR repos have to exist before an image can
be pushed into them, so this gap can't be eliminated, only shortened.

Between those two applies, the capacity provider's managed scaling sees 0% reservation,
and 15 sustained minutes below target trips its low-reservation `ALARM`. That's
expected, and it self-clears as soon as the second apply places real tasks. It's
deliberately left as-is rather than engineered around: it's a real, correct signal (idle
paid capacity sitting unused), just one that's only ever a false-positive-shaped problem
during this one specific, expected window.

### Dynamic host ports and the rolling-deployment deadlock

Both the app and Phoenix task definitions use `hostPort = 0` (a dynamic port) rather
than a fixed one. Static ports (`8000`/`6006` fixed) meant only one task per instance
could ever bind that port, so a rolling deployment, which runs old and new tasks side
by side by default (`minimumHealthyPercent=100`/`maximumPercent=200`), had nowhere to
place the new task once both instances' static ports were already occupied by the old
ones. In practice: new tasks stuck in `PROVISIONING` indefinitely, old tasks never
draining, a genuine deadlock, confirmed live via `TaskFailedToStart: RESOURCE:PORTS`
events.

Switching to dynamic ports required widening the ALB-facing security group rules from a
single static port to the full ephemeral range (`32768-65535`), since the ALB now needs
to reach whatever port each task actually lands on. That turned out to fix a second,
separate problem: AWS's managed-scaling bin-pack calculation accounts for ports as a
constrained resource alongside vCPU/memory/ENIs, so static ports meant a rolling
deployment's old+new overlap could force the bin-packer to demand a 3rd instance just to
satisfy port availability, confirmed live as a false 150% reservation spike that
tripped the scale-out alarm, even with CPU and memory headroom the whole time. Fixed on
the same change: same rollover, reservation capped at exactly 100%.

### Subnets span 3 AZs for a 2-instance ASG

Hit live: `terraform apply` failed with `We currently do not have sufficient t4g.medium capacity
in the Availability Zone you requested (ca-central-1a)`, AWS's own error suggesting
`ca-central-1b, ca-central-1d` as alternatives. `aws_subnet.public`/`private` (`vpc.tf`) create 3
subnets, one per available AZ, instead of 2, so the ASG has a 3rd AZ to fall back to when one is
transiently out of capacity for the instance type. `min_size`/`max_size`/`desired_capacity` stay
at `var.ecs_instance_count` regardless, so this still only ever runs 2 instances, it just widens
which AZs they're allowed to land in.

### Phoenix's first deployment always fails, and that's expected

Every time Tier 1 goes from `phoenix_image=""` (placeholder, `desired_count=0`) to a real image
in one apply, the service briefly cycles one or two tasks through the *old* task definition
before settling on the new one, confirmed live via `docker inspect` on the stopped container:
`exitCode=0`, `startedAt`/`finishedAt` under 2ms apart, zero log output, still running
`busybox:latest` at the previous task definition revision. Not a slow app, not a failed health
check, not an EFS mount race, an unrelated theory considered and ruled out, the container that
failed was never Phoenix at all. AWS's ECS scheduler doesn't cut over atomically when a service
update changes both `desiredCount` (0 to 1) and `taskDefinition` in the same call, it briefly
tries the still-registered old revision first. Same root cause, different costume, as the
two-step deploy's expected `ALARM` above: an artifact of the 0-to-1 transition, self-clearing
once the real deployment takes over, not something to engineer around.

### /admin/* has no public route at all

Bearer-token gating alone (the app-layer `ADMIN_API_KEY` check) isn't network isolation, so
`/admin/*` gets both: `app.tf`'s `admin_block_public_http`/`admin_block_public_https` listener
rules make the public ALB return a fixed `404` for that path unconditionally, no source-IP
exception carved in, before the request ever reaches a container. The only route in is
`aws_lb_listener.phoenix_admin` (`internal-alb.tf`), a second listener on the same internal ALB
Phoenix's UI already rides, already `internal = true` and already reachable only through the
bastion's SSM tunnel. It forwards to its own `aws_lb_target_group.app_admin`, a target group can
only attach to one load balancer, so it needs a separate one from the public ALB's
`aws_lb_target_group.app` even though both point at the same app instances. Reusing the internal
ALB instead of standing up a third one was still the deliberate cost/simplicity call:
`ecs_instances_from_internal_alb`'s security group rule already permits internal-ALB-to-app
traffic on the full ephemeral port range, so the only new security group rule needed was letting
the bastion reach the new listener port (`internal_alb_from_bastion_admin` /
`bastion_to_internal_alb_admin`, same pattern as Phoenix's own bastion access).
`scripts/ssm-tunnel.sh admin` tunnels to it.

This means `/admin/*` and Phoenix now share one network-isolation posture (bastion-only) even
though they're logically separate concerns, an app-layer credential gate (the bearer token)
protects who can act, and this is what gates whether the request can reach the app at all.

## Load testing

The goal is a defensible answer to "how much load can Tier 1 handle at its current
config" (2× `t4g.medium` ECS instances, one app task per instance, no autoscaling), not
a marketing number.

### Methodology

**What's measured:** concurrent *active* sessions (mid-conversation, not just idle-open
connections, this is the number actually bounded by the app's LLM-call thread pool per
task), p50/p95/p99 end-to-end response latency, and error/disconnect rate at each
concurrency step. Responses aren't token-streamed, so latency is one clean measurement:
time from message sent to the server's `done` event.

**How it runs:** an on-demand AWS Fargate task (`infra/tier1/loadtest.tf`, no persistent
`aws_ecs_service`, it's launched only for the length of one benchmark), in the same
VPC's public subnets so it reaches the ALB the same way a real client does. It ramps
through four concurrency steps (10, 25, 50, 100 simultaneous sessions), holding each
for 2 minutes with a message every 5 seconds per session, then prints a JSON summary per
step (message count, error rate, p50/p95/p99 latency) to CloudWatch Logs.

Two preconditions make the numbers trustworthy rather than an artifact of the test setup
itself: the app's per-IP rate limiter (30 messages/60s) is temporarily widened via
`rate_limit_messages_override`/`rate_limit_window_seconds_override` for the test window
and reverted after, and `--proxy-headers` on the app's uvicorn command means that
limiter reads the real client IP rather than the ALB's, so it behaves the same under
test as it would in production.

### LLM backend for load testing

The load test runs against an external OpenAI-compatible provider (Fireworks) instead of Bedrock
or the app's own normally configured provider. This is a cost and rate-limit decision: Bedrock's
account-level cross-region RPM quota (10) can't sustain the concurrency steps below, a quota
increase was requested and denied, and repeated runs against a real provider's per-token pricing
add up. `scripts/push-loadtest-image.sh` reads the provider's base URL/model IDs from a gitignored
`scripts/loadtest-fireworks.env` (see `scripts/loadtest-fireworks.env.example`) and bakes them into
`tfvars/loadtest/loadtest-image.tfvars` automatically; that file is never hand-maintained. The API
key itself lives in Secrets Manager (`<project>/loadtest-llm-api-key`), not in tfvars or the env
file, same pattern as Phoenix's own key, see the README's deploy steps.

**Superseded: a self-hosted vLLM GPU instance was tried first**, in Tier 1's own VPC
(Qwen3-8B-AWQ for chat, Qwen3-Embedding-0.6B for embeddings), specifically to sidestep the same
Bedrock RPM quota. It worked for measuring Tier 1's own app-layer capacity, but its guardrail
judgment was unreliable and not representative of production (guarded by Bedrock Claude Haiku
instead), and self-hosted GPU compute billed hourly regardless of request volume made repeated
runs more expensive than they needed to be. Removed once Fireworks proved out as a cheaper, more
reliable backend for this specific purpose. If you want the app-layer numbers below without an
external provider dependency at all, a self-hosted backend is still a reasonable approach, just
budget for a higher-parameter model than Qwen3-8B if guardrail behavior needs to be representative
of anything, and expect to rebuild the instance/security-group resources this removed.

### Running a load test

Assumes Tier 1 is already deployed and running, see the README's
[Deploying to AWS (Tier 1)](../README.md#deploying-to-aws-tier-1) steps first. That's
where the app and Phoenix images get built and pushed (`scripts/push-images.sh`); the
load-test image below is separate and doesn't touch either of them. If you're adding
load testing to an already-deployed Tier 1, the next `terraform apply` you run for any
reason will also register the load-test ECR repo, IAM role, security group, and task
definition, since apply always reconciles the whole config (no dedicated apply step
needed just for that).

`../../scripts/push-loadtest-image.sh` builds and pushes the load-test image, then
writes two ready-to-run tfvars files. It reads the currently deployed app/Phoenix
images and bastion state from AWS/Terraform first and bakes them in, so neither file
accidentally resets those to their empty defaults (which would scale both services to
zero; `terraform apply` only sees vars passed on that specific invocation, not an
earlier one). `tfvars/loadtest/loadtest-image.tfvars` also widens the rate limiter and,
if `scripts/loadtest-fireworks.env` exists, sets the external LLM backend;
`tfvars/loadtest/loadtest-image-revert.tfvars` is identical minus both overrides. Both
are gitignored, written under `infra/tier1/tfvars/loadtest/` (deploy-time tfvars from
`push-images.sh` live under `infra/tier1/tfvars/deploy/` instead).

1. Optional: copy `scripts/loadtest-fireworks.env.example` to `scripts/loadtest-fireworks.env`
   and fill in real values, to load-test against Fireworks instead of the app's own configured
   provider (see [LLM backend for load testing](#llm-backend-for-load-testing) above for why).
2. `../../scripts/push-loadtest-image.sh`
3. `terraform apply -var-file=tfvars/loadtest/loadtest-image.tfvars`
4. `../../scripts/run-load-test.sh`: launches the Fargate task, waits for the full
   ramp to finish, and prints its CloudWatch logs.
5. `terraform apply -var-file=tfvars/loadtest/loadtest-image-revert.tfvars`

### Results

The load test has been run against the Fireworks-backed configuration, but the raw p50/p95/p99
numbers from those runs aren't a clean measurement of Tier 1's own capacity: Fireworks' own
account-level token-throughput rate limit gets hit under sustained concurrent load (confirmed via
repeated identical `429` errors in the app logs), well before the app, database, or cache show any
real sign of strain. Those runs measure the LLM provider's ceiling, not Tier 1's.

To get a number that isn't confounded by an upstream provider limit, the estimate below is built
from the app's own resource utilization during those same runs (CPU, memory, RDS, and ElastiCache),
extrapolated from real measurements rather than taken from the raw error rate.

![Tier 1 estimated app-layer capacity ceiling](images/tier1-capacity-estimate.png)

**Method:** across two independent test runs, CPU was the fastest-growing resource by a wide
margin: ECS task CPU (measured against each task's 512-unit / 0.5 vCPU reservation) climbed from
~23% at 10 concurrent sessions to ~63-65% at 100, consistently across both runs. Memory grew far
more gently (28% → 33% over the same range), and RDS/ElastiCache stayed essentially idle throughout
(RDS CPU 4-6%, ElastiCache CPU 2-3.5%, both with connection counts in the single digits). Linear
extrapolation from the real data gives two estimates depending on framing:

- **~178 concurrent sessions**: when the single busiest task first hits its own CPU reservation
  ceiling (the more conservative number, and the one that matters most: this is roughly where the
  first user would start noticing degraded response times).
- **~300 concurrent sessions**: when the fleet-wide *average* CPU utilization across both tasks
  reaches 100% of their combined reservation.

Both are linear extrapolations beyond the actually-tested range (max concurrency tested: 100).
Real systems rarely scale perfectly linearly, so treat this as a grounded estimate, not a
guarantee. The only way to confirm it is a real test at higher concurrency against a backend that
isn't itself rate-limiting the results.

### From concurrent sessions to monthly active users

Concurrent sessions and monthly active users (MAU) are not the same number, and shouldn't be
read as interchangeable. "Concurrent" means simultaneously mid-conversation, at the same instant.
MAU counts unique people across an entire month, and only a small fraction of them are ever
active at the same moment. Converting one to the other needs a usage-pattern model, not just
unit conversion.

**Formula** (a standard queueing relationship, Little's Law applied to this workload):

```
                  peak_concurrency x W
          MAU =  ------------------------
                       S x D x P
```

| Term | Meaning | Assumption used here |
|---|---|---|
| `peak_concurrency` | the measured ceiling above | 178 (conservative) or 300 (upper bound) |
| `S` | sessions per user per month | 3 |
| `D` | average active-session duration (minutes), matching this test's own "mid-conversation" definition | 5 |
| `W` | minutes in the usage window per month | 10hr/day x 22 business days = 13,200 |
| `P` | peak-to-average concurrency ratio (how bursty daily traffic is) | 4x |

These assumptions model a typical SMB-facing support or internal knowledge-base chatbot: business-hours
usage with a mid-afternoon peak, not a 24/7 global consumer product. They're a stated, adjustable
model, not a measurement, swap in your own traffic pattern (longer sessions, more sessions per
user, a flatter or spikier usage curve) and the formula gives a different number.

With those assumptions, `S x D x P = 60`, so `MAU = peak_concurrency x 220`:

- **~39,000 MAU**, using the conservative 178-concurrent ceiling.
- **~66,000 MAU**, using the 300-concurrent fleet-average ceiling.

The README quotes the conservative figure. Both numbers are for this specific deployment's fixed
2-instance, no-autoscaling configuration, not a hard architectural limit: scaling further is a
matter of raising `ecs_instance_count` and enabling real autoscaling, not a redesign.
