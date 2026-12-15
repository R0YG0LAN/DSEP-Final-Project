#a script to pull eBird data from the GBIF cloud

library(DBI)
library(duckdb)

con <- dbConnect(
  duckdb(),
  dbdir = "data/ocean_birds.duckdb"
)

dbExecute(con, "INSTALL httpfs")
dbExecute(con, "LOAD httpfs")


#testing access of one of the 122 geographic partitions
#in Source Cooperative GBIF data
dbExecute(con, "
  SET s3_endpoint = 's3-west.nrp-nautilus.io'
")

dbExecute(con, "
  SET s3_url_style = 'path'
")

gbif_test_path <- paste0(
  "s3://public-gbif/2026-09/hex/",
  "h0=577762574070710271/data_0.parquet"
)

#Testing eBird filtering on one partition
ebird_key <- "4fa7b334-ce0d-4e88-aaae-2e0c138d049e"

system.time({
  gbif_test_count <- dbGetQuery(con, sprintf("
    SELECT
      COUNT(*) AS total_records,
      COUNT(*) FILTER (
        WHERE datasetkey = '%s'
      ) AS ebird_records
    FROM read_parquet('%s')
  ", ebird_key, gbif_test_path))
})

#Identify available geographic partitions
gbif_cloud_path <- paste0(
  "s3://public-gbif/2026-09/hex/",
  "h0=*/*.parquet"
)

gbif_files <- dbGetQuery(con, sprintf("
  SELECT *
  FROM glob('%s')
", gbif_cloud_path))

#determining cell sizes for ocean data extraction
dbExecute(con, "INSTALL h3 FROM community")
dbExecute(con, "LOAD h3")

dbExecute(con, "INSTALL spatial")
dbExecute(con, "LOAD spatial")

#verifiying function syntax
dbGetQuery(con, "
  SELECT function_name, parameters,
         parameter_types, return_type
  FROM duckdb_functions()
  WHERE function_name IN (
    'h3_polygon_wkt_to_cells_experimental',
    'h3_compact_cells',
    'h3_cell_to_children'
  )
")

#testing overlapping cell selection
dbGetQuery(con, "
  SELECT
    mode,
    len(h3_polygon_wkt_to_cells_experimental(
      'POLYGON ((0 0, 1 0, 1 1, 0 1, 0 0))',
      7,
      mode
    )) AS cells
  FROM (
    VALUES ('center'), ('overlap'), ('full')
  ) AS t(mode)
")

#loading a finer ocean mask
ocean_detailed <- rnaturalearth::ne_download(
  scale = 10,
  type = "ocean",
  category = "physical",
  returnclass = "sf"
)

ocean_detailed <- sf::st_make_valid(ocean_detailed)

#generate course ocean cells
ocean_wkt_detailed <- sf::st_as_text(
  sf::st_geometry(ocean_detailed)
)

system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ocean_h3_r3 AS
    SELECT DISTINCT UNNEST(
      h3_polygon_wkt_to_cells_experimental(
        ?, 3, 'overlap'
      )
    ) AS h3
  ", params = list(ocean_wkt_detailed))
})

#that identified 0 cells, so we inspect our geometry
sf::st_geometry_type(ocean_detailed)

nchar(ocean_wkt_detailed)

ocean_parts <- sf::st_cast(
  sf::st_geometry(ocean_detailed),
  "POLYGON"
)

length(ocean_parts)

summary(as.numeric(sf::st_area(ocean_parts)))

#inspecting the individual polygons
sf::st_is_valid(ocean_parts, reason = TRUE)

lapply(ocean_parts, sf::st_bbox)

nchar(sf::st_as_text(ocean_parts))

#dividing ocean into regional polygons (30 x 30 degrees)
sf::sf_use_s2(FALSE)

regional_grid <- sf::st_make_grid(
  sf::st_as_sfc(
    sf::st_bbox(
      c(xmin = -180, ymin = -90,
        xmax = 180, ymax = 90),
      crs = sf::st_crs(4326)
    )
  ),
  cellsize = c(30, 30)
)

system.time({
  ocean_regions <- sf::st_intersection(
    regional_grid,
    ocean_parts[1]
  )
})

ocean_regions <- sf::st_collection_extract(
  ocean_regions, "POLYGON"
)

ocean_regions <- sf::st_cast(
  ocean_regions, "POLYGON"
)

#generating resolution 3 ocean cells
ocean_regions_wkt <- sf::st_as_text(ocean_regions)

dbWriteTable(
  con,
  "ocean_regions",
  data.frame(
    region_id = seq_along(ocean_regions_wkt),
    wkt = ocean_regions_wkt
  ),
  overwrite = TRUE
)

system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ocean_h3_r3 AS
    SELECT DISTINCT UNNEST(
      h3_polygon_wkt_to_cells_experimental(
        wkt, 3, 'overlap'
      )
    ) AS h3
    FROM ocean_regions
  ")
})

#identifying fully marine resolution 3 cells
#distringuishing cells entirely within ocean
#vs those that just overlap
system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ocean_h3_r3_full AS
    SELECT DISTINCT UNNEST(
      h3_polygon_wkt_to_cells_experimental(
        wkt, 3, 'full'
      )
    ) AS h3
    FROM ocean_regions
  ")
})

dbExecute(con, "
  CREATE OR REPLACE TABLE ocean_h3_r3_boundary AS
  SELECT h3 FROM ocean_h3_r3
  EXCEPT
  SELECT h3 FROM ocean_h3_r3_full
")

#refining boundary cells to resolution 5 (finer)
system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ocean_h3_r5 AS
    WITH overlapping AS (
      SELECT DISTINCT UNNEST(
        h3_polygon_wkt_to_cells_experimental(
          wkt, 5, 'overlap'
        )
      ) AS h3
      FROM ocean_regions
    )
    SELECT h3
    FROM overlapping
    WHERE h3_cell_to_parent(h3, 3) NOT IN (
      SELECT h3 FROM ocean_h3_r3_full
    )
  ")
})

#identifying fully marine resolution 5 cells
system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ocean_h3_r5_full AS
    WITH fully_marine AS (
      SELECT DISTINCT UNNEST(
        h3_polygon_wkt_to_cells_experimental(
          wkt, 5, 'full'
        )
      ) AS h3
      FROM ocean_regions
    )
    SELECT h3
    FROM fully_marine
    WHERE h3 IN (
      SELECT h3 FROM ocean_h3_r5
    )
  ")
})

