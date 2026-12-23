# Fix P2 - network detection: soc-01, VPC Flow Logs, Traffic Mirroring.
# Purely additive: nothing here changes or removes web-01, the trail, or Fix P1.

# --- soc-01: the SOC workstation ---------------------------------------

resource "aws_security_group" "soc" {
  name        = "soc-01-sg"
  description = "SOC workstation: admin access, Wazuh dashboard, mirrored traffic from web-01"
  vpc_id      = data.aws_vpc.default.id

  tags = { Name = "soc-01-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "soc_ssh_defender" {
  security_group_id = aws_security_group.soc.id
  description       = "SSH from the defender workstation"
  cidr_ipv4         = var.defender_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_ingress_rule" "soc_ssh_instance_connect" {
  security_group_id = aws_security_group.soc.id
  description       = "Browser SSH through EC2 Instance Connect"
  prefix_list_id    = data.aws_ec2_managed_prefix_list.instance_connect.id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_ingress_rule" "soc_https" {
  security_group_id = aws_security_group.soc.id
  description       = "Wazuh dashboard"
  cidr_ipv4         = var.defender_cidr
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "soc_vxlan_mirror" {
  security_group_id            = aws_security_group.soc.id
  description                  = "Mirrored traffic from web-01 (VXLAN)"
  referenced_security_group_id = aws_security_group.web.id
  ip_protocol                  = "udp"
  from_port                    = 4789
  to_port                      = 4789
}

resource "aws_vpc_security_group_ingress_rule" "soc_wazuh_agent" {
  security_group_id            = aws_security_group.soc.id
  description                  = "Wazuh agent on web-01"
  referenced_security_group_id = aws_security_group.web.id
  ip_protocol                  = "tcp"
  from_port                    = 1514
  to_port                      = 1515
}

resource "aws_vpc_security_group_egress_rule" "soc" {
  security_group_id = aws_security_group.soc.id
  description       = "Outbound access for package installation and Docker pulls"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_instance" "soc" {
  ami                         = nonsensitive(data.aws_ssm_parameter.ubuntu.value)
  instance_type               = "m7i-flex.large"
  subnet_id                   = local.web_subnet_id
  vpc_security_group_ids      = [aws_security_group.soc.id]
  associate_public_ip_address = true
  key_name                    = aws_key_pair.atlas.key_name

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 40
    encrypted             = true
    delete_on_termination = true
    tags                  = { Name = "soc-01-root", Projet = "atelier-c5" }
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  # Wazuh (Docker) and Suricata are installed by hand over SSH afterwards.
  tags = { Name = "soc-01" }

  lifecycle {
    ignore_changes = [ami]
  }
}

# --- VPC Flow Logs on web-01 --------------------------------------------

resource "aws_cloudwatch_log_group" "flow_logs" {
  name              = "/atlas/flowlogs"
  retention_in_days = 1
}

data "aws_iam_policy_document" "flow_logs_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "flow_logs" {
  name               = "atlas-flow-logs-role"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_trust.json
  tags               = { Projet = "atelier-c5" }
}

resource "aws_iam_role_policy" "flow_logs" {
  name = "atlas-flow-logs-policy"
  role = aws_iam_role.flow_logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogGroups",
          "logs:DescribeLogStreams"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_flow_log" "web" {
  eni_id                   = aws_instance.web.primary_network_interface_id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_logs.arn
  iam_role_arn             = aws_iam_role.flow_logs.arn
  max_aggregation_interval = 60

  tags = { Name = "web-01-flowlog", Projet = "atelier-c5" }
}

# --- Traffic Mirroring: copy web-01's traffic to soc-01 -----------------

resource "aws_ec2_traffic_mirror_target" "soc" {
  description          = "soc-01 network interface"
  network_interface_id = aws_instance.soc.primary_network_interface_id
}

resource "aws_ec2_traffic_mirror_filter" "atlas" {
  description = "atlas-filtre"
}

# Rule 50: exclude traffic between web-01 and soc-01 itself (otherwise the
# Wazuh agent's own traffic to soc-01 would be mirrored back to itself).
resource "aws_ec2_traffic_mirror_filter_rule" "inbound_exclude_soc" {
  description              = "Exclude traffic from soc-01"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.atlas.id
  traffic_direction        = "ingress"
  rule_number              = 50
  rule_action              = "reject"
  source_cidr_block        = "${aws_instance.soc.private_ip}/32"
  destination_cidr_block   = "0.0.0.0/0"
}

resource "aws_ec2_traffic_mirror_filter_rule" "inbound_accept_all" {
  description              = "Accept all other inbound traffic"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.atlas.id
  traffic_direction        = "ingress"
  rule_number              = 100
  rule_action              = "accept"
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
}

resource "aws_ec2_traffic_mirror_filter_rule" "outbound_exclude_soc" {
  description              = "Exclude traffic to soc-01"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.atlas.id
  traffic_direction        = "egress"
  rule_number              = 50
  rule_action              = "reject"
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "${aws_instance.soc.private_ip}/32"
}

resource "aws_ec2_traffic_mirror_filter_rule" "outbound_accept_all" {
  description              = "Accept all other outbound traffic"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.atlas.id
  traffic_direction        = "egress"
  rule_number              = 100
  rule_action              = "accept"
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
}

resource "aws_ec2_traffic_mirror_session" "web" {
  description              = "Mirror web-01 traffic to soc-01"
  network_interface_id     = aws_instance.web.primary_network_interface_id
  traffic_mirror_target_id = aws_ec2_traffic_mirror_target.soc.id
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.atlas.id
  session_number           = 1
}