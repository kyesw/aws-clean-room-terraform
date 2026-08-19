variable "membership_id" {
  description = "Membership of the data provider publishing the budget."
  type        = string
}

variable "privacy_budget_type" {
  description = "DIFFERENTIAL_PRIVACY or ACCESS_BUDGET."
  type        = string
  default     = "DIFFERENTIAL_PRIVACY"

  validation {
    condition     = contains(["DIFFERENTIAL_PRIVACY", "ACCESS_BUDGET"], var.privacy_budget_type)
    error_message = "privacy_budget_type must be DIFFERENTIAL_PRIVACY or ACCESS_BUDGET."
  }
}

variable "auto_refresh" {
  description = <<-EOT
    CALENDAR_MONTH grants a fresh budget every month, which is right when new
    data arrives continuously. NONE is the safer choice when the same rows are
    queried repeatedly, because refreshing lets an attacker accumulate
    information about those rows across periods.
  EOT
  type        = string
  default     = "NONE"

  validation {
    condition     = contains(["CALENDAR_MONTH", "NONE"], var.auto_refresh)
    error_message = "auto_refresh must be CALENDAR_MONTH or NONE."
  }
}

variable "epsilon" {
  description = <<-EOT
    Total privacy budget for the refresh period, 1-20. Lower is more private and
    allows fewer queries. Required for DIFFERENTIAL_PRIVACY.
  EOT
  type        = number
  default     = null

  validation {
    condition     = var.epsilon == null || (coalesce(var.epsilon, 1) >= 1 && coalesce(var.epsilon, 1) <= 20)
    error_message = "epsilon must be between 1 and 20."
  }
}

variable "users_noise_per_query" {
  description = <<-EOT
    Noise added per query, expressed as a number of users, 10-100. Higher values
    consume less budget per query but reduce accuracy. Required for
    DIFFERENTIAL_PRIVACY.
  EOT
  type        = number
  default     = null

  validation {
    condition     = var.users_noise_per_query == null || (coalesce(var.users_noise_per_query, 10) >= 10 && coalesce(var.users_noise_per_query, 10) <= 100)
    error_message = "users_noise_per_query must be between 10 and 100."
  }
}

variable "resource_arn" {
  description = "Resource the budget applies to. Used with ACCESS_BUDGET."
  type        = string
  default     = null
}

variable "budget_parameters" {
  description = "Per-period access budgets. Used with ACCESS_BUDGET."
  type = list(object({
    type         = optional(string)
    budget       = optional(number)
    auto_refresh = optional(string)
  }))
  default = []
}

variable "tags" {
  description = "Tags applied to the privacy budget template."
  type        = map(string)
  default     = {}
}
