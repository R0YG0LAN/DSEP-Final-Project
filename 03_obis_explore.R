library(DBI)
library(duckdb)

con <- dbConnect(
  duckdb(),
  dbdir = "data/ocean_birds.duckdb"
)

#viewing parquet file created in "02_obis_download"
dbExecute(con, "
  CREATE OR REPLACE VIEW obis_birds AS
  SELECT *
  FROM read_parquet('data/raw/obis_birds.parquet')
")

#produce initial summary stats
dbGetQuery(con, "
  SELECT
    COUNT(*) AS total_records,
    COUNT(DISTINCT obis_id) AS unique_records,
    COUNT(DISTINCT dataset_id) AS datasets,
    COUNT(DISTINCT species_id) AS species,
    MIN(year) AS earliest_year,
    MAX(year) AS latest_year,
    COUNT(*) FILTER (WHERE absence = TRUE) AS absences,
    COUNT(*) FILTER (WHERE dropped = TRUE) AS dropped_records
  FROM obis_birds
")