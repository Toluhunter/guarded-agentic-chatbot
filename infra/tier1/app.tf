resource "aws_ecs_cluster" "main" {
  name = var.project_name

  setting {
    name  = "containerInsights"
    value = "disabled" # avoid the extra CloudWatch cost for a single-instance cluster
  }

  tags = var.tags
}

# HTTP-only by default; set var.acm_certificate_arn to also get an HTTPS listener.

resource "aws_security_group" "alb" {
  name        = "${var.project_name}-alb"
  description = "Internet-facing ALB"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.project_name}-alb-sg" })
}

resource "aws_lb" "main" {
  name               = "${var.project_name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id

  tags = var.tags
}

resource "aws_lb_target_group" "app" {
  name        = "${var.project_name}-tg"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  health_check {
    path                = "/health"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
    timeout             = 5
  }

  # WebSocket connections are long-lived; keep them from being recycled mid-session.
  stickiness {
    type            = "lb_cookie"
    cookie_duration = 3600
    enabled         = true
  }

  tags = var.tags
}

# A target group can only attach to one load balancer, so aws_lb_listener.phoenix_admin needs
# its own even though it points at the same app instances.
resource "aws_lb_target_group" "app_admin" {
  name        = "${var.project_name}-adm-tg"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  health_check {
    path                = "/health"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
    timeout             = 5
  }

  tags = var.tags
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

resource "aws_lb_listener" "https" {
  count = var.acm_certificate_arn != "" ? 1 : 0

  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# /admin/* is unconditionally unreachable from the public ALB, no source-IP exception carved
# in here - the only way in is aws_lb_listener.phoenix_admin (phoenix.tf), which rides Phoenix's
# already-internal ALB and is reachable only through the bastion's SSM tunnel. See phoenix.tf's
# comment on that listener for why it lives there instead of a dedicated third ALB.
resource "aws_lb_listener_rule" "admin_block_public_http" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 10

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }

  condition {
    path_pattern {
      values = ["/admin/*"]
    }
  }
}

resource "aws_lb_listener_rule" "admin_block_public_https" {
  count = var.acm_certificate_arn != "" ? 1 : 0

  listener_arn = aws_lb_listener.https[0].arn
  priority     = 10

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }

  condition {
    path_pattern {
      values = ["/admin/*"]
    }
  }
}

resource "aws_ecr_repository" "app" {
  name                 = "${var.project_name}-backend"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

# Keeps storage cost near zero for a repo that's rebuilt often and never audited for history.
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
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

# SSM Session Manager access here is what makes the no-SSH security group rule below workable.

data "aws_iam_policy_document" "ecs_instance_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_instance" {
  name               = "${var.project_name}-ecs-instance"
  assume_role_policy = data.aws_iam_policy_document.ecs_instance_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "ecs_instance_core" {
  role       = aws_iam_role.ecs_instance.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_role_policy_attachment" "ecs_instance_ssm" {
  role       = aws_iam_role.ecs_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ecs_instance" {
  name = "${var.project_name}-ecs-instance"
  role = aws_iam_role.ecs_instance.name
}

data "aws_iam_policy_document" "ecs_task_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_execution" {
  name               = "${var.project_name}-ecs-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "ecs_execution_managed" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "ecs_execution_secrets" {
  statement {
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      aws_secretsmanager_secret.admin_api_key.arn,
      aws_db_instance.main.master_user_secret[0].secret_arn,
      aws_secretsmanager_secret.phoenix_api_key.arn, # the app presents this key when exporting traces
      aws_secretsmanager_secret.loadtest_llm_api_key.arn,
    ]
  }
}

resource "aws_iam_role_policy" "ecs_execution_secrets" {
  name   = "${var.project_name}-ecs-execution-secrets"
  role   = aws_iam_role.ecs_execution.id
  policy = data.aws_iam_policy_document.ecs_execution_secrets.json
}

locals {
  bedrock_foundation_model_ids = [
    trimprefix(trimprefix(var.bedrock_model_id, "global."), "us."),
    trimprefix(trimprefix(var.bedrock_guard_model_id, "global."), "us."),
  ]
}

data "aws_iam_policy_document" "ecs_task_permissions" {
  statement {
    sid     = "BedrockInvokeInferenceProfile"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = [
      "arn:aws:bedrock:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:inference-profile/${var.bedrock_model_id}",
      "arn:aws:bedrock:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:inference-profile/${var.bedrock_guard_model_id}",
    ]
  }

  statement {
    sid     = "BedrockInvokeFoundationModel"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = [
      "arn:aws:bedrock:*::foundation-model/${local.bedrock_foundation_model_ids[0]}",
      "arn:aws:bedrock:*::foundation-model/${local.bedrock_foundation_model_ids[1]}",
      "arn:aws:bedrock:${data.aws_region.current.name}::foundation-model/${var.bedrock_embedding_model_id}",
    ]
  }

  statement {
    sid       = "KnowledgeBucketRead"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.knowledge.arn, "${aws_s3_bucket.knowledge.arn}/*"]
  }
}

