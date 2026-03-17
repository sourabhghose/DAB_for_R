# DAB_for_R

Databricks Asset Bundle that demonstrates two common patterns for R-based workflows:

1. **Running `.sql` files as SQL file tasks** (not notebooks)
2. **Setting environment variables** for R code running on Databricks clusters

## Problem: `.sql` files auto-converted to notebooks

When you use `notebook_task` with a `.sql` path, Databricks treats the file as a
SQL notebook. The file gets imported into the workspace as a notebook object and
loses its `.sql` extension.

### Solution: use `sql_task` instead of `notebook_task`

```yaml
tasks:
  - task_key: run_gas_sql
    sql_task:
      file:
        path: /Workspace/.../gas.sql
        source: WORKSPACE
      warehouse_id: <warehouse-id>
```

This tells the job to execute the file directly on a SQL warehouse. The `.sql`
file stays as a workspace file — it is never converted into a notebook.

**Key differences:**

| Aspect             | `notebook_task` with `.sql`      | `sql_task.file`                  |
|--------------------|----------------------------------|----------------------------------|
| File type          | Converted to SQL notebook        | Remains `.sql` workspace file    |
| Execution engine   | Cluster (notebook runner)        | SQL Warehouse                    |
| Parameterisation   | `base_parameters` / widgets      | Jinja `{{ param }}` syntax       |

## Setting environment variables in R

Environment variables are set on the **job cluster** via `spark_env_vars` in the
bundle YAML, then read in R with `Sys.getenv()`.

### 1. Define in bundle YAML (`resources/jobs.yml`)

```yaml
new_cluster:
  spark_env_vars:
    CATALOG: ${var.catalog}
    SCHEMA: ${var.schema}
    PARAM_MTM_DATE: ${var.param_mtm_date}
```

### 2. Read in R code

```r
catalog  <- Sys.getenv("CATALOG",  unset = "main")
schema   <- Sys.getenv("SCHEMA",   unset = "default")
mtm_date <- Sys.getenv("PARAM_MTM_DATE", unset = NA)
```

### 3. (Optional) Set at runtime

```r
Sys.setenv(MY_VAR = "value")
Sys.getenv("MY_VAR")
```

Runtime `Sys.setenv` only affects the current R process. For deployment-level
configuration, always use `spark_env_vars`.

## Project structure

```
DAB_for_R/
├── databricks.yml          # Bundle config + variables + targets
├── gas.sql                 # SQL file executed via sql_task (stays as .sql)
├── resources/
│   └── jobs.yml            # Job definitions (SQL file task + R notebook task)
├── src/
│   └── r_main.r            # R notebook showing env-var usage
└── README.md
```

## Prerequisites

- [Databricks CLI](https://docs.databricks.com/dev-tools/cli/install.html) >= v0.230
- A Databricks profile named `DEFAULT` configured (`databricks auth login --profile DEFAULT`)
- A running SQL warehouse (default: `Shared Endpoint`)

## Deploy and run

```bash
# Validate the bundle
databricks bundle validate -t dev

# Deploy to workspace
databricks bundle deploy -t dev

# Run the SQL file job
databricks bundle run gas_sql_job -t dev

# Run the R notebook job
databricks bundle run r_notebook_job -t dev
```

## Customising variables

Override variables per-target in `databricks.yml` or at deploy time:

```bash
databricks bundle deploy -t dev --var="param_mtm_date=20260301"
```

## Cleanup

```bash
databricks bundle destroy -t dev --auto-approve
```
