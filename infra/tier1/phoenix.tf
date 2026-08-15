# Self-hosted Phoenix for LLM tracing. Its ALB lives in internal-alb.tf.
#
# PHOENIX_SECRET is generated here since Terraform can own it outright, no round-trip needed.
# PHOENIX_API_KEY can't be: it only exists once an admin has logged into Phoenix and created a
# system key by hand, so this only creates the empty container. See README for the manual
# put-secret-value + force-new-deployment steps that fill it in after first deploying Phoenix.

resource "aws_efs_file_system" "phoenix" {
  encrypted = true
  tags      = merge(var.tags, { Name = "${var.project_name}-phoenix-data" })
}

resource "aws_efs_mount_target" "phoenix" {
  count           = length(aws_subnet.public)
  file_system_id  = aws_efs_file_system.phoenix.id
  subnet_id       = aws_subnet.public[count.index].id
  security_groups = [aws_security_group.efs.id]
}

resource "aws_security_group" "efs" {
  name        = "${var.project_name}-efs"
  description = "Phoenix EFS mount targets - reachable only from ECS instances"
  vpc_id      = aws_vpc.main.id

  tags = merge(var.tags, { Name = "${var.project_name}-efs-sg" })
}

resource "aws_security_group_rule" "efs_from_ecs_instances" {
  type                     = "ingress"
  from_port                = 2049
  to_port                  = 2049
  protocol                 = "tcp"
  security_group_id        = aws_security_group.efs.id
  source_security_group_id = aws_security_group.ecs_instances.id
  description              = "NFS from ECS instances"
}

resource "aws_security_group_rule" "efs_egress" {
  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  security_group_id = aws_security_group.efs.id
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_ecr_repository" "phoenix" {
  name                 = "${var.project_name}-phoenix"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

resource "aws_ecr_lifecycle_policy" "phoenix" {
  repository = aws_ecr_repository.phoenix.name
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

# Phoenix gets its own execution role rather than sharing the app's: it only ever needs to read
# its own signing secret, never the app's DB/admin credentials or Bedrock/S3 task permissions.
resource "aws_iam_role" "phoenix_execution" {
  name               = "${var.project_name}-phoenix-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "phoenix_execution_managed" {
  role       = aws_iam_role.phoenix_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "phoenix_execution_secrets" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.phoenix_secret.arn]
  }
}

resource "aws_iam_role_policy" "phoenix_execution_secrets" {
  name   = "${var.project_name}-phoenix-execution-secrets"
  role   = aws_iam_role.phoenix_execution.id
  policy = data.aws_iam_policy_document.phoenix_execution_secrets.json
}

resource "aws_security_group_rule" "ecs_instances_from_internal_alb" {
  type                     = "ingress"
  from_port                = 32768
  to_port                  = 65535
  protocol                 = "tcp"
  security_group_id        = aws_security_group.ecs_instances.id
  source_security_group_id = aws_security_group.internal_alb.id
  description              = "Phoenix and admin API traffic from the internal ALB only"
}

resource "random_password" "phoenix_secret" {
  length  = 48
  special = false
}

resource "aws_secretsmanager_secret" "phoenix_secret" {
  name                    = "${var.project_name}/phoenix-secret"
  recovery_window_in_days = 0 # this is a "test and destroy" sandbox; skip the 30-day grace period so re-apply after destroy doesn't collide with a name still pending deletion
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "phoenix_secret" {
  secret_id     = aws_secretsmanager_secret.phoenix_secret.id
  secret_string = random_password.phoenix_secret.result
}

resource "aws_secretsmanager_secret" "phoenix_api_key" {
  name                    = "${var.project_name}/phoenix-api-key"
  recovery_window_in_days = 0 # this is a "test and destroy" sandbox; skip the 30-day grace period so re-apply after destroy doesn't collide with a name still pending deletion
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "phoenix_api_key" {
  secret_id     = aws_secretsmanager_secret.phoenix_api_key.id
  secret_string = "REPLACE_ME_AFTER_PHOENIX_LOGIN"

  lifecycle {
    ignore_changes = [secret_string] # populated out-of-band once the system key exists, see README
  }
}

resource "aws_lb_target_group" "phoenix" {
  name        = "${var.project_name}-phx-tg" # aws_lb_target_group names cap at 32 chars
  port        = 6006
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  health_check {
    path                = "/"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
    timeout             = 5
  }

  tags = var.tags
}

resource "aws_cloudwatch_log_group" "phoenix" {
  name              = "/ecs/${var.project_name}-phoenix"
  retention_in_days = 14
  tags              = var.tags
}

resource "aws_ecs_task_definition" "phoenix" {
  family                   = "${var.project_name}-phoenix"
  requires_compatibilities = ["EC2"]
  network_mode             = "bridge"
  cpu                      = "256"
  memory                   = "1024"
  execution_role_arn       = aws_iam_role.phoenix_execution.arn
  # No task_role_arn: Phoenix's container never calls any AWS API itself, unlike the app.

  volume {
    name = "phoenix-data"
    efs_volume_configuration {
      file_system_id = aws_efs_file_system.phoenix.id
    }
  }

  container_definitions = jsonencode([
    {
      name      = "phoenix"
      image     = var.phoenix_image != "" ? var.phoenix_image : "public.ecr.aws/docker/library/busybox:latest"
      essential = true
      portMappings = [
        { containerPort = 6006, hostPort = 0, protocol = "tcp" }
      ]
      environment = [
        { name = "PHOENIX_ENABLE_AUTH", value = "True" },
        { name = "PHOENIX_DEFAULT_RETENTION_POLICY_DAYS", value = "90" },
      ]
      secrets = [
        { name = "PHOENIX_SECRET", valueFrom = aws_secretsmanager_secret_version.phoenix_secret.arn },
      ]
      mountPoints = [
        { sourceVolume = "phoenix-data", containerPath = "/mnt/data", readOnly = false }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.phoenix.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "phoenix"
        }
      }
    }
  ])

  tags = var.tags
}

resource "aws_ecs_service" "phoenix" {
  name                              = "${var.project_name}-phoenix-service"
  cluster                           = aws_ecs_cluster.main.id
  task_definition                   = aws_ecs_task_definition.phoenix.arn
  desired_count                     = var.phoenix_image == "" ? 0 : 1 # admin tooling, no need for the app's 2x redundancy
  health_check_grace_period_seconds = 60

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.main.name
    weight            = 1
    base              = 1
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.phoenix.arn
    container_name   = "phoenix"
    container_port   = 6006
  }

  depends_on = [aws_lb_listener.phoenix, aws_efs_mount_target.phoenix]
}
