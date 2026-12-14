#this script is to classify OBIS records by maritime areas (filtering for ocean areas) based on OBIS data tags
#the previous script 05 started this process and attempted to filter OBIS records using a world oceans polygon
#however, this proved too straining for duckdb and so this method will be used instead
#I am basing this code off of the approach used in "Collective Science to Inform Global Ocean Protections"
#by Oestreich et al.

library(DBI)
library(duckdb)

if (!exists("con") || !dbIsValid(con)) {
  con <- dbConnect(
    duckdb(),
    dbdir = "data/ocean_birds.duckdb"
  )
}

#extracting all marine area identifiers to see if we can use them instead of importing polygons to delineate
#each different marine zone (e.g. coastal, high seas, etc.)
system.time({
  obis_area_ids <- dbGetQuery(con, "
    SELECT DISTINCT UNNEST(areas) AS area_id
    FROM obis_marine
    ORDER BY area_id
  ")
})

#retreiving area metadata
obis_areas_raw <- jsonlite::fromJSON(
  "https://api.obis.org/v3/area"
)

#inspect area types and verify coverage
obis_area_lookup <- obis_areas_raw$results

obis_area_lookup$id <- as.numeric(obis_area_lookup$id)

#classify maritime jurisdictions
write.csv(
  obis_area_lookup,
  "data/processed/obis_area_lookup.csv",
  row.names = FALSE
)

#extract identifiers for each jurisdiction type
national_ids <- obis_area_lookup$id[
  obis_area_lookup$type == "obis"
]

abnj_ids <- obis_area_lookup$id[
  obis_area_lookup$type == "abnj"
]

#check whether an observation's areas array contains any of these identifiers
dbExecute(con, sprintf("
  CREATE OR REPLACE VIEW obis_maritime AS
  WITH jurisdiction_flags AS (
    SELECT *,
      list_has_any(areas, [%s]) AS in_national_waters,
      list_has_any(areas, [%s]) AS in_abnj
    FROM obis_marine
  )
  SELECT *,
    CASE
      WHEN areas IS NULL THEN 'unclassified'
      WHEN in_national_waters AND in_abnj THEN 'ambiguous'
      WHEN in_national_waters THEN 'national_waters'
      WHEN in_abnj THEN 'high_seas'
      ELSE 'unclassified'
    END AS maritime_class
  FROM jurisdiction_flags
",
                       paste(national_ids, collapse = ","),
                       paste(abnj_ids, collapse = ",")
))