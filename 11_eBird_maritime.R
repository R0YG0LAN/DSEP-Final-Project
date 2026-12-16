#a script for establishing how many unique eBird locations I need to specify
library(DBI)
library(duckdb)
library(sf)

system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ebird_unique_locations AS
    SELECT DISTINCT longitude, latitude
    FROM ebird_clean
  ")
})

list.files(
  "data/spatial",
  pattern = "\\.gpkg$",
  recursive = TRUE,
  full.names = TRUE
)

#load in maritime boundaries
high_seas <- sf::st_read(
  "data/spatial/World_High_Seas_v2_20241010_gpkg/High_Seas_v2.gpkg"
)

#repairing the high seas geometry
sf::sf_use_s2(FALSE)

# Diagnose invalid geometry
sf::st_is_valid(high_seas, reason = TRUE)

# Repair geometry
system.time({
  high_seas_valid <- sf::st_make_valid(high_seas)
})

#subdividing the high seas polygon into 30 x 30 degree cells
maritime_grid <- sf::st_make_grid(
  sf::st_as_sfc(
    sf::st_bbox(
      c(
        xmin = -180,
        ymin = -90,
        xmax = 180,
        ymax = 90
      ),
      crs = sf::st_crs(4326)
    )
  ),
  cellsize = c(30, 30)
)

system.time({
  high_seas_regions <- sf::st_intersection(
    maritime_grid,
    sf::st_geometry(high_seas_valid)
  )
  
  high_seas_regions <- sf::st_collection_extract(
    high_seas_regions, "POLYGON"
  )
  
  high_seas_regions <- sf::st_cast(
    high_seas_regions, "POLYGON"
  )
})

#classifying unique eBird locations within the newly created polygons
ebird_locations <- dbGetQuery(con, "
  SELECT longitude, latitude
  FROM ebird_unique_locations
")

ebird_locations_sf <- sf::st_as_sf(
  ebird_locations,
  coords = c("longitude", "latitude"),
  crs = 4326
)

system.time({
  ebird_locations$in_high_seas <- lengths(
    sf::st_intersects(
      ebird_locations_sf,
      high_seas_regions
    )
  ) > 0
})

#joining maritime classifications back to the full eBird dataset
dbWriteTable(
  con,
  "ebird_maritime_locations",
  ebird_locations,
  overwrite = TRUE
)

dbExecute(con, "
  CREATE OR REPLACE VIEW ebird_maritime AS
  SELECT
    b.*,
    CASE
      WHEN m.in_high_seas = TRUE THEN 'high_seas'
      WHEN m.in_high_seas = FALSE THEN 'national_waters'
      ELSE 'unclassified'
    END AS maritime_class
  FROM ebird_clean AS b
  LEFT JOIN ebird_maritime_locations AS m
    ON b.longitude = m.longitude
    AND b.latitude = m.latitude
")

#exporting cleaned eBird dataset
system.time({
  dbExecute(con, "
    COPY (
      SELECT
        'eBird' AS source,
        *
      FROM ebird_maritime
      WHERE maritime_class IN (
        'high_seas', 'national_waters'
      )
    )
    TO 'data/processed/ebird_final.parquet'
    (FORMAT PARQUET, COMPRESSION ZSTD)
  ")
})