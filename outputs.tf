output "web_public_ip" {
  value = aws_instance.web.public_ip
}

output "web_instance_id" {
  value = aws_instance.web.id
}

output "clients_bucket" {
  value = aws_s3_bucket.clients.id
}

output "initial_logs_bucket" {
  value = aws_s3_bucket.initial_logs.id
}

output "trail_name" {
  value = aws_cloudtrail.atlas.name
}

output "resource_group" {
  value = aws_resourcegroups_group.lab.name
}
output "protected_logs_bucket" {
  value = aws_s3_bucket.logs.id
}

output "alert_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "alert_rule" {
  value = aws_cloudwatch_event_rule.trail_changes.name
}

output "soc_public_ip" {
  value = aws_instance.soc.public_ip
}

output "soc_private_ip" {
  value = aws_instance.soc.private_ip
}