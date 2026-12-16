#creating a new script to filter out major islands

#testing island mask
library(sf)
library(DBI)
library(dplyr)

island_gdb <- gdb_paths[2]

big_islands <- st_read(
  island_gdb,
  layer = "USGSEsriWCMC_GlobalIslandsv2_BigIslands"
)

small_islands <- st_read(
  island_gdb,
  layer = "USGSEsriWCMC_GlobalIslandsv2_SmallIslands"
)

#transforming observation coordinates
suspicious_sf <- st_as_sf(
  suspicious_locations,
  coords = c("longitude", "latitude"),
  crs = 4326
)

suspicious_sf <- st_transform(
  suspicious_sf,
  st_crs(big_islands)
)

system.time({
  suspicious_locations$on_big_island <-
    lengths(st_intersects(
      suspicious_sf, big_islands
    )) > 0
  
  suspicious_locations$on_small_island <-
    lengths(st_intersects(
      suspicious_sf, small_islands
    )) > 0
})

#applying the complete island mask
very_small_islands <- st_read(
  island_gdb,
  layer = "USGSEsriWCMC_GlobalIslandsv2_VerySmallIslands"
)

ebird_locations_sf <- st_as_sf(
  ebird_locations,
  coords = c("longitude", "latitude"),
  crs = 4326
)

ebird_locations_sf <- st_transform(
  ebird_locations_sf,
  st_crs(big_islands)
)

#quantifying the impact on records and species
ebird_locations$on_island <- with(
  ebird_locations,
  on_big_island |
    on_small_island |
    on_very_small_island
)

dbWriteTable(
  con,
  "ebird_island_locations",
  ebird_locations[, c(
    "longitude",
    "latitude",
    "on_big_island",
    "on_small_island",
    "on_very_small_island",
    "on_island"
  )],
  overwrite = TRUE
)

