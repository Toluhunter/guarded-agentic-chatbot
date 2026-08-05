variable "project_name" {
  description = "Prefix applied to every resource name."
  type        = string
  default     = "guarded-agentic-chatbot"
}

variable "aws_region" {
  type    = string
  default = "ca-central-1"
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "ecs_instance_type" {
  description = "EC2 instance type backing the ECS capacity provider. Graviton (t4g family): the AMI lookup and container image build must both target arm64."
  type        = string
  default     = "t4g.medium"
}

variable "ecs_instance_count" {
  description = "ASG min/max/desired size. 2 spreads across both AZs for real Multi-AZ redundancy."
  type        = number
  default     = 2
}

variable "rds_instance_type" {
  type    = string
  default = "db.t4g.medium"
}

variable "acm_certificate_arn" {
  description = "ACM certificate ARN for the HTTPS listener. Leave blank to run HTTP-only."
  type        = string
  default     = ""
}

variable "container_image" {
  description = "Fully-qualified image URI to deploy (e.g. <account>.dkr.ecr.<region>.amazonaws.com/guarded-agentic-chatbot-backend:latest). Leave blank to skip creating the ECS service on first apply, before an image has been pushed."
  type        = string
  default     = ""
}

variable "enable_bastion" {
  description = "Whether to actually launch the bastion EC2 instance. Its IAM role and security group are always created (free), but the instance itself costs money, so leave this false and flip it on only when you need to port-forward to RDS/ElastiCache/Phoenix, then back off."
  type        = bool
  default     = false
}

variable "phoenix_image" {
  description = "Fully-qualified image URI for the self-hosted Phoenix tracing image, pushed from Docker Hub's arizephoenix/phoenix into the ECR repo this module creates. Leave blank to skip creating the Phoenix service on first apply, same bootstrap pattern as container_image."
  type        = string
  default     = ""
}

variable "loadtest_image" {
  description = "Fully-qualified image URI for the load-test generator. Same bootstrap pattern as container_image/phoenix_image; leave blank until scripts/push-loadtest-image.sh has pushed one."
  type        = string
  default     = ""
}

variable "rate_limit_messages_override" {
  description = "Temporary override for the app's per-IP rate limit, for load testing. Null keeps the code's own default (30/60s)."
  type        = number
  default     = null
}

variable "rate_limit_window_seconds_override" {
  description = "Paired with rate_limit_messages_override."
  type        = number
  default     = null
}

variable "bedrock_model_id" {
  description = "Global cross-region inference profile ID."
  type        = string
  default     = "global.anthropic.claude-sonnet-4-6"
}

variable "bedrock_guard_model_id" {
  description = "Global cross-region inference profile ID."
  type        = string
  default     = "global.anthropic.claude-haiku-4-5-20251001-v1:0"
}

variable "bedrock_embedding_model_id" {
  type    = string
  default = "amazon.titan-embed-text-v2:0"
}

variable "loadtest_llm_base_url" {
  description = "External OpenAI-compatible endpoint (chat + embeddings) for load testing, e.g. Fireworks. Leave blank to use the app's normal configured provider (Bedrock by default) instead."
  type        = string
  default     = ""
}

variable "loadtest_llm_model_id" {
  description = "Used for both chat and guard."
  type        = string
  default     = ""
}

variable "loadtest_llm_embedding_model_id" {
  type    = string
  default = ""
}

variable "loadtest_llm_embedding_dim" {
  type    = number
  default = 0
}

variable "loadtest_llm_embedding_send_dimensions" {
  description = "Truncate embedding requests to loadtest_llm_embedding_dim - needed when the model's native size exceeds pgvector's 2000-dim HNSW index limit."
  type        = bool
  default     = false
}

variable "tags" {
  type = map(string)
  default = {
    Project   = "guarded-agentic-chatbot"
    ManagedBy = "terraform"
  }
}
