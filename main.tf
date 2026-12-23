# Network and access rules

# Reuse the existing default VPC. Terraform will not own or delete this VPC.
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

locals {
  # Sorting keeps the subnet choice consistent between runs.
  web_subnet_id = sort(data.aws_subnets.default.ids)[0]
  access_cidrs  = toset([var.defender_cidr])
}

data "aws_ec2_managed_prefix_list" "instance_connect" {
  name = "com.amazonaws.${var.region}.ec2-instance-connect"
}

resource "aws_security_group" "web" {
  name        = "web-01-sg"
  description = "Atlas web server: SSH and HTTP from the lab workstations"
  vpc_id      = data.aws_vpc.default.id

  tags = { Name = "web-01-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "ssh" {
  for_each = local.access_cidrs

  security_group_id = aws_security_group.web.id
  description       = "SSH from a lab workstation"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  for_each = local.access_cidrs

  security_group_id = aws_security_group.web.id
  description       = "HTTP from a lab workstation"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "instance_connect" {
  security_group_id = aws_security_group.web.id
  description       = "Browser SSH through EC2 Instance Connect"
  prefix_list_id    = data.aws_ec2_managed_prefix_list.instance_connect.id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_egress_rule" "web" {
  security_group_id = aws_security_group.web.id
  description       = "Outbound access for package installation and the lab"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# Ubuntu web server

# Canonical publishes the current Ubuntu 24.04 x86_64 AMI for each region.
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_key_pair" "atlas" {
  key_name   = "atlas-key"
  public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
}

resource "aws_instance" "web" {
  ami                         = nonsensitive(data.aws_ssm_parameter.ubuntu.value)
  instance_type               = "t3.micro"
  subnet_id                   = local.web_subnet_id
  vpc_security_group_ids      = [aws_security_group.web.id]
  associate_public_ip_address = true
  key_name                    = aws_key_pair.atlas.key_name

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 8
    encrypted             = true
    delete_on_termination = true
    tags                  = { Name = "web-01-root", Projet = "atelier-c5" }
  }

  # Avoid surplus CPU-credit charges on this small lab instance.
  credit_specification {
    cpu_credits = "standard"
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  # Install nginx yourself after deployment; there is no hidden bootstrap script.
  tags = { Name = "web-01" }

  lifecycle {
    # A newer Ubuntu AMI must not replace the machine during later lab phases.
    ignore_changes = [ami]
  }
}

# Private S3 storage

resource "aws_s3_bucket" "clients" {
  bucket        = "atlas-clients-export-${var.suffix}"
  force_destroy = false
}

resource "aws_s3_bucket_public_access_block" "clients" {
  bucket                  = aws_s3_bucket.clients.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "clients" {
  bucket = aws_s3_bucket.clients.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Initial trail storage. The protected atlas-logs bucket comes in Fix P1.
resource "aws_s3_bucket" "initial_logs" {
  bucket        = "atlas-trail-initial-${var.suffix}"
  force_destroy = false
}

resource "aws_s3_bucket_public_access_block" "initial_logs" {
  bucket                  = aws_s3_bucket.initial_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "initial_logs" {
  bucket = aws_s3_bucket.initial_logs.id

  rule {
    apply_server_side_encryption_by_default {
      # No customer-managed KMS key is needed for this workshop.
      sse_algorithm = "AES256"
    }
  }
}

# CloudTrail - upgraded for Fix P1

locals {
  trail_name = "atlas-trail"
  trail_arn  = "arn:aws:cloudtrail:${var.region}:${var.expected_account_id}:trail/${local.trail_name}"
}

resource "aws_s3_bucket_policy" "initial_logs" {
  bucket = aws_s3_bucket.initial_logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AWSCloudTrailAclCheck"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = aws_s3_bucket.initial_logs.arn
        Condition = { StringEquals = { "aws:SourceArn" = local.trail_arn } }
      },
      {
        Sid       = "AWSCloudTrailWrite"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.initial_logs.arn}/AWSLogs/${var.expected_account_id}/*"
        Condition = {
          StringEquals = {
            "aws:SourceArn" = local.trail_arn
            "s3:x-amz-acl"  = "bucket-owner-full-control"
          }
        }
      }
    ]
  })
}

resource "aws_cloudtrail" "atlas" {
  name                          = local.trail_name
  s3_bucket_name                = aws_s3_bucket.logs.id
  enable_logging                = true
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true

  advanced_event_selector {
    name = "Management events"

    field_selector {
      field  = "eventCategory"
      equals = ["Management"]
    }
  }

  # Only customer objects: avoid recording reads of the log bucket itself.
  advanced_event_selector {
    name = "Customer bucket object events"

    field_selector {
      field  = "eventCategory"
      equals = ["Data"]
    }

    field_selector {
      field  = "resources.type"
      equals = ["AWS::S3::Object"]
    }

    field_selector {
      field       = "resources.ARN"
      starts_with = ["${aws_s3_bucket.clients.arn}/"]
    }
  }

  depends_on = [
    aws_s3_bucket_policy.logs,
    aws_s3_bucket_object_lock_configuration.logs,
    aws_s3_bucket_server_side_encryption_configuration.logs
  ]
}

# Budget alerts

resource "aws_budgets_budget" "lab" {
  name         = "atlas-monthly-5-usd"
  budget_type  = "COST"
  limit_amount = "5"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Show consumption even when AWS promotional credits cover the charges.
  cost_types {
    include_credit = false
    include_refund = false
  }

  # Whole-account budget: email alerts above $4 and $5; no automatic shutdown.
  dynamic "notification" {
    for_each = [80, 100]

    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [var.budget_email]
    }
  }
}

# Logical resource grouping

# Optional in AWS, but useful as one console view of tagged regional resources.
resource "aws_resourcegroups_group" "lab" {
  name        = "atlas-retail-lab"
  description = "Atlas Retail lab resources in Paris"

  resource_query {
    type = "TAG_FILTERS_1_0"
    query = jsonencode({
      ResourceTypeFilters = ["AWS::AllSupported"]
      TagFilters = [
        { Key = "Projet", Values = ["atelier-c5"] }
      ]
    })
  }
}
