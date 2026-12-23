variable "aws_profile" {
  description = "Your saved AWS CLI login."
  type        = string
  default     = "atlas-admin"
}

variable "region" {
  description = "Paris, as required by the workshop."
  type        = string
  default     = "eu-west-3"
}

variable "expected_account_id" {
  description = "The 12-digit AWS sandbox account ID. The provider refuses other accounts."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.expected_account_id))
    error_message = "Set expected_account_id to your 12-digit AWS account ID."
  }
}

variable "suffix" {
  description = "Six lowercase letters/digits for globally unique bucket names."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{6}$", var.suffix))
    error_message = "Use six lowercase letters or digits."
  }
}

variable "defender_cidr" {
  description = "Your current public IPv4 address followed by /32."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.defender_cidr)) && endswith(var.defender_cidr, "/32")
    error_message = "Use one public IPv4 address followed by /32."
  }
}

variable "ssh_public_key_path" {
  description = "Public SSH key; its matching private key stays on your PC."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "budget_email" {
  description = "Email address for the monthly budget alerts."
  type        = string
  sensitive   = true
}
