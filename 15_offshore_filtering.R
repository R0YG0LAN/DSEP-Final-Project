#as there are far too many species represented in our cleaned dataset (>6,000)
#I can only assume that many of these observations are terrestrial
#coastlines harbor some of the highest species eBird hotspots
#accidentally including these terrestrial, close to shore hotspots contaminates the data
#I prefer to miss out on some near shore ocean data in exchange for losing terrestrial data

obis_distance_summary <- dbGetQuery(con, "
  SELECT
    maritime_class,
    COUNT(*) AS total_records,
    COUNT(*) FILTER (WHERE shore_distance IS NULL) AS missing_distance,
    COUNT(*) FILTER (WHERE shore_distance >= 100) AS beyond_100m,
    COUNT(*) FILTER (WHERE shore_distance >= 500) AS beyond_500m,
    COUNT(*) FILTER (WHERE shore_distance >= 1000) AS beyond_1km,
    COUNT(*) FILTER (WHERE shore_distance >= 5000) AS beyond_5km,
    COUNT(*) FILTER (WHERE shore_distance >= 10000) AS beyond_10km,
    COUNT(*) FILTER (WHERE shore_distance >= 50000) AS beyond_50km
  FROM obis_final_deduplicated
  GROUP BY maritime_class
")

#preparing eBird distance calculations
exists("ocean_detailed")
exists("ocean_parts")
exists("ocean_regions")
exists("ebird_locations")

#preparing the coastline
library(sf)
library(rnaturalearth)

sf::sf_use_s2(TRUE)

coastline <- rnaturalearth::ne_download(
  scale = 10,
  type = "coastline",
  category = "physical",
  returnclass = "sf"
)

coastline <- sf::st_transform(coastline, 4326)

coastline <- sf::st_cast(
  coastline,
  "LINESTRING"
)

saveRDS(
  coastline,
  "data/spatial/natural_earth_coastline.rds"
)

#benchmarking distance calculations
ebird_locations <- dbGetQuery(con, "
  SELECT longitude, latitude
  FROM ebird_unique_locations
")

set.seed(42)

test_locations <- ebird_locations[
  sample(nrow(ebird_locations), 10000),
]

test_locations_sf <- sf::st_as_sf(
  test_locations,
  coords = c("longitude", "latitude"),
  crs = 4326
)

system.time({
  nearest_coast <- sf::st_nearest_feature(
    test_locations_sf,
    coastline
  )
  
  test_locations$shore_distance <- as.numeric(
    sf::st_distance(
      test_locations_sf,
      coastline[nearest_coast, ],
      by_element = TRUE
    )
  )
})

#calculating distance to shore for all eBird locations
#this variable exists for OBIS and not eBird, so am using eBird coords and shore polygon
calculate_shore_distance <- function(locations,
                                     batch_size = 50000) {
  
  locations$shore_distance <- NA_real_
  
  starts <- seq(1, nrow(locations), by = batch_size)
  
  for (i in seq_along(starts)) {
    
    idx <- starts[i]:min(
      starts[i] + batch_size - 1,
      nrow(locations)
    )
    
    points <- sf::st_as_sf(
      locations[idx, ],
      coords = c("longitude", "latitude"),
      crs = 4326
    )
    
    nearest <- sf::st_nearest_feature(
      points,
      coastline
    )
    
    locations$shore_distance[idx] <- as.numeric(
      sf::st_distance(
        points,
        coastline[nearest, ],
        by_element = TRUE
      )
    )
    
    message(
      "Batch ", i, "/", length(starts),
      " completed (",
      round(100 * max(idx) / nrow(locations), 1),
      "%)"
    )
  }
  
  locations
}

#saving the results
dbWriteTable(
  con,
  "ebird_shore_distances",
  ebird_shore_distances[
    , c("longitude", "latitude", "shore_distance")
  ],
  overwrite = TRUE
)

#assessing eBird record retention (previously I looked at locations)
dbExecute(con, "
  CREATE OR REPLACE VIEW ebird_with_distance AS
  SELECT
    b.*,
    d.shore_distance
  FROM read_parquet('data/processed/ebird_final.parquet') b
  LEFT JOIN ebird_shore_distances d
    ON b.longitude = d.longitude
    AND b.latitude = d.latitude
")

ebird_distance_summary <- dbGetQuery(con, "
  SELECT
    maritime_class,
    COUNT(*) AS total_records,
    COUNT(*) FILTER (WHERE shore_distance IS NULL) AS missing_distance,
    COUNT(*) FILTER (WHERE shore_distance >= 100) AS beyond_100m,
    COUNT(*) FILTER (WHERE shore_distance >= 500) AS beyond_500m,
    COUNT(*) FILTER (WHERE shore_distance >= 1000) AS beyond_1km,
    COUNT(*) FILTER (WHERE shore_distance >= 5000) AS beyond_5km,
    COUNT(*) FILTER (WHERE shore_distance >= 10000) AS beyond_10km,
    COUNT(*) FILTER (WHERE shore_distance >= 50000) AS beyond_50km
  FROM ebird_with_distance
  GROUP BY maritime_class
")

#comparing existing distance measures
distance_comparison <- dbGetQuery(con, "
  SELECT DISTINCT
    o.longitude,
    o.latitude,
    o.shore_distance AS obis_distance,
    e.shore_distance AS calculated_distance
  FROM obis_final_deduplicated o
  INNER JOIN ebird_shore_distances e
    ON o.longitude = e.longitude
    AND o.latitude = e.latitude
")

#assessing species retention under different shore distances
dbExecute(con, "
  CREATE OR REPLACE VIEW combined_birds_with_distance AS
  SELECT b.*, o.shore_distance
  FROM combined_birds_harmonized b
  INNER JOIN obis_final_deduplicated o
    ON b.record_id = o.record_id
  WHERE b.source = 'OBIS'

  UNION ALL

  SELECT b.*, e.shore_distance
  FROM combined_birds_harmonized b
  INNER JOIN ebird_shore_distances e
    ON b.longitude = e.longitude
    AND b.latitude = e.latitude
  WHERE b.source = 'eBird'
")

species_retention <- dbGetQuery(con, "
  SELECT
    source,
    maritime_class,
    COUNT(DISTINCT avibase_id) AS total_species,
    COUNT(DISTINCT avibase_id) FILTER (
      WHERE shore_distance >= 1000
    ) AS beyond_1km,
    COUNT(DISTINCT avibase_id) FILTER (
      WHERE shore_distance >= 5000
    ) AS beyond_5km,
    COUNT(DISTINCT avibase_id) FILTER (
      WHERE shore_distance >= 10000
    ) AS beyond_10km,
    COUNT(DISTINCT avibase_id) FILTER (
      WHERE shore_distance >= 50000
    ) AS beyond_50km
  FROM combined_birds_with_distance
  GROUP BY source, maritime_class
  ORDER BY source, maritime_class
")

#still, eBird retains 1620 species at a distance >50km from shore
#makes me think some island are still being considered

#mapping potentially misclassified islands
ebird_offshore_grid <- dbGetQuery(con, "
  SELECT
    FLOOR(longitude * 10) / 10 + 0.05 AS lon,
    FLOOR(latitude * 10) / 10 + 0.05 AS lat,
    COUNT(*) AS records,
    COUNT(DISTINCT species_id) AS species_count
  FROM ebird_with_distance
  WHERE shore_distance >= 50000
    AND maritime_class = 'national_waters'
  GROUP BY 1, 2
  ORDER BY species_count DESC
")

#visualizing geographic concentrations
library(ggplot2)
library(maps)

world <- map_data("world")

ggplot() +
  geom_polygon(
    data = world,
    aes(long, lat, group = group),
    fill = "grey85",
    colour = "grey65",
    linewidth = 0.1
  ) +
  geom_point(
    data = ebird_offshore_grid,
    aes(lon, lat, colour = species_count),
    size = 1.5
  ) +
  scale_colour_viridis_c(trans = "log10") +
  coord_quickmap() +
  theme_minimal() +
  labs(
    title = "eBird species richness beyond 50 km from shore",
    subtitle = "National waters, 0.1° grid cells",
    colour = "Species",
    x = NULL,
    y = NULL
  )

#mapping the complete eBird dataset
ebird_full_grid <- dbGetQuery(con, "
  SELECT
    FLOOR(longitude * 2) / 2 + 0.25 AS lon,
    FLOOR(latitude * 2) / 2 + 0.25 AS lat,
    maritime_class,
    COUNT(*) AS records,
    COUNT(DISTINCT species_id) AS species_count
  FROM ebird_with_distance
  GROUP BY 1, 2, 3
")

#now investigating the areas >50km from shore with unusually high species richness
#this is a proxy for identifying unaccounted for islands
suspicious_locations <- dbGetQuery(con, "
  SELECT
    longitude,
    latitude,
    ROUND(shore_distance / 1000, 1) AS distance_km,
    COUNT(*) AS records,
    COUNT(DISTINCT species_id) AS species_count
  FROM ebird_with_distance
  WHERE shore_distance >= 50000
    AND maritime_class = 'national_waters'
  GROUP BY 1, 2, 3
  ORDER BY species_count DESC
  LIMIT 30
")

#inspecting the USGS islands geodatabases
gdb_paths <- list.dirs(
  "data/spatial",
  recursive = TRUE
)

gdb_paths <- gdb_paths[grepl("\\.gdb$", gdb_paths)]

gdb_paths