resource "aws_iam_role" "ecs_task" {
  name               = "${var.project_name}-ecs-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy" "ecs_task_permissions" {
  name   = "${var.project_name}-ecs-task-permissions"
  role   = aws_iam_role.ecs_task.id
  policy = data.aws_iam_policy_document.ecs_task_permissions.json
}

resource "aws_security_group" "ecs_instances" {
  name        = "${var.project_name}-ecs-instances"
  description = "ECS container instances - app port reachable only from the ALB, no SSH"
  vpc_id      = aws_vpc.main.id

  # No SSH ingress at all, use SSM Session Manager for a shell instead.

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.project_name}-ecs-instances-sg" })
}

resource "aws_security_group_rule" "ecs_instances_from_alb" {
  type                     = "ingress"
  from_port                = 32768
  to_port                  = 65535
  protocol                 = "tcp"
  security_group_id        = aws_security_group.ecs_instances.id
  source_security_group_id = aws_security_group.alb.id
  description              = "App traffic from ALB only"
}

resource "random_password" "admin_api_key" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "admin_api_key" {
  name                    = "${var.project_name}/admin-api-key"
  recovery_window_in_days = 0 # this is a "test and destroy" sandbox; skip the 30-day grace period so re-apply after destroy doesn't collide with a name still pending deletion
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "admin_api_key" {
  secret_id     = aws_secretsmanager_secret.admin_api_key.id
  secret_string = random_password.admin_api_key.result
}

# 2 instances, one per AZ: real Multi-AZ, plus ECS reschedules a dead task and the ASG
# replaces a dead instance either way.

data "aws_ssm_parameter" "ecs_ami" {
  name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended/image_id"
}

resource "aws_launch_template" "ecs_instance" {
  name_prefix   = "${var.project_name}-"
  image_id      = data.aws_ssm_parameter.ecs_ami.value
  instance_type = var.ecs_instance_type

  iam_instance_profile {
    arn = aws_iam_instance_profile.ecs_instance.arn
  }

  vpc_security_group_ids = [aws_security_group.ecs_instances.id]

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size = 30
      volume_type = "gp3"
      encrypted   = true
    }
  }

  user_data = base64encode(<<-EOF
    #!/bin/bash
    echo ECS_CLUSTER=${aws_ecs_cluster.main.name} >> /etc/ecs/ecs.config
  EOF
  )

  tag_specifications {
    resource_type = "instance"
    tags          = merge(var.tags, { Name = "${var.project_name}-ecs-instance" })
  }
}

resource "aws_autoscaling_group" "ecs" {
  name                = "${var.project_name}-ecs-asg"
  vpc_zone_identifier = aws_subnet.public[*].id

  min_size         = var.ecs_instance_count
  max_size         = var.ecs_instance_count
  desired_capacity = var.ecs_instance_count

  launch_template {
    id      = aws_launch_template.ecs_instance.id
    version = "$Latest"
  }

  protect_from_scale_in = true # required for ECS-managed termination protection

  tag {
    key                 = "AmazonECSManaged"
    value               = "true"
    propagate_at_launch = true
  }
}

resource "aws_ecs_capacity_provider" "main" {
  name = "${var.project_name}-cp"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.ecs.arn
    managed_termination_protection = "ENABLED"

    managed_scaling {
      status                    = "ENABLED"
      target_capacity           = 100
      minimum_scaling_step_size = 1
      maximum_scaling_step_size = 1
    }
  }
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = [aws_ecs_capacity_provider.main.name]

  default_capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.main.name
    weight            = 1
    base              = 1
  }
}

