# Tiny SSM-only jump box, isolated from the internet-facing app instances so an admin's access
# path never shares fate with the untrusted-input surface. Used for port-forwarding to
# RDS/ElastiCache/the internal Phoenix ALB, nothing else runs on it.

resource "aws_security_group" "bastion" {
  name        = "${var.project_name}-bastion"
  description = "SSM-only admin jump box - zero inbound rules, reached exclusively through Session Manager"
  vpc_id      = aws_vpc.main.id

  tags = merge(var.tags, { Name = "${var.project_name}-bastion-sg" })
}

resource "aws_security_group_rule" "bastion_to_ssm" {
  type              = "egress"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  security_group_id = aws_security_group.bastion.id
  cidr_blocks       = ["0.0.0.0/0"]
  description       = "HTTPS to AWS SSM endpoints"
}

resource "aws_security_group_rule" "bastion_to_aurora" {
  type                     = "egress"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  security_group_id        = aws_security_group.bastion.id
  source_security_group_id = aws_security_group.aurora.id
  description              = "Postgres, for SSM port-forwarding"
}

resource "aws_security_group_rule" "bastion_to_elasticache" {
  type                     = "egress"
  from_port                = 6379
  to_port                  = 6379
  protocol                 = "tcp"
  security_group_id        = aws_security_group.bastion.id
  source_security_group_id = aws_security_group.elasticache.id
  description              = "Redis, for SSM port-forwarding"
}

resource "aws_security_group_rule" "bastion_to_internal_alb" {
  type                     = "egress"
  from_port                = 6006
  to_port                  = 6006
  protocol                 = "tcp"
  security_group_id        = aws_security_group.bastion.id
  source_security_group_id = aws_security_group.internal_alb.id
  description              = "Phoenix UI, for SSM port-forwarding"
}

resource "aws_security_group_rule" "bastion_to_internal_alb_admin" {
  type                     = "egress"
  from_port                = 8000
  to_port                  = 8000
  protocol                 = "tcp"
  security_group_id        = aws_security_group.bastion.id
  source_security_group_id = aws_security_group.internal_alb.id
  description              = "Admin API (/admin/*), for SSM port-forwarding"
}

resource "aws_iam_role" "bastion" {
  name               = "${var.project_name}-bastion"
  assume_role_policy = data.aws_iam_policy_document.ecs_instance_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "bastion_ssm" {
  role       = aws_iam_role.bastion.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "bastion" {
  name = "${var.project_name}-bastion"
  role = aws_iam_role.bastion.name
}

resource "aws_instance" "bastion" {
  count = var.enable_bastion ? 1 : 0

  ami                    = data.aws_ssm_parameter.ecs_ami.value
  instance_type          = "t4g.nano"
  subnet_id              = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.bastion.id]
  iam_instance_profile   = aws_iam_instance_profile.bastion.name

  tags = merge(var.tags, { Name = "${var.project_name}-bastion" })
}
