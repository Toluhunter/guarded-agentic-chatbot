resource "aws_s3_bucket" "knowledge" {
  bucket = "${var.project_name}-knowledge-${data.aws_caller_identity.current.account_id}"
  tags   = var.tags
}

resource "aws_s3_bucket_public_access_block" "knowledge" {
  bucket                  = aws_s3_bucket.knowledge.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "knowledge" {
  bucket = aws_s3_bucket.knowledge.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Seeds the bucket with example docs so a fresh deploy is demoable immediately.
resource "aws_s3_object" "sample_knowledge" {
  for_each = fileset("${path.module}/../../backend/sample_knowledge", "*.md")

  bucket = aws_s3_bucket.knowledge.id
  key    = "knowledge/${each.value}"
  source = "${path.module}/../../backend/sample_knowledge/${each.value}"
  etag   = filemd5("${path.module}/../../backend/sample_knowledge/${each.value}")
}
