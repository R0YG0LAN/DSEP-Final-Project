#creating a new script to deduplicate data that is shared between OBIS and eBird

#inspecting how occurrence identifiers are formatted in both sources to determine whether I can identify duplicates reliably
library(DBI)
library(duckdb)
library(dplyr)

obis_ebird_key <- "16c262f7-46a9-4efc-bf12-f8ec2d37e944"

obis_ebird_sample <- dbGetQuery(con, sprintf("
  SELECT
    record_id,
    occurrence_id,
    event_id,
    species,
    latitude,
    longitude,
    event_date
  FROM read_parquet('data/processed/obis_final.parquet')
  WHERE dataset_id = '%s'
  LIMIT 10
", obis_ebird_key))

ebird_sample <- dbGetQuery(con, "
  SELECT
    record_id,
    occurrence_id,
    species,
    latitude,
    longitude,
    event_date
  FROM read_parquet('data/processed/ebird_final.parquet')
  LIMIT 10
")

#quantifying cross data overlap
system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE cross_dataset_duplicates AS
    SELECT
      o.record_id AS obis_record_id,
      o.dataset_id,
      o.occurrence_id,
      o.species,
      o.year,
      o.maritime_class
    FROM read_parquet('data/processed/obis_final.parquet') o
    SEMI JOIN read_parquet('data/processed/ebird_final.parquet') e
      ON o.occurrence_id = e.occurrence_id
    WHERE o.occurrence_id IS NOT NULL
      AND TRIM(o.occurrence_id) != ''
  ")
})

#because I used different maritime classification strategies for eBird and OBIS data
#need to check that they agree on their classification
duplicate_comparison <- dbGetQuery(con, "
  SELECT
    d.maritime_class AS obis_class,
    e.maritime_class AS ebird_class,
    COUNT(*) AS records,
    COUNT(DISTINCT d.occurrence_id) AS unique_ids
  FROM cross_dataset_duplicates d
  INNER JOIN read_parquet(
    'data/processed/ebird_final.parquet'
  ) e
    ON d.occurrence_id = e.occurrence_id
  GROUP BY 1, 2
  ORDER BY 1, 2
")

#removing approximately 60k cross-data duplicates
dbExecute(con, "
  CREATE OR REPLACE VIEW obis_final_deduplicated AS
  SELECT o.*
  FROM read_parquet('data/processed/obis_final.parquet') o
  ANTI JOIN cross_dataset_duplicates d
    ON o.record_id = d.obis_record_id
")

#investigating repeated OBIS record IDs
dbExecute(con, "
  CREATE OR REPLACE TABLE obis_repeated_ids AS
  SELECT
    TRIM(occurrence_id) AS occurrence_id,
    COUNT(*) AS records,
    COUNT(DISTINCT dataset_id) AS datasets,
    COUNT(DISTINCT species) AS species_names,
    COUNT(DISTINCT year) AS years,
    COUNT(DISTINCT (latitude, longitude)) AS locations,
    COUNT(DISTINCT maritime_class) AS maritime_classes
  FROM obis_final_deduplicated
  WHERE occurrence_id IS NOT NULL
    AND TRIM(occurrence_id) != ''
  GROUP BY TRIM(occurrence_id)
  HAVING COUNT(*) > 1
")
