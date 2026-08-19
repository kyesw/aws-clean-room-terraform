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

  synthetic = var.synthetic_data == null ? null : {
    ml_synthetic_data_parameters = {
      epsilon                               = var.synthetic_data.epsilon
      max_membership_inference_attack_score = var.synthetic_data.max_membership_inference_attack_score

      column_classification = length(var.synthetic_data.column_mapping) == 0 ? null : {
        column_mapping = [for c in var.synthetic_data.column_mapping : {
          column_name         = c.column_name
          column_type         = c.column_type
          is_predictive_value = c.is_predictive_value
        }]
      }
    }
  }
}

resource "awscc_cleanrooms_analysis_template" "this" {
  membership_identifier = var.membership_id
  name                  = var.name
  description           = var.description
  format                = var.format

  # Either inline SQL text, or PySpark artifacts already staged in S3. The
  # artifacts variant also needs a role Clean Rooms can use to fetch them.
  source = var.sql_text != null ? {
    text      = var.sql_text
    artifacts = null
    } : {
    text = null
    artifacts = {
      role_arn = var.pyspark.role_arn

      entry_point = {
        location = {
          bucket = var.pyspark.entry_point.bucket
          key    = var.pyspark.entry_point.key
        }
      }

      additional_artifacts = length(var.pyspark.additional_artifacts) == 0 ? null : [
        for a in var.pyspark.additional_artifacts : {
          location = {
            bucket = a.bucket
            key    = a.key
          }
        }
      ]
    }
  }

  # Parameters are referenced as :name in SQL. Data providers reviewing the
  # template see the parameter list, so keep names meaningful.
  analysis_parameters = length(var.parameters) == 0 ? null : [
    for p in var.parameters : {
      name          = p.name
      type          = p.type
      default_value = p.default_value
    }
  ]

  # DETAILED error messages can echo underlying data. Keep it unset (or BASIC)
  # outside development environments.
  error_message_configuration = var.error_message_detail == null ? null : {
    type = var.error_message_detail
  }

  synthetic_data_parameters = local.synthetic

  tags = local.tags
}