dbExecute(con, "
  CREATE OR REPLACE TABLE ocean_h3_r5_boundary AS
  SELECT h3 FROM ocean_h3_r5
  EXCEPT
  SELECT h3 FROM ocean_h3_r5_full
")

#further refining resolution 5 cells on boundary
#refining to resolution 7
system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ocean_h3_r7_candidates AS
    SELECT DISTINCT UNNEST(
      h3_cell_to_children(h3, 7)
    ) AS h3
    FROM ocean_h3_r5_boundary
  ")
})

#preparing final resolution 7 filter
dbGetQuery(con, "
  SELECT
    h3::VARCHAR AS cell_id,
    h3_cell_to_boundary_wkt(h3) AS geometry
  FROM ocean_h3_r7_candidates
  LIMIT 3
")

#benchmarking the resolution 7 filtering
system.time({
  h3_r7_test <- dbGetQuery(con, "
    SELECT
      region_id,
      len(
        h3_polygon_wkt_to_cells_experimental(
          wkt, 7, 'overlap'
        )
      ) AS cells
    FROM (
      SELECT *
      FROM ocean_regions
      ORDER BY length(wkt) DESC
      LIMIT 1
    )
  ")
})

h3_r7_test

#generating final resolution 7 cells
system.time({
  dbExecute(con, "
    CREATE OR REPLACE TABLE ocean_h3_r7 AS
    WITH overlapping AS (
      SELECT UNNEST(
        h3_polygon_wkt_to_cells_experimental(
          wkt, 7, 'overlap'
        )
      ) AS h3
      FROM ocean_regions
    )
    SELECT DISTINCT h3
    FROM overlapping
    WHERE h3_cell_to_parent(h3, 3) NOT IN (
      SELECT h3 FROM ocean_h3_r3_full
    )
    AND h3_cell_to_parent(h3, 5) NOT IN (
      SELECT h3 FROM ocean_h3_r5_full
    )
  ")
})

#validating geographic coverage
#calculating the combined area of our retained cells
dbGetQuery(con, "
  WITH mask AS (
    SELECT h3, 3 AS resolution FROM ocean_h3_r3_full
    UNION ALL
    SELECT h3, 5 AS resolution FROM ocean_h3_r5_full
    UNION ALL
    SELECT h3, 7 AS resolution FROM ocean_h3_r7
  )
  SELECT
    resolution,
    COUNT(*) AS cells,
    ROUND(SUM(h3_cell_area(h3, 'km^2'))) AS area_km2
  FROM mask
  GROUP BY resolution
  ORDER BY resolution
")

#visually validating ocean mask
ocean_mask_sample <- dbGetQuery(con, "
  WITH mask AS (
    SELECT h3, 3 AS resolution FROM ocean_h3_r3_full
    UNION ALL
    SELECT h3, 5 AS resolution FROM ocean_h3_r5_full
    UNION ALL
    SELECT h3, 7 AS resolution FROM ocean_h3_r7
  )
  SELECT
    h3_cell_to_lat(h3) AS lat,
    h3_cell_to_lng(h3) AS lon,
    resolution
  FROM mask
  WHERE resolution = 3
     OR (resolution = 5 AND random() < 0.1)
     OR (resolution = 7 AND random() < 0.01)
")

library(ggplot2)

ggplot() +
  geom_polygon(
    data = map_data("world"),
    aes(long, lat, group = group),
    fill = "grey85"
  ) +
  geom_point(
    data = ocean_mask_sample,
    aes(lon, lat, color = factor(resolution)),
    size = 0.3,
    alpha = 0.6
  ) +
  scale_color_manual(
    values = c("3" = "steelblue",
               "5" = "orange",
               "7" = "red"),
    name = "H3 resolution"
  ) +
  coord_quickmap() +
  theme_minimal() +
  labs(title = "Adaptive H3 ocean mask",
       x = "Longitude",
       y = "Latitude")

#benchmarking eBird filtering
#how many eBird records pass the filter
system.time({
  ebird_marine_test <- dbGetQuery(con, sprintf("
    SELECT COUNT(*) AS records
    FROM read_parquet('%s')
    WHERE datasetkey = '%s'
    AND (
      h3 IN (SELECT h3 FROM ocean_h3_r3_full)
      OR h5 IN (SELECT h3 FROM ocean_h3_r5_full)
      OR h7 IN (SELECT h3 FROM ocean_h3_r7)
    )
  ", gbif_test_path, ebird_key))
})

#counting eBird records across all 122 partitions
system.time({
  ebird_global_count <- dbGetQuery(con, sprintf("
    SELECT COUNT(*) AS records
    FROM read_parquet('%s')
    WHERE datasetkey = '%s'
    AND (
      h3 IN (SELECT h3 FROM ocean_h3_r3_full)
      OR h5 IN (SELECT h3 FROM ocean_h3_r5_full)
      OR h7 IN (SELECT h3 FROM ocean_h3_r7)
    )
  ", gbif_cloud_path, ebird_key))
})

#but still we get 262 million eBird records
#seems too high, likely includes terrestrial
#checking a sample of eBird data 
system.time({
  ebird_sample <- dbGetQuery(con, sprintf("
    SELECT *
    FROM (
      SELECT
        decimallongitude AS lon,
        decimallatitude AS lat
      FROM read_parquet('%s')
      WHERE datasetkey = '%s'
      AND (
        h3 IN (SELECT h3 FROM ocean_h3_r3_full)
        OR h5 IN (SELECT h3 FROM ocean_h3_r5_full)
        OR h7 IN (SELECT h3 FROM ocean_h3_r7)
      )
    ) AS filtered
    USING SAMPLE reservoir(100000 ROWS)
  ", gbif_test_path, ebird_key))
})

ebird_sample_sf <- sf::st_as_sf(
  ebird_sample,
  coords = c("lon", "lat"),
  crs = 4326
)

system.time({
  ebird_sample$marine <- lengths(
    sf::st_intersects(
      ebird_sample_sf,
      ocean_regions
    )
  ) > 0
})

#testing precise filtering on one partition
system.time({
  ebird_locations <- dbGetQuery(con, sprintf("
    SELECT DISTINCT
      decimallongitude AS lon,
      decimallatitude AS lat
    FROM read_parquet('%s')
    WHERE datasetkey = '%s'
    AND (
      h3 IN (SELECT h3 FROM ocean_h3_r3_full)
      OR h5 IN (SELECT h3 FROM ocean_h3_r5_full)
      OR h7 IN (SELECT h3 FROM ocean_h3_r7)
    )
  ", gbif_test_path, ebird_key))
})

#classifying only unique location (hotspot, on eBird)
ebird_locations_sf <- sf::st_as_sf(
  ebird_locations,
  coords = c("lon", "lat"),
  crs = 4326
)

system.time({
  ebird_locations$marine <- lengths(
    sf::st_intersects(
      ebird_locations_sf,
      ocean_regions
    )
  ) > 0
})

ebird_marine_locations <- subset(
  ebird_locations,
  marine,
  select = c(lon, lat)
)

#joining marine locations back to eBird records
dbWriteTable(
  con,
  "ebird_marine_locations",
  ebird_marine_locations,
  overwrite = TRUE
)

system.time({
  ebird_precise_count <- dbGetQuery(con, sprintf("
    SELECT COUNT(*) AS records
    FROM read_parquet('%s') AS b
    INNER JOIN ebird_marine_locations AS m
      ON b.decimallongitude = m.lon
      AND b.decimallatitude = m.lat
    WHERE b.datasetkey = '%s'
  ", gbif_test_path, ebird_key))
})

#exporting the first marine partition
dir.create(
  "data/raw/ebird_marine",
  recursive = TRUE,
  showWarnings = FALSE
)

system.time({
  dbExecute(con, sprintf("
    COPY (
      SELECT
        b.gbifid AS record_id,
        b.datasetkey AS dataset_id,
        b.occurrenceid AS occurrence_id,
        b.scientificname AS scientific_name,
        b.species,
        b.specieskey AS species_id,
        b.family,
        b.\"order\" AS bird_order,
        b.decimallatitude AS latitude,
        b.decimallongitude AS longitude,
        b.coordinateuncertaintyinmeters AS coordinate_uncertainty,
        b.eventdate AS event_date,
        b.year,
        b.individualcount AS individual_count,
        b.basisofrecord AS basis_of_record,
        b.occurrencestatus AS occurrence_status,
        b.issue
      FROM read_parquet('%s') AS b
      INNER JOIN ebird_marine_locations AS m
        ON b.decimallongitude = m.lon
        AND b.decimallatitude = m.lat
      WHERE b.datasetkey = '%s'
    )
    TO 'data/raw/ebird_marine/test.parquet'
    (FORMAT PARQUET, COMPRESSION ZSTD)
  ", gbif_test_path, ebird_key))
})

#creating a function that processes each partition individually
#it classifies unique coordinates
#exports only marine observations
extract_ebird_partition <- function(path) {
  
  partition_id <- sub(
    ".*h0=([^/]+)/.*", "\\1", path
  )
  
  output <- paste0(
    "data/raw/ebird_marine/",
    partition_id, ".parquet"
  )
  
  if (file.exists(output)) {
    message("Skipping completed: ", partition_id)
    return(invisible(NULL))
  }
  
  message("Processing: ", partition_id)
  
  locations <- dbGetQuery(con, sprintf("
    SELECT DISTINCT
      decimallongitude AS lon,
      decimallatitude AS lat
    FROM read_parquet('%s')
    WHERE datasetkey = '%s'
    AND decimallongitude BETWEEN -180 AND 180
    AND decimallatitude BETWEEN -90 AND 90
    AND NOT (
      decimallongitude = 0 AND decimallatitude = 0
    )
    AND (
      h3 IN (SELECT h3 FROM ocean_h3_r3_full)
      OR h5 IN (SELECT h3 FROM ocean_h3_r5_full)
      OR h7 IN (SELECT h3 FROM ocean_h3_r7)
    )
  ", path, ebird_key))
  
  if (nrow(locations) == 0) {
    message("No candidate locations")
    return(invisible(NULL))
  }
  
  locations_sf <- sf::st_as_sf(
    locations,
    coords = c("lon", "lat"),
    crs = 4326
  )
  
  marine <- lengths(
    sf::st_intersects(locations_sf, ocean_regions)
  ) > 0
  
  marine_locations <- locations[marine, ]
  
  if (nrow(marine_locations) == 0) {
    message("No marine locations")
    return(invisible(NULL))
  }
  
  dbWriteTable(
    con,
    "ebird_marine_locations",
    marine_locations,
    overwrite = TRUE
  )
  
  dbExecute(con, sprintf("
    COPY (
      SELECT
        b.gbifid AS record_id,
        b.datasetkey AS dataset_id,
        b.occurrenceid AS occurrence_id,
        b.scientificname AS scientific_name,
        b.species,
        b.specieskey AS species_id,
        b.family,
        b.\"order\" AS bird_order,
        b.decimallatitude AS latitude,
        b.decimallongitude AS longitude,
        b.coordinateuncertaintyinmeters
          AS coordinate_uncertainty,
        b.eventdate AS event_date,
        b.year,
        b.individualcount AS individual_count,
        b.basisofrecord AS basis_of_record,
        b.occurrencestatus AS occurrence_status,
        b.issue
      FROM read_parquet('%s') AS b
      INNER JOIN ebird_marine_locations AS m
        ON b.decimallongitude = m.lon
        AND b.decimallatitude = m.lat
      WHERE b.datasetkey = '%s'
    )
    TO '%s'
    (FORMAT PARQUET, COMPRESSION ZSTD)
  ", path, ebird_key, paste0(output, ".tmp")))
  
  if (!file.rename(paste0(output, ".tmp"), output)) {
    stop("Could not finalize partition file")
  }
  
  message(
    "Completed: ", partition_id,
    " | Marine locations: ", nrow(marine_locations),
    " | MiB: ", round(file.size(output) / 1024^2, 2)
  )
}

#renaming the tes partition
test_partition_id <- sub(
  ".*h0=([^/]+)/.*", "\\1", gbif_test_path
)

file.rename(
  "data/raw/ebird_marine/test.parquet",
  paste0(
    "data/raw/ebird_marine/",
    test_partition_id, ".parquet"
  )
)

#launching global extraction
system.time({
  for (i in seq_len(nrow(gbif_files))) {
    
    message(
      "\nPartition ", i, " of ", nrow(gbif_files)
    )
    
    extract_ebird_partition(gbif_files$file[i])
  }
})