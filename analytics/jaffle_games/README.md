# Jaffle Games — analytics dbt project

dbt models for Jaffle Games, a ~180-person studio shipping and operating
live-service games across an eight-title portfolio on six storefronts.
Eleven raw extracts arrive as seeds (12 months ending 2026-08-05); the project
builds staging, intermediate, core and stakeholder marts on top of them.

Runs on DuckDB: `profiles.yml` is checked in and holds no credentials.

```
dbt deps
dbt build --profiles-dir .
```

`dbt build` writes `jaffle_games.duckdb` next to this file.
