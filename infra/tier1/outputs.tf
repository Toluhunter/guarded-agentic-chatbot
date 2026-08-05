output "alb_dns_name" {
  description = "Point a browser here once the ECS service is running (or a domain's CNAME at it)."
  value       = aws_lb.main.dns_name
}

output "ecr_app_repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "ecs_cluster_name" {
  value = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  value = aws_ecs_service.app.name
}

output "ecr_phoenix_repository_url" {
  value = aws_ecr_repository.phoenix.repository_url
}

output "ecr_push_hint" {
  value = "Build & push both images to the repos above, then re-apply with -var container_image=<app_image_uri> -var phoenix_image=<phoenix_image_uri> to start both services."
}

output "internal_alb_dns_name" {
  description = "Internal only. Tunnel to it via the bastion (see README) to reach Phoenix or the admin API."
  value       = aws_lb.internal.dns_name
}

output "bastion_instance_id" {
  description = "SSM target for port-forwarding to RDS/ElastiCache/Phoenix, e.g. aws ssm start-session --target <this> ... Null unless enable_bastion is true."
  value       = var.enable_bastion ? aws_instance.bastion[0].id : null
}

output "s3_knowledge_bucket" {
  value = aws_s3_bucket.knowledge.bucket
}

output "rds_endpoint" {
  value = aws_db_instance.main.address
}

output "elasticache_endpoint" {
  value = aws_elasticache_replication_group.main.primary_endpoint_address
}

output "admin_api_key" {
  description = "Bearer token for POST /admin/ingest. Retrieve with: terraform output -raw admin_api_key"
  value       = random_password.admin_api_key.result
  sensitive   = true
}

output "ecr_loadtest_repository_url" {
  value = aws_ecr_repository.loadtest.repository_url
}

output "loadtest_task_definition_family" {
  value = aws_ecs_task_definition.loadtest.family
}

output "loadtest_security_group_id" {
  value = aws_security_group.loadtest.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}
