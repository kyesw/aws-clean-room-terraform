"""PySpark job for the Clean Rooms collaboration.

Clean Rooms invokes entrypoint(spark, tables, output_location). Tables arrive as
Spark DataFrames keyed by *configured table association name* — so the keys here
must match the keys of var.configured_tables on each side. The job never sees a
bucket, a path, or a credential for either party's data.

Written against the real sample schema:
    customers     user_id, segment, country, signup_date, loyalty_tier
    transactions  user_id, order_id, order_date, amount, category
"""

from pyspark.sql import functions as F

# Mirrors the aggregation rules' output_constraints. Enforced by the service
# regardless; repeated here so the job's own output is consistent with it.
MIN_USERS = 2


def entrypoint(spark, tables, output_location):
    customers = tables["customers"]
    transactions = tables["transactions"]

    # The only column the two sides share. Neither party sees the other's rows —
    # only the aggregate that survives both analysis rules.
    joined = transactions.join(customers, on="user_id", how="inner")

    by_segment = (
        joined.withColumn("order_day", F.to_date("order_date"))
        .groupBy("order_day", "segment")
        .agg(
            F.countDistinct("user_id").alias("unique_users"),
            F.sum("amount").alias("revenue"),
            F.avg("amount").alias("avg_order_value"),
        )
        .filter(F.col("unique_users") >= MIN_USERS)
        .orderBy("order_day", "segment")
    )

    by_segment.write.mode("overwrite").parquet(f"{output_location}/revenue_by_segment")
