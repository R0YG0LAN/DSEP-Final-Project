library(robisdb)
library(DBI)
library(duckdb)

obis_con <- robisdb::connect_opendata()

class(obis_con)

dbListTables(obis_con)

obis_schema <- DBI::dbGetQuery(
  obis_con$connection,
  "DESCRIBE obis"
)

print(obis_schema[, c("column_name", "column_type")])

cat(obis_schema$column_type[
  obis_schema$column_name == "interpreted"
])