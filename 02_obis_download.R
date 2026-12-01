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

birds_sample <- DBI::dbGetQuery(
  obis_con$connection,
  '
  SELECT
    "_id",
    "_occurrence_id",
    dataset_id,
    interpreted.aphiaid AS taxon_id,
    interpreted.acceptedNameUsage AS species_name,
    interpreted.decimalLatitude AS latitude,
    interpreted.decimalLongitude AS longitude,
    interpreted.eventDate AS event_date,
    interpreted.date_year AS year,
    interpreted.basisOfRecord AS basis_of_record,
    absence,
    dropped
  FROM obis
  WHERE interpreted.classid = 1836
  LIMIT 10
  '
)

obis_query <- '
SELECT
    "_id" AS obis_id,
    "_occurrence_id" AS internal_occurrence_id,
    dataset_id,

    -- Identifiers
    interpreted.occurrenceID AS occurrence_id,
    interpreted.eventID AS event_id,
    interpreted.organismID AS organism_id,

    -- Taxonomy
    interpreted.scientificName AS scientific_name,
    interpreted.acceptedNameUsage AS accepted_name,
    interpreted.species AS species,
    interpreted.speciesid AS species_id,
    interpreted.aphiaid AS aphia_id,
    interpreted.taxonRank AS taxon_rank,
    interpreted.taxonomicStatus AS taxonomic_status,
    interpreted.scientificNameAuthorship AS authorship,
    interpreted."family" AS family,
    interpreted."order" AS bird_order,

    -- Geography
    interpreted.decimalLatitude AS latitude,
    interpreted.decimalLongitude AS longitude,
    interpreted.coordinateUncertaintyInMeters AS coordinate_uncertainty,
    interpreted.coordinatePrecision AS coordinate_precision,
    interpreted.shoredistance AS shore_distance,
    interpreted.areas AS areas,
    interpreted.bathymetry AS bathymetry,
    interpreted.waterBody AS water_body,

    -- Time
    interpreted.eventDate AS event_date,
    interpreted.date_year AS year,
    interpreted.date_start AS date_start,
    interpreted.date_end AS date_end,

    -- Observation information
    interpreted.individualCount AS individual_count,
    interpreted.basisOfRecord AS basis_of_record,
    interpreted.recordedBy AS recorded_by,
    interpreted.occurrenceStatus AS occurrence_status,
    interpreted.samplingProtocol AS sampling_protocol,
    interpreted.samplingEffort AS sampling_effort,

    -- Specimen identifiers
    interpreted.institutionCode AS institution_code,
    interpreted.collectionCode AS collection_code,
    interpreted.catalogNumber AS catalog_number,

    -- Quality control
    absence,
    dropped,
    flags,

    -- Licensing
    interpreted.license AS license

FROM obis
WHERE interpreted.classid = 1836
'

birds_sample <- DBI::dbGetQuery(
  obis_con$connection,
  paste(obis_query, "LIMIT 100")
)

#checking missing values
missing_pct <- sapply(
  birds_sample,
  function(x) mean(is.na(x)) * 100
)

sort(missing_pct, decreasing = TRUE)

#test exporting to parquet
dir.create("data/raw", recursive = TRUE, showWarnings = FALSE)

DBI::dbExecute(
  obis_con$connection,
  paste0(
    "COPY (", obis_query, " LIMIT 100) ",
    "TO 'data/raw/obis_test.parquet' ",
    "(FORMAT PARQUET, COMPRESSION ZSTD)"
  )
)

#checking if file exists
file.exists("data/raw/obis_test.parquet")

file.size("data/raw/obis_test.parquet")

#check file contents
obis_test <- arrow::read_parquet(
  "data/raw/obis_test.parquet"
)

dim(obis_test)



