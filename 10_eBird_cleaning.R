#cleaning the imported eBird data, minimally, due to time constraints

library(DBI)
library(duckdb)

if (!exists("con") || !dbIsValid(con)) {
  con <- dbConnect(
    duckdb(),
    dbdir = "data/ocean_birds.duckdb"
  )
}

dbExecute(con, "
  CREATE OR REPLACE VIEW ebird_marine AS
  SELECT *
  FROM read_parquet('data/raw/ebird_marine/*.parquet')
")

#examining GBIF quality flags
system.time({
  ebird_quality_flags <- dbGetQuery(con, "
    SELECT
      quality_flag,
      COUNT(*) AS records,
      ROUND(
        COUNT(*) * 100.0 / 96874858, 3
      ) AS pct_total
    FROM (
      SELECT UNNEST(issue) AS quality_flag
      FROM ebird_marine
    )
    GROUP BY quality_flag
    ORDER BY records DESC
  ")
})

#Creating the cleaned eBird view
dbExecute(con, "
  CREATE OR REPLACE VIEW ebird_clean AS
  SELECT *
  FROM ebird_marine
  WHERE species_id IS NOT NULL
    AND species IS NOT NULL
    AND year BETWEEN 1 AND 2026
    AND occurrence_status IS DISTINCT FROM 'ABSENT'
    AND NOT COALESCE(
      list_has_any(issue, [
        'TAXON_MATCH_HIGHERRANK',
        'PRESUMED_SWAPPED_COORDINATE',
        'PRESUMED_NEGATED_LONGITUDE',
        'TAXON_MATCH_FUZZY',
        'PRESUMED_NEGATED_LATITUDE'
      ]),
      FALSE
    )
")