locals {
  rate_limit_env = concat(
    var.rate_limit_messages_override != null ? [
      { name = "RATE_LIMIT_MESSAGES", value = tostring(var.rate_limit_messages_override) }
    ] : [],
    var.rate_limit_window_seconds_override != null ? [
      { name = "RATE_LIMIT_WINDOW_SECONDS", value = tostring(var.rate_limit_window_seconds_override) }
    ] : [],
  )

  # External OpenAI-compatible provider (e.g. Fireworks) for load testing, overriding the app's
  # normal configured provider (Bedrock by default) - avoids Bedrock's account-level RPM quota
  # and real-provider per-token cost across repeated runs. Empty when unset, which is what makes
  # the "revert" tfvars file (no loadtest_llm_* lines at all) fall back to the app's real config.
  llm_backend_env = var.loadtest_llm_base_url != "" ? [
    { name = "LLM_PROVIDER", value = "openai" },
    { name = "OPENAI_CHAT_BASE_URL", value = var.loadtest_llm_base_url },
    { name = "OPENAI_MODEL_ID", value = var.loadtest_llm_model_id },
    { name = "OPENAI_GUARD_MODEL_ID", value = var.loadtest_llm_model_id },
    { name = "OPENAI_EMBEDDING_BASE_URL", value = var.loadtest_llm_base_url },
    { name = "OPENAI_EMBEDDING_MODEL_ID", value = var.loadtest_llm_embedding_model_id },
    { name = "OPENAI_EMBEDDING_DIM", value = tostring(var.loadtest_llm_embedding_dim) },
    { name = "OPENAI_EMBEDDING_SEND_DIMENSIONS", value = tostring(var.loadtest_llm_embedding_send_dimensions) },
  ] : []

  # From Secrets Manager, not var.loadtest_llm_api_key - matches phoenix_api_key's pattern.
  llm_backend_secrets = var.loadtest_llm_base_url != "" ? [
    { name = "OPENAI_API_KEY", valueFrom = aws_secretsmanager_secret_version.loadtest_llm_api_key.arn },
  ] : []
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${var.project_name}"
  retention_in_days = 14
  tags              = var.tags
}

resource "aws_ecs_task_definition" "app" {
  family                   = var.project_name
  requires_compatibilities = ["EC2"]
  network_mode             = "bridge"
  cpu                      = "512"
  memory                   = "1024"
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task.arn

  container_definitions = jsonencode([
    {
      name = "app"
      # ECS rejects an empty image string at registration time regardless of desired_count, so
      # this placeholder fills in until a real image is pushed; it's never actually scheduled.
      image     = var.container_image != "" ? var.container_image : "public.ecr.aws/docker/library/busybox:latest"
      essential = true
      portMappings = [
        { containerPort = 8000, hostPort = 0, protocol = "tcp" }
      ]
      environment = concat([
        { name = "AWS_REGION", value = var.aws_region },
        { name = "BEDROCK_MODEL_ID", value = var.bedrock_model_id },
        { name = "BEDROCK_GUARD_MODEL_ID", value = var.bedrock_guard_model_id },
        { name = "BEDROCK_EMBEDDING_MODEL_ID", value = var.bedrock_embedding_model_id },
        { name = "REDIS_URL", value = "rediss://${aws_elasticache_replication_group.main.primary_endpoint_address}:6379" },
        { name = "S3_KNOWLEDGE_BUCKET", value = aws_s3_bucket.knowledge.bucket },
        { name = "DB_HOST", value = aws_db_instance.main.address },
        { name = "DB_PORT", value = "5432" },
        { name = "DB_NAME", value = aws_db_instance.main.db_name },
        { name = "PHOENIX_COLLECTOR_ENDPOINT", value = "http://${aws_lb.internal.dns_name}:6006" },
      ], local.rate_limit_env, local.llm_backend_env)

      secrets = concat([
        { name = "ADMIN_API_KEY", valueFrom = aws_secretsmanager_secret_version.admin_api_key.arn },
        { name = "DB_USERNAME", valueFrom = "${aws_db_instance.main.master_user_secret[0].secret_arn}:username::" },
        { name = "DB_PASSWORD", valueFrom = "${aws_db_instance.main.master_user_secret[0].secret_arn}:password::" },
        { name = "PHOENIX_API_KEY", valueFrom = aws_secretsmanager_secret_version.phoenix_api_key.arn },
      ], local.llm_backend_secrets)
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.app.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "app"
        }
      }
    }
  ])

  tags = var.tags
}

resource "aws_ecs_service" "app" {
  name            = "${var.project_name}-service"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = var.container_image == "" ? 0 : var.ecs_instance_count

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.main.name
    weight            = 1
    base              = 1
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app"
    container_port   = 8000
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app_admin.arn
    container_name   = "app"
    container_port   = 8000
  }

  depends_on = [aws_lb_listener.http, aws_lb_listener.phoenix_admin]
}
