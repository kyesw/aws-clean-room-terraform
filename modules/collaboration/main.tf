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
  # Payment configuration is flattened on the variables (one bool per cost
  # centre) but awscc wants a nested object per cost centre.
  #
  # Every cost centre is filled in explicitly, defaulting to false, because the
  # API always returns a fully populated object. Leaving a sub-attribute null
  # would read back as a permanent diff — and since `members` forces
  # replacement, that diff would replace the collaboration and destroy every
  # membership under it on the next apply.
  payment_inputs = concat(
    [var.creator_payment_configuration],
    [for m in var.members : m.payment_configuration],
  )

  payments = [for p in local.payment_inputs : {
    query_compute = {
      is_responsible = coalesce(try(p.query_compute_is_responsible, null), false)
    }
    job_compute = {
      is_responsible = coalesce(try(p.job_compute_is_responsible, null), false)
    }
    machine_learning = {
      model_training = {
        is_responsible = coalesce(try(p.model_training_is_responsible, null), false)
      }
      model_inference = {
        is_responsible = coalesce(try(p.model_inference_is_responsible, null), false)
      }
      synthetic_data_generation = {
        is_responsible = coalesce(try(p.synthetic_data_generation_is_responsible, null), false)
      }
    }
  }]

  # For the creator, null means "let the service decide" — a wholly null
  # optional+computed attribute keeps its prior value cleanly, so there is no
  # diff to worry about. Members are different: the service populates their
  # payment configuration whether or not it was supplied, so it is always sent.
  creator_payment = var.creator_payment_configuration == null ? null : local.payments[0]
  member_payments = slice(local.payments, 1, length(local.payments))

  tags = length(var.tags) > 0 ? [for k, v in var.tags : { key = k, value = v }] : null
}

resource "awscc_cleanrooms_collaboration" "this" {
  name        = var.name
  description = var.description

  creator_display_name     = var.creator_display_name
  creator_member_abilities = var.creator_member_abilities

  creator_ml_member_abilities = var.creator_ml_member_abilities == null ? null : {
    custom_ml_member_abilities = var.creator_ml_member_abilities
  }

  creator_payment_configuration = local.creator_payment

  # The member list is immutable in the API — adding or removing a member forces
  # the collaboration (and therefore every membership under it) to be recreated.
  members = [for i, m in var.members : {
    account_id       = m.account_id
    display_name     = m.display_name
    member_abilities = m.member_abilities

    ml_member_abilities = m.ml_member_abilities == null ? null : {
      custom_ml_member_abilities = m.ml_member_abilities
    }

    payment_configuration = local.member_payments[i]
  }]

  query_log_status   = var.query_log_status
  job_log_status     = var.job_log_status
  is_metrics_enabled = var.is_metrics_enabled
  analytics_engine   = var.analytics_engine

  allowed_result_regions     = var.allowed_result_regions
  auto_approved_change_types = var.auto_approved_change_types

  # Cryptographic Computing for Clean Rooms (C3R). Only set this when members
  # will encrypt their data client side with the C3R encryption client — it
  # cannot be added to an existing collaboration.
  data_encryption_metadata = var.data_encryption_metadata == null ? null : {
    allow_cleartext                             = var.data_encryption_metadata.allow_cleartext
    allow_duplicates                            = var.data_encryption_metadata.allow_duplicates
    allow_joins_on_columns_with_different_names = var.data_encryption_metadata.allow_joins_on_columns_with_different_names
    preserve_nulls                              = var.data_encryption_metadata.preserve_nulls
  }

  tags = local.tags

  lifecycle {
    # `members` is create-only, for two compounding reasons.
    #
    # First, the API treats the member list as immutable: any change replaces the
    # collaboration, which destroys every membership beneath it.
    #
    # Second, awscc cannot represent the service's computed values for optional
    # attributes nested inside a list (ml_member_abilities here), so this
    # attribute reports a diff on every plan even when nothing changed. Left
    # unmanaged that combination silently replaces a live collaboration on the
    # next routine apply.
    #
    # Consequence: edits to var.members are ignored after creation. To genuinely
    # change the roster, either raise a collaboration change request out of band
    # (see doc/gotchas.md) or force it deliberately:
    #
    #   terraform apply -replace=module.<name>.awscc_cleanrooms_collaboration.this
    ignore_changes = [members]
  }
}
