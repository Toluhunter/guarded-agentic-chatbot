# Projects

## BeemBridge
Subtitle: File Transfer Without Walls. Status: in progress.
Website: https://www.beembridge.com

AirDrop is Apple-only. Quick Share skips iOS and macOS entirely. BeemBridge works
across all major platforms: install it once on any device and it transfers to every
other device running BeemBridge, regardless of operating system.

Transfers work on your local network and online. Online transfers are peer-to-peer, so
file data never passes through a server. Recipients can also receive files through a
browser without installing anything.

Hunter's role on this project:
- Built the full-stack desktop and mobile application, from UI to core networking
  logic.
- Implemented cross-network peer-to-peer transfer using STUN-based device discovery and
  WebRTC for the browser transfer mode.
- Designed and managed the cloud infrastructure and CI/CD deployment pipeline.
- Architected the product split between the open-source local app and the closed-source
  online platform.

Technologies used:
- Rust: desktop application and core networking layer.
- WebRTC: browser-based peer-to-peer transfers.
- STUN: cross-network device discovery.
- React.js: frontend UI.
- Tailwind CSS: styling.

## This RAG guardrails reference project
This knowledge base itself is served by a project Tolu built as a public reference
implementation: a production-style RAG agent with prompt-injection guardrails, on AWS
Bedrock, LangGraph, ECS, and Aurora Serverless v2 with pgvector. See the "About this
project" document in this knowledge base for the full architecture and how to run or
extend it.
