# Databricks notebook source
# MAGIC %md
# MAGIC # R Notebook — Environment Variable Demo
# MAGIC This notebook shows how to read environment variables set via
# MAGIC `spark_env_vars` in the DAB job definition.

# Read environment variables injected by the job cluster
catalog  <- Sys.getenv("CATALOG",  unset = "main")
schema   <- Sys.getenv("SCHEMA",   unset = "default")
mtm_date <- Sys.getenv("PARAM_MTM_DATE", unset = NA)

cat(sprintf("CATALOG      = %s\n", catalog))
cat(sprintf("SCHEMA       = %s\n", schema))
cat(sprintf("PARAM_MTM_DATE = %s\n", mtm_date))

# You can also set env vars at runtime (process-level only):
# Sys.setenv(MY_RUNTIME_VAR = "some_value")
# val <- Sys.getenv("MY_RUNTIME_VAR")

library(SparkR)
sparkR.session()

df <- sql(sprintf(
  "SELECT current_catalog() AS catalog, current_schema() AS schema, '%s' AS mtm_date",
  mtm_date
))
display(df)
