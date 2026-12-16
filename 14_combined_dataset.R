#creating a new script to combine the cleaned OBIS and eBird data


#creating a unified DuckDB view with the common variables needed for analysis
library(DBI)
library(duckdb)
library(dplyr)

dbExecute(con, "
  CREATE OR REPLACE VIEW combined_birds AS

  SELECT
    'OBIS' AS source,
    record_id,
    dataset_id,
    occurrence_id,
    scientific_name,
    species,
    CAST(species_id AS VARCHAR) AS source_species_id,
    family,
    bird_order,
    latitude,
    longitude,
    coordinate_uncertainty,
    CAST(event_date AS VARCHAR) AS event_date,
    year,
    individual_count,
    basis_of_record,
    maritime_class
  FROM obis_final_deduplicated

  UNION ALL

  SELECT
    'eBird' AS source,
    record_id,
    dataset_id,
    occurrence_id,
    scientific_name,
    species,
    CAST(species_id AS VARCHAR) AS source_species_id,
    family,
    bird_order,
    latitude,
    longitude,
    coordinate_uncertainty,
    CAST(event_date AS VARCHAR) AS event_date,
    year,
    individual_count,
    basis_of_record,
    maritime_class
  FROM read_parquet('data/processed/ebird_final.parquet')
")

#attaching the harmonized taxonomy
dbExecute(con, "
  CREATE OR REPLACE VIEW combined_birds_harmonized AS
  SELECT
    b.*,
    t.accepted_name AS harmonized_species,
    t.avibase_id,
    t.description_year,
    t.english_name,
    t.match_method
  FROM combined_birds b
  LEFT JOIN taxonomic_crosswalk t
    ON b.source = t.source
    AND b.species = t.species
")