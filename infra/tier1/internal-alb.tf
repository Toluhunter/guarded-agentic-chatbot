# Internal-only ALB, reached exclusively through the bastion's SSM tunnel. Fronts two unrelated
# things that share it for cost reasons: Phoenix's UI and the app's admin API.

resource "aws_security_group" "internal_alb" {
  name        = "${var.project_name}-internal-alb"
  description = "Internal ALB - reachable only from the app and the bastion"
  vpc_id      = aws_vpc.main.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.project_name}-internal-alb-sg" })
}

resource "aws_security_group_rule" "internal_alb_from_bastion" {
  type                     = "ingress"
  from_port                = 6006
  to_port                  = 6006
  protocol                 = "tcp"
  security_group_id        = aws_security_group.internal_alb.id
  source_security_group_id = aws_security_group.bastion.id
  description              = "Admin UI access via the bastion SSM tunnel"
}

resource "aws_security_group_rule" "internal_alb_from_app" {
  type                     = "ingress"
  from_port                = 6006
  to_port                  = 6006
  protocol                 = "tcp"
  security_group_id        = aws_security_group.internal_alb.id
  source_security_group_id = aws_security_group.ecs_instances.id
  description              = "Trace export from the app"
}

resource "aws_security_group_rule" "internal_alb_from_bastion_admin" {
  type                     = "ingress"
  from_port                = 8000
  to_port                  = 8000
  protocol                 = "tcp"
  security_group_id        = aws_security_group.internal_alb.id
  source_security_group_id = aws_security_group.bastion.id
  description              = "Admin API access via the bastion SSM tunnel"
}

resource "aws_lb" "internal" {
  name               = "${var.project_name}-int-alb" # aws_lb names cap at 32 chars
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.internal_alb.id]
  subnets            = aws_subnet.private[*].id

  tags = var.tags
}

resource "aws_lb_listener" "phoenix" {
  load_balancer_arn = aws_lb.internal.arn
  port              = 6006
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.phoenix.arn
  }
}

resource "aws_lb_listener" "phoenix_admin" {
  load_balancer_arn = aws_lb.internal.arn
  port              = 8000
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app_admin.arn
  }
}
