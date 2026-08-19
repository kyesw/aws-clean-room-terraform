terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  bucket_name = coalesce(var.bucket_name, "${var.name_prefix}-data-${local.account_id}")
  # Known during plan, unlike kms_key_arn itself, so it is safe to drive counts
  # and to keep the plan free of "known after apply" noise.
  kms_enabled = var.create_kms_key || var.kms_key_arn != null
  kms_key_arn = var.create_kms_key ? aws_kms_key.this[0].arn : var.kms_key_arn

  # Length depends only on static config; the element may be unknown.
  kms_key_arns = local.kms_enabled ? [local.kms_key_arn] : []

  serdes = {
    parquet = {
      classification = "parquet"
      skip_header    = false
      input_format   = "org.apache.hadoop.mapred.FileInputFormat"
      output_format  = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"
      library        = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
      parameters     = {}
    }

    # OpenCSVSerde handles quoted fields, but it reads EVERY column as a string
    # regardless of the type declared in the catalog. Clean Rooms SQL coerces, so
    # this is fine for analytics tables.
    csv = {
      classification = "csv"
      skip_header    = true
      input_format   = "org.apache.hadoop.mapred.TextInputFormat"
      output_format  = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"
      library        = "org.apache.hadoop.hive.serde2.OpenCSVSerde"
      parameters = {
        "separatorChar" = ","
        "quoteChar"     = "\""
      }
    }

    # Same CSV files, but LazySimpleSerDe, which honours the declared column
    # types. Needed by Clean Rooms ML: it resolves types through the SerDe, so an
    # OpenCSVSerde table fails CreateAudienceModel with
    #
    #   InvalidSchema: Invalid datatype for TIMESTAMP columns ... 'event_ts'
    #   (string) must be long, timestamp, or integer
    #
    # even though the Glue column really is declared bigint. The trade-off is no
    # quote handling: a value containing the delimiter will split. Use this for
    # ML training tables, csv for anything with free text.
    csv_typed = {
      classification = "csv"
      skip_header    = true
      input_format   = "org.apache.hadoop.mapred.TextInputFormat"
      output_format  = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"
      library        = "org.apache.hadoop.hive.serde2.lazy.LazySimpleSerDe"
      parameters = {
        "field.delim"          = ","
        "serialization.format" = ","
      }
    }
  }

  # One S3 prefix per table, defaulting to the table name. Clean Rooms requires a
  # table location to be a prefix, never a single object, so two tables cannot
  # share one prefix — the reader would see both files as one table.
  tables = {
    for k, t in var.tables : k => merge(t, {
      prefix = trim(coalesce(t.data_prefix, k), "/")
      serde  = local.serdes[t.data_format]
    })
  }
}

# ---------------------------------------------------------------------------
# Storage
# ---------------------------------------------------------------------------
resource "aws_kms_key" "this" {
  count = var.create_kms_key ? 1 : 0

  description             = "Encrypts Clean Rooms source data for ${var.name_prefix}"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  tags                    = var.tags
}

resource "aws_kms_alias" "this" {
  count = var.create_kms_key ? 1 : 0

  name          = "alias/${var.name_prefix}-clean-rooms-data"
  target_key_id = aws_kms_key.this[0].key_id
}

resource "aws_s3_bucket" "this" {
  bucket = local.bucket_name
  tags   = var.tags

  # Versioning is on, so a plain destroy fails with BucketNotEmpty once any
  # object exists. Safe for sample data; leave false for anything real.
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = local.kms_enabled ? "aws:kms" : "AES256"
      kms_master_key_id = local.kms_key_arn
    }
    bucket_key_enabled = local.kms_enabled
  }
}

# ---------------------------------------------------------------------------
# Glue Data Catalog
# ---------------------------------------------------------------------------
resource "aws_glue_catalog_database" "this" {
  name        = var.database_name
  description = "Source tables shared into AWS Clean Rooms collaborations"
  tags        = var.tags
}

resource "aws_glue_catalog_table" "this" {
  for_each = local.tables

  name          = each.key
  database_name = aws_glue_catalog_database.this.name
  table_type    = "EXTERNAL_TABLE"

  # classification is what Clean Rooms reads to determine the data format. Without
  # it a query fails with "Invalid Glue table type 'null' for table: <name>",
  # which sounds like TableType but is not.
  parameters = merge(
    {
      EXTERNAL = "TRUE"
      # The SerDe decides this, not data_format: csv and csv_typed are both read
      # as "csv" by Clean Rooms, they differ only in which SerDe parses them.
      classification = each.value.serde.classification
    },
    each.value.serde.skip_header ? { "skip.header.line.count" = "1" } : {},
  )

  storage_descriptor {
    location      = "s3://${local.bucket_name}/${each.value.prefix}/"
    input_format  = each.value.serde.input_format
    output_format = each.value.serde.output_format

    ser_de_info {
      serialization_library = each.value.serde.library
      parameters            = each.value.serde.parameters
    }

    dynamic "columns" {
      for_each = each.value.columns

      content {
        name = columns.value.name
        type = columns.value.type
      }
    }
  }

  dynamic "partition_keys" {
    for_each = each.value.partition_keys

    content {
      name = partition_keys.value.name
      type = partition_keys.value.type
    }
  }
}

# ---------------------------------------------------------------------------
# Lake Formation
#
# Only needed when the Glue database is governed by Lake Formation rather than
# by IAM alone. When enabled, the table access role additionally needs
# lakeformation:GetDataAccess, which modules/table-access-role grants.
# ---------------------------------------------------------------------------
resource "aws_lakeformation_resource" "this" {
  count = var.enable_lake_formation ? 1 : 0

  arn                     = aws_s3_bucket.this.arn
  use_service_linked_role = true
}

resource "aws_lakeformation_permissions" "table_access" {
  for_each = var.enable_lake_formation ? {
    for pair in setproduct(keys(var.lake_formation_principals), keys(local.tables)) :
    "${pair[0]}/${pair[1]}" => { principal = var.lake_formation_principals[pair[0]], table = pair[1] }
  } : {}

  principal   = each.value.principal
  permissions = ["SELECT", "DESCRIBE"]

  table_with_columns {
    database_name = aws_glue_catalog_database.this.name
    name          = each.value.table
    column_names  = [for c in local.tables[each.value.table].columns : c.name]
  }

  depends_on = [aws_lakeformation_resource.this]
}
