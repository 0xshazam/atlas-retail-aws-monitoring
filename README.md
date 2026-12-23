# Surveillance et détection sur AWS, Atlas Retail

An AWS monitoring and detection project. Terraform provisions two EC2 instances, CloudTrail with protected S3 log storage, and an EventBridge rule that sends CloudTrail change alerts by SNS email. Wazuh brings S3 audit logs, SSH authentication logs, and Suricata alerts together for investigation.

## Monitoring architecture

![Atlas Retail monitoring architecture with CloudTrail, S3, the VPC, Wazuh, Suricata and CloudWatch Logs](docs/monitoring-architecture.svg)

Dashed lines show the Terraform-defined network paths. The original exercise did not verify those paths end to end.

## How the Terraform files fit together

| Phase | File | What it adds |
| --- | --- | --- |
| Base infrastructure | [main.tf](main.tf) | The web EC2 instance and its security group, S3 buckets, and the CloudTrail trail. |
| P1 — Audit and alerting | [fix-p1.tf](fix-p1.tf) | A protected S3 destination for CloudTrail logs and an EventBridge rule that sends trail change alerts by SNS email. |
| P2 — Network monitoring | [fix-p2.tf](fix-p2.tf) | The SOC EC2 instance, VPC Flow Logs to CloudWatch Logs, and Traffic Mirroring from the web host to the SOC host. |
| P3 — Wazuh integration | [fix-p3.tf](fix-p3.tf) | A scoped IAM reader so the Wazuh manager can pull CloudTrail logs from the protected S3 bucket. |

Terraform loads the files together in one plan. Wazuh and Suricata are configured on the hosts after provisioning.

## What was verified

| Signal | Observed result |
| --- | --- |
| CloudTrail logging change | A controlled `StopLogging` test produced an SNS email through EventBridge. The email contained the API action and its UTC timestamp. |
| AWS activity | Wazuh ingested delivered CloudTrail logs and surfaced IAM user creation events. |
| Host and network activity | Wazuh showed repeated SSH authentication failures and Suricata alerts. |

### Verified CloudTrail email alert

![Verified CloudTrail StopLogging event routed through EventBridge and Amazon SNS to email](docs/cloudtrail-email-alert.svg)

## 1. Prepare your account

- Use a dedicated AWS sandbox account, Terraform 1.5+, AWS CLI v2, and an SSH key pair. The configuration uses your existing default VPC and a default subnet. The default region is `eu-west-3` (Paris).
- Check that the region and subnet support the configured EC2 types (`t3.micro` and `m7i-flex.large`) and Traffic Mirroring. EC2, logs, and traffic mirroring can incur charges. The AWS budget sends alerts and does not stop resources.
- Use an authenticated AWS CLI profile with permissions to provision the resources in the Terraform plan, an email address you control, and your public IPv4 address.

From the project folder in PowerShell:

```powershell
Copy-Item terraform.tfvars.example terraform.tfvars
```

Replace the example values in `terraform.tfvars`. Verify the profile and account before planning (replace `YOUR_AWS_PROFILE`):

```powershell
aws sts get-caller-identity --profile YOUR_AWS_PROFILE --query Account --output text
```

Set `expected_account_id` to that account ID. Set `defender_cidr` to your public IPv4 followed by `/32`, and set `ssh_public_key_path` to your public key file. Keep your private variables and Terraform state local.

## 2. Provision and finish setup

```powershell
terraform init
terraform fmt -check
terraform validate
terraform plan
```

Review the plan for your sandbox account, then run `terraform apply` and confirm the SNS email subscription. Use `terraform output` to find the web and SOC hosts and the protected S3 bucket.

| Host | Manual setup |
| --- | --- |
| `web-01` | Install nginx and enroll a Wazuh agent. Configure collection of `/var/log/auth.log` and, optionally, nginx access logs. |
| `soc-01` | Deploy the Wazuh single-node Docker stack and install Suricata. Enable EVE JSON on the interface receiving mirrored traffic. Make `/var/log/suricata/eve.json` available read-only to the Wazuh manager and add it as a JSON log source. Configure the manager's `aws-s3` module to read CloudTrail from the protected bucket using the scoped IAM reader. |

The original project used Wazuh 4.14.10. Use matching Wazuh components and follow the installation and integration docs for the version you deploy. Keep the SOC dashboard limited to your admin IP and store any integration credentials outside Git.

[Wazuh on Docker](https://documentation.wazuh.com/current/deployment-options/docker/wazuh-container.html) · [CloudTrail ingestion](https://documentation.wazuh.com/current/cloud-security/amazon/services/supported-services/cloudtrail.html) · [Suricata JSON and VXLAN settings](https://docs.suricata.io/en/latest/configuration/suricata-yaml.html)

## 3. Verify the signals

- Check that the trail is logging and that its log objects arrive in the protected S3 bucket. Find an AWS management event in Wazuh and match its event name and UTC timestamp to the source record.
- Confirm `web-01` is active in Wazuh. Check that a test SSH login appears, then confirm that Suricata EVE events reach the manager.
- Check that the SNS subscription is confirmed. Use [EventBridge's pattern tester](https://docs.aws.amazon.com/cli/latest/reference/events/test-event-pattern.html) with a sample `StopLogging` event to verify matching while leaving logging enabled. The earlier live test established email delivery.

## 4. Clean up

Remove any access keys you created manually for the Wazuh reader. The managed buckets must be empty before they can be deleted. For the protected log bucket, stop incoming delivery before emptying it and wait for the one-day Governance retention on existing log versions to expire. Remove object versions and delete markers, then run `terraform destroy` and verify the lab resources are gone. Keep the Terraform state until teardown is complete.
