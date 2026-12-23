# Fix P3 - read-only SIEM identity for Wazuh's aws-s3 module.
# Additive only. Create its access key by hand in the console (Security
# credentials -> Create access key -> Third-party service) so the secret
# is never stored in Terraform state.

resource "aws_iam_user" "wazuh_reader" {
  name          = "wazuh-reader"
  force_destroy = false
  tags          = { Projet = "atelier-c5" }
}

resource "aws_iam_user_policy" "wazuh_reader" {
  name = "lecture-logs"
  user = aws_iam_user.wazuh_reader.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["s3:GetObject", "s3:ListBucket"]
        Resource = [
          aws_s3_bucket.logs.arn,
          "${aws_s3_bucket.logs.arn}/*"
        ]
      }
    ]
  })
}