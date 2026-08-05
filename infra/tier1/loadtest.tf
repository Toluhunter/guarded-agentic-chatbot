# Launched on demand via scripts/run-load-test.sh (aws ecs run-task), no aws_ecs_service here.
#
# LLM backend during a load test: an external OpenAI-compatible provider (Fireworks), configured
# via loadtest_llm_base_url and friends in app.tf's llm_backend_env/llm_backend_secrets locals.
# A self-hosted vLLM GPU instance was tried first and removed after Fireworks replaced it, see
# docs/tier1.md.

# Placeholder like phoenix_api_key, updated out-of-band before load testing (see README).
resource "aws_secretsmanager_secret" "loadtest_llm_api_key" {
  name                    = "${var.project_name}/loadtest-llm-api-key"
  recovery_window_in_days = 0
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "loadtest_llm_api_key" {
  secret_id     = aws_secretsmanager_secret.loadtest_llm_api_key.id
  secret_string = "REPLACE_ME_BEFORE_LOAD_TESTING"

  lifecycle {
    ignore_changes = [secret_string]
  }
}

resource "aws_ecr_repository" "loadtest" {
  name                 = "${var.project_name}-loadtest"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

resource "aws_ecr_lifecycle_policy" "loadtest" {
  repository = aws_ecr_repository.loadtest.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Expire untagged images after 7 days"
      selection = {
        tagStatus   = "untagged"
        countType   = "sinceImagePushed"
        countUnit   = "days"
        countNumber = 7
      }
      action = { type = "expire" }
    }]
  })
}

resource "aws_iam_role" "loadtest_execution" {
  name               = "${var.project_name}-loadtest-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "loadtest_execution_managed" {
  role       = aws_iam_role.loadtest_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_security_group" "loadtest" {
  name        = "${var.project_name}-loadtest"
  description = "Load-test generator - outbound only, nothing connects to it"
  vpc_id      = aws_vpc.main.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.project_name}-loadtest-sg" })
}

resource "aws_cloudwatch_log_group" "loadtest" {
  name              = "/ecs/${var.project_name}-loadtest"
  retention_in_days = 14
  tags              = var.tags
}

resource "aws_ecs_task_definition" "loadtest" {
  family                   = "${var.project_name}-loadtest"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "1024"
  memory                   = "2048"
  execution_role_arn       = aws_iam_role.loadtest_execution.arn

  runtime_platform {
    cpu_architecture        = "ARM64"
    operating_system_family = "LINUX"
  }

  container_definitions = jsonencode([
    {
      name      = "loadtest"
      image     = var.loadtest_image != "" ? var.loadtest_image : "public.ecr.aws/docker/library/busybox:latest"
      essential = true
      environment = [
        { name = "TARGET_WS_URL", value = "ws://${aws_lb.main.dns_name}/ws/chat" },
        { name = "CONCURRENCY_STEPS", value = "10,25,50,100" },
        { name = "STEP_DURATION_SECONDS", value = "120" },
        { name = "MESSAGE_INTERVAL_SECONDS", value = "5" },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.loadtest.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "loadtest"
        }
      }
    }
  ])

  tags = var.tags
}
