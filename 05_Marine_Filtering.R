#a new script to crop the already filtered OBIS data from steps 3 and 4 onto the world oceans polygon from marineregions.org
#originally I started using the "distancetoshore" variable in OBIS to classify ocean vs terrestrial data
#but it makes more sense to use this polygon which I need as my geographic boundary in the final analysis anyways

library(DBI)
library(duckdb)

if (!exists("con") || !dbIsValid(con)) {
  con <- dbConnect(
    duckdb(),
    dbdir = "data/ocean_birds.duckdb"
  )
}

dbExecute(con, "INSTALL spatial")
dbExecute(con, "LOAD spatial")

#inspecting ocean polygons
ocean_path <- paste0(
  "data/spatial/",
  "GOaS_v1_20211214_gpkg/goas_v01.gpkg"
)

#note, the coordinate reference system is: EPSG:4326 (WGS 84)

#importing ocean polygons into duckDB
dbExecute(con, "
  CREATE OR REPLACE TABLE ocean_polygons AS
  SELECT *
  FROM ST_Read(
    'data/spatial/GOaS_v1_20211214_gpkg/goas_v01.gpkg'
  )
")

#validating polygons by testing known ocean coordinates
ocean_test <- dbGetQuery(con, "
  WITH test_points AS (
    SELECT *
    FROM (VALUES
      ('Zurich', 8.54, 47.37),
      ('Central Pacific', -150.0, 0.0),
      ('Mediterranean', 18.0, 35.0),
      ('Lake Superior', -87.5, 47.7),
      ('Baltic Sea', 20.0, 57.0),
      ('Southern Ocean', 0.0, -65.0)
    ) AS t(location, longitude, latitude)
  )

  SELECT
    t.location,
    t.longitude,
    t.latitude,
    o.name AS ocean_name
  FROM test_points t
  LEFT JOIN ocean_polygons o
    ON ST_Intersects(
      o.geom,
      ST_Point(t.longitude, t.latitude)
    )
")

#Testing a subset of OBIS data to see if Polygon cropping works
#Note, do not run this code chunk because it takes too long with duckdb
#Instead, we will use OBIS flags (e.g., "onland") to filter out terrestrial data first
system.time({
  marine_sample <- dbGetQuery(con, "
    WITH sample_records AS (
      SELECT
        obis_id,
        longitude,
        latitude,
        exclusion_reason
      FROM obis_classified
      WHERE latitude BETWEEN -90 AND 90
        AND longitude BETWEEN -180 AND 180
        AND NOT (latitude = 0 AND longitude = 0)
      LIMIT 100000
    )

    SELECT
      b.*,
      o.name AS ocean_name
    FROM sample_records b
    LEFT JOIN ocean_polygons o
      ON ST_Intersects(
        o.geom,
        ST_Point(b.longitude, b.latitude)
      )
  ")
})

#quantifying terrestrial records
system.time({
  obis_land_summary <- dbGetQuery(con, "
    SELECT
      exclusion_reason,
      COUNT(*) AS total_records,
      COUNT(*) FILTER (
        WHERE list_contains(flags, 'ON_LAND')
      ) AS on_land,
      COUNT(*) FILTER (
        WHERE NOT list_contains(flags, 'ON_LAND')
      ) AS not_flagged_on_land,
      COUNT(*) FILTER (
        WHERE flags IS NULL
      ) AS missing_flags
    FROM obis_classified
    GROUP BY exclusion_reason
  ")
})

#verifying that the "distancefromshore" and "onland" variables have record agreement
dbGetQuery(con, "
  SELECT
    exclusion_reason,
    COUNT(*) FILTER (
      WHERE shore_distance IS NOT NULL
        AND list_contains(flags, 'ON_LAND')
            <> (shore_distance < 0)
    ) AS disagreements,
    COUNT(*) FILTER (
      WHERE shore_distance IS NULL
    ) AS missing_shore_distance
  FROM obis_classified
  GROUP BY exclusion_reason
")

#Creating a geographical classification of OBIS records
dbExecute(con, "
  CREATE OR REPLACE VIEW obis_geographic AS
  SELECT *,
    CASE
      WHEN latitude IS NULL OR longitude IS NULL
        THEN 'unknown'
      WHEN latitude NOT BETWEEN -90 AND 90
        OR longitude NOT BETWEEN -180 AND 180
        THEN 'unknown'
      WHEN latitude = 0 AND longitude = 0
        THEN 'unknown'
      WHEN flags IS NULL OR shore_distance IS NULL
        THEN 'unknown'
      WHEN list_contains(flags, 'ON_LAND')
        THEN 'terrestrial'
      ELSE 'marine'
    END AS geographic_class
  FROM obis_classified
")

#Creating a marine view of OBIS data, including the previously excluded data from prior scripts
#This way, I can assess the data bias of only marine data
dbExecute(con, "
  CREATE OR REPLACE VIEW obis_marine AS
  SELECT *
  FROM obis_geographic
  WHERE geographic_class = 'marine'
")
