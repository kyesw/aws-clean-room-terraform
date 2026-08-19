terraform {
  required_version = ">= 1.6"
  required_providers {
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.90"
    }
  }
}

locals {
  tags = length(var.tags) > 0 ? [for k, v in var.tags : { key = k, value = v }] : null
}

# A differential privacy protected table stays unqueryable until the data
# provider publishes this template into the collaboration. One template covers
# every DP protected table that member contributes.
resource "awscc_cleanrooms_privacy_budget_template" "this" {
  membership_identifier = var.membership_id

  privacy_budget_type = var.privacy_budget_type
  auto_refresh        = var.auto_refresh

  parameters = {
    # Differential privacy: total budget, and how much noise each query adds.
    # A smaller epsilon is more private but permits fewer queries; a larger
    # noise value stretches the budget at the cost of accuracy.
    epsilon               = var.epsilon
    users_noise_per_query = var.users_noise_per_query

    # Access budget: caps how many times a specific resource may be accessed.
    resource_arn = var.resource_arn
    budget_parameters = length(var.budget_parameters) == 0 ? null : [
      for b in var.budget_parameters : {
        type         = b.type
        budget       = b.budget
        auto_refresh = b.auto_refresh
      }
    ]
  }

  tags = local.tags
}
