# About This Project

This is a production ready RAG agent with prompt-injection guardrails, built on
LangGraph, deployed on an AWS-native reference stack: ECS on EC2, RDS PostgreSQL
Multi-AZ with pgvector, ElastiCache Multi-AZ, and S3. It is a public reference
implementation of the same guardrail design running live on Tolu's personal site
assistant, rebuilt on AWS infrastructure so it can be shown and reused as a client
deliverable.

## What makes it different from a tutorial RAG bot

Most "build a RAG chatbot" walkthroughs stop at retrieve, stuff into prompt, generate.
This project adds the parts that matter in production.

Two-layer prompt-injection defense: a fast regex blocklist catches obvious attempts
("ignore previous instructions", "you are now") before any model call happens, and a
semantic LLM-based check catches rephrased attempts that dodge string matching. Both
the input and the output pass through this. The output guard independently verifies
the generated response stays on topic before it is ever sent to the client, so a
guardrail bypass on the way in does not help if the response is still off-policy on
the way out.

Token-aware conversation compaction: once a session's message history crosses a token
threshold, the graph summarizes it and drops the old turns, instead of either silently
truncating context or letting the prompt and the bill grow unbounded.

Agentic, tool-based retrieval: the LLM decides for itself, using search_knowledge_base
and get_document tools, whether a given message needs a knowledge base lookup and what
to search for. It constructs a standalone query from the full conversation instead of
embedding the user's literal message, so a follow-up like "what about pricing for that
one" resolves the pronoun before the query reaches the vector store. There is no
automatic retrieval step, so a plain greeting does not trigger a database call.

Multi-provider LLM support: the LLM_PROVIDER setting picks between Bedrock, OpenAI,
Gemini, and a self-hosted Ollama server, or auto-detects from whichever credentials
are present. Each provider gets its own set of database tables sized to that
provider's native embedding dimension, so switching providers never requires purging
existing data.

## Architecture

A client connects over WebSocket to an Application Load Balancer, which routes to an
ECS service running two EC2 instances, one per Availability Zone, behind a fixed-size
Auto Scaling Group (self healing, not autoscaling: ECS reschedules a dead task, the
ASG replaces a dead instance, either AZ can go down). The FastAPI and LangGraph
application calls the selected LLM provider directly from the ECS task; with Bedrock
that means Claude Sonnet 4.6 for generation, Claude Haiku 4.5 as the guard model, and
Titan embeddings for the vector store. ElastiCache Redis, running as a Multi-AZ
replication group with automatic failover, holds session and conversation history,
and RDS PostgreSQL, running Multi-AZ with the pgvector extension, holds documents and
their embeddings. An S3 bucket holds the source knowledge documents that get ingested
into the vector store.

Every LLM call is traced to a self-hosted Arize Phoenix instance, running as its own
ECS service. Admin access is a separate, private path, not bolted onto the request
path above: Phoenix's UI and the admin API (knowledge base ingestion, etc) share one
internal, non-internet-facing load balancer on separate ports, and the admin API has
no public route through the main load balancer at all, not just token-gated, actually
unreachable from the internet. Phoenix's trace data lives on an EFS filesystem mounted
from either instance, so it survives task restarts and rescheduling rather than
starting over each time. Admins reach Phoenix, the admin API, RDS, and ElastiCache
through a small SSM-only bastion instance, no SSH, no open inbound ports, gated behind
a flag so it only runs when someone actually needs it.

The network layout is two-tier and deliberately has no NAT Gateway: the ECS EC2
instances sit in public subnets with a security group that only accepts traffic from
their respective load balancers, with no open SSH (AWS Systems Manager Session
Manager is used for shell access instead), and RDS plus ElastiCache sit in private
subnets with no internet route at all, for added security.

## Running it locally

Everything except the selected LLM provider's actual API calls runs locally: Postgres
with pgvector stands in for RDS, Redis for ElastiCache, and MinIO for S3, regardless
of which of the four LLM providers is selected. Every LLM call is traced to a local
Arize Phoenix instance, browsable once the stack is up, showing full prompts,
responses, and guard verdicts for each node in the graph.

The fastest way to try it is fully containerized: copy backend/.env.example to
backend/.env, fill in credentials for at least one provider, then run
"docker compose up --build" from the repository root. The app service already has hot
reload built in, so there is no separate host-run path needed for active iteration.

## Deploying the AWS stack

Deployment uses Terraform under infra/tier1. The first apply creates everything
except the ECS services' running tasks, since the image variables default to blank
until images have been built and pushed. A script builds and pushes both the backend
and Phoenix images to the ECR repositories Terraform just created, then a second
apply with the image URIs set starts both services. No secrets are ever typed in by
hand: the RDS master password is generated and rotated by RDS itself through its own
Secrets Manager secret, and the admin API key is generated by Terraform and stored in
Secrets Manager, both injected into the containers as environment variables through
the ECS task definitions.

Load testing against this fixed 2-instance configuration puts the app's own capacity
ceiling at roughly 178 to 300 concurrent active sessions, extrapolated from real
CPU/memory/DB/cache measurements rather than a raw error rate, which works out to
somewhere around 39,000 monthly active users under a typical business-hours usage
pattern. The full methodology, every assumption, and the derivation formula are in
docs/tier1.md.

## Extending it

The LangGraph agent lives under backend/app/agents/chat: state.py defines the graph's
state shape, nodes.py holds the guardrail, compaction, and generation logic along
with the system prompt, tools.py defines the tools the model can call, and graph.py
wires the nodes together. Adding a new tool means defining it in tools.py and binding
it in nodes.py's generate function and the ToolNode in graph.py. The knowledge base
content itself lives under backend/sample_knowledge as Markdown files, ingested
automatically into the vector store on first startup, or on demand through the
authenticated /admin/ingest endpoint, either with curl and a bearer token or through
the frontend's own admin panel.
