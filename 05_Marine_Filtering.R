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