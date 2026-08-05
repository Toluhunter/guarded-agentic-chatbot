# pgvector extension is created by the app on startup (backend/app/services/vectorstore.py), no parameter group changes needed.

resource "aws_security_group" "aurora" {
  name        = "${var.project_name}-aurora"
  description = "Aurora Serverless v2 - reachable only from ECS instances"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "Postgres from ECS instances only"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.ecs_instances.id]
  }

  ingress {
    description     = "Postgres from the bastion, for SSM port-forwarding"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.project_name}-aurora-sg" })
}

resource "aws_db_subnet_group" "main" {
  name       = "${var.project_name}-rds"
  subnet_ids = aws_subnet.private[*].id
  tags       = var.tags
}

resource "aws_db_instance" "main" {
  identifier     = "${var.project_name}-rds"
  engine         = "postgres"
  engine_version = "16"
  instance_class = var.rds_instance_type
  multi_az       = true

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "guardedchatbot"
  username = "ragadmin"
  port     = 5432

  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.aurora.id]

  skip_final_snapshot = true # no data here worth preserving across a teardown; reconsider for a real workload

  tags = var.tags
}