dbExecute(con, "
  CREATE OR REPLACE VIEW ebird_island_classified AS
  SELECT b.*, i.on_island
  FROM ebird_with_distance b
  LEFT JOIN ebird_island_locations i
    ON b.longitude = i.longitude
    AND b.latitude = i.latitude
")

island_impact <- dbGetQuery(con, "
  SELECT
    maritime_class,
    on_island,
    COUNT(*) AS records,
    COUNT(DISTINCT species_id) AS species_count,
    COUNT(*) FILTER (
      WHERE shore_distance >= 5000
    ) AS records_beyond_5km,
    COUNT(*) FILTER (
      WHERE shore_distance >= 50000
    ) AS records_beyond_50km,
    COUNT(DISTINCT species_id) FILTER (
      WHERE shore_distance >= 50000
    ) AS species_beyond_50km
  FROM ebird_island_classified
  GROUP BY 1, 2
  ORDER BY 1, 2
")

#checking continental land data contamination
continents <- st_read(
  island_gdb,
  layer = "USGSEsriWCMC_GlobalIslandsv2_Continents"
)

#implementing the complete land mask
ebird_locations$on_land <- with(
  ebird_locations,
  on_island | on_continent
)

dbWriteTable(
  con,
  "ebird_land_locations",
  ebird_locations[, c(
    "longitude",
    "latitude",
    "on_island",
    "on_continent",
    "on_land"
  )],
  overwrite = TRUE
)

dbExecute(con, "
  CREATE OR REPLACE VIEW ebird_land_classified AS
  SELECT b.*, l.on_land, l.on_island, l.on_continent
  FROM ebird_with_distance b
  LEFT JOIN ebird_land_locations l
    ON b.longitude = l.longitude
    AND b.latitude = l.latitude
")

#reassessing record and species retention
land_impact <- dbGetQuery(con, "
  SELECT
    maritime_class,
    on_land,
    COUNT(*) AS records,
    COUNT(DISTINCT species_id) AS species_count,
    COUNT(*) FILTER (
      WHERE shore_distance >= 1000
    ) AS records_beyond_1km,
    COUNT(*) FILTER (
      WHERE shore_distance >= 5000
    ) AS records_beyond_5km,
    COUNT(*) FILTER (
      WHERE shore_distance >= 50000
    ) AS records_beyond_50km,
    COUNT(DISTINCT species_id) FILTER (
      WHERE shore_distance >= 50000
    ) AS species_beyond_50km
  FROM ebird_land_classified
  GROUP BY 1, 2
  ORDER BY 1, 2
")

#applying the same land mask to OBIS
obis_locations <- dbGetQuery(con, "
  SELECT longitude, latitude
  FROM obis_unique_locations
")

obis_locations_sf <- st_as_sf(
  obis_locations,
  coords = c("longitude", "latitude"),
  crs = 4326
)

obis_locations_sf <- st_transform(
  obis_locations_sf,
  st_crs(big_islands)
)

#saving OBIS land classifications
obis_locations$on_land <- with(
  obis_locations,
  on_big_island |
    on_small_island |
    on_very_small_island |
    on_continent
)

dbWriteTable(
  con,
  "obis_land_locations",
  obis_locations[, c(
    "longitude",
    "latitude",
    "on_land"
  )],
  overwrite = TRUE
)

dbExecute(con, "
  CREATE OR REPLACE VIEW obis_land_classified AS
  SELECT b.*, l.on_land
  FROM obis_final_deduplicated b
  LEFT JOIN obis_land_locations l
    ON b.longitude = l.longitude
    AND b.latitude = l.latitude
")

#assessing the impact on OBIS records
obis_land_impact <- dbGetQuery(con, "
  SELECT
    maritime_class,
    on_land,
    COUNT(*) AS records,
    COUNT(DISTINCT species_id) AS species_count,
    COUNT(*) FILTER (
      WHERE shore_distance >= 1000
    ) AS records_beyond_1km,
    COUNT(*) FILTER (
      WHERE shore_distance >= 5000
    ) AS records_beyond_5km,
    COUNT(*) FILTER (
      WHERE shore_distance >= 50000
    ) AS records_beyond_50km,
    COUNT(DISTINCT species_id) FILTER (
      WHERE shore_distance >= 50000
    ) AS species_beyond_50km
  FROM obis_land_classified
  GROUP BY 1, 2
  ORDER BY 1, 2
")

#assessing proximity to omitted islands
dbGetQuery(con, "
  SELECT
    COUNT(*) AS unique_water_locations,
    COUNT(*) FILTER (
      WHERE d.shore_distance >= 1000
    ) AS beyond_1km,
    COUNT(*) FILTER (
      WHERE d.shore_distance >= 5000
    ) AS beyond_5km,
    COUNT(*) FILTER (
      WHERE d.shore_distance >= 50000
    ) AS beyond_50km
  FROM ebird_land_locations l
  INNER JOIN ebird_shore_distances d
    ON l.longitude = d.longitude
    AND l.latitude = d.latitude
  WHERE l.on_land = FALSE
")

#benchmarking island proximity filtering
ebird_offshore_locations <- dbGetQuery(con, "
  SELECT l.longitude, l.latitude
  FROM ebird_land_locations l
  INNER JOIN ebird_shore_distances d
    ON l.longitude = d.longitude
    AND l.latitude = d.latitude
  WHERE l.on_land = FALSE
    AND d.shore_distance >= 5000
")

sf::sf_use_s2(TRUE)

island_geometry <- c(
  st_geometry(big_islands),
  st_geometry(small_islands),
  st_geometry(very_small_islands)
)

island_geometry <- st_transform(
  island_geometry, 4326
)

#repairing invalid island geometries
island_geometry[!island_validity] <- st_make_valid(
  island_geometry[!island_validity]
)

#benchmarking the 1km island proximity filter
set.seed(42)

island_test <- ebird_offshore_locations[
  sample(nrow(ebird_offshore_locations), 10000),
]

island_test_sf <- st_as_sf(
  island_test,
  coords = c("longitude", "latitude"),
  crs = 4326
)

#complete eBird island proximity filtering
system.time({
  ebird_offshore_sf <- st_as_sf(
    ebird_offshore_locations,
    coords = c("longitude", "latitude"),
    crs = 4326
  )
  
  ebird_offshore_locations$near_island <- lengths(
    st_is_within_distance(
      ebird_offshore_sf,
      island_geometry,
      dist = units::set_units(1, "km")
    )
  ) > 0
})

dbWriteTable(
  con,
  "ebird_island_proximity",
  ebird_offshore_locations,
  overwrite = TRUE
)

#applying island proximity filtering to OBIS
obis_offshore_locations <- dbGetQuery(con, "
  SELECT DISTINCT longitude, latitude
  FROM obis_land_classified
  WHERE on_land = FALSE
    AND shore_distance >= 5000
")

sf::sf_use_s2(TRUE)

obis_offshore_sf <- st_as_sf(
  obis_offshore_locations,
  coords = c("longitude", "latitude"),
  crs = 4326
)

system.time({
  obis_offshore_locations$near_island <- lengths(
    st_is_within_distance(
      obis_offshore_sf,
      island_geometry,
      dist = units::set_units(1, "km")
    )
  ) > 0
})

dbWriteTable(
  con,
  "obis_island_proximity",
  obis_offshore_locations,
  overwrite = TRUE
)