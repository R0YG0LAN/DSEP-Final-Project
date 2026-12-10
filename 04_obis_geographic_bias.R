#created a new script to analyze the geographical bias (if any) of the data excluded in script 03
#the excluded data is primarily tracking (GPS, satellite) data for a few individual birds
#the purpose of the analysis is to identify if this data type occurs in particular areas,
#and to see if the remaining data used for analysis has weaker coverage in those areas

library(DBI)
library(duckdb)
library(dplyr)
library(ggplot2)


#checking if connected to duckdb
if (!exists("con") || !dbIsValid(con)) {
  con <- dbConnect(
    duckdb(),
    dbdir = "data/ocean_birds.duckdb"
  )
}

#aggregate the occurrence records into 1° × 1° grid cells, separately for each exclusion category
obis_spatial_grid <- dbGetQuery(con, "
  SELECT
    LEAST(FLOOR(longitude), 179) + 0.5 AS lon,
    LEAST(FLOOR(latitude), 89) + 0.5 AS lat,
    exclusion_reason,
    COUNT(*) AS records

  FROM obis_classified

  WHERE latitude BETWEEN -90 AND 90
    AND longitude BETWEEN -180 AND 180
    AND NOT (latitude = 0 AND longitude = 0)

  GROUP BY 1, 2, 3
")

#creating a world map for geographical context
world <- ggplot2::map_data("world")

obis_distribution_plot <- obis_spatial_grid |>
  filter(exclusion_reason %in% c(
    "retained", "tracking"
  )) |>
  ggplot() +
  geom_polygon(
    data = world,
    aes(x = long, y = lat, group = group),
    fill = "grey85",
    colour = "grey60",
    linewidth = 0.1
  ) +
  geom_tile(
    aes(x = lon, y = lat, fill = records),
    width = 1,
    height = 1
  ) +
  scale_fill_viridis_c(
    trans = "log10",
    name = "Records"
  ) +
  facet_wrap(
    ~ exclusion_reason,
    ncol = 1
  ) +
  coord_quickmap(
    xlim = c(-180, 180),
    ylim = c(-90, 90),
    expand = FALSE
  ) +
  labs(
    title = "Geographic distribution of OBIS bird records",
    subtitle = "Retained versus excluded tracking records",
    x = "Longitude",
    y = "Latitude"
  ) +
  theme_minimal()

print(obis_distribution_plot)

#saving the plot
dir.create("outputs", showWarnings = FALSE)

ggsave(
  "outputs/obis_geographic_distribution.png",
  plot = obis_distribution_plot,
  width = 12,
  height = 10,
  dpi = 300
)

#quantifying terrestrial vs ocean/sea records, as much of iNaturalist data is terrestrial
obis_shore_summary <- dbGetQuery(con, "
  SELECT
    exclusion_reason,

    CASE
      WHEN shore_distance IS NULL
        THEN 'Unknown'
      WHEN shore_distance < -10000
        THEN '1. Inland >10 km'
      WHEN shore_distance < -1000
        THEN '2. Inland 1-10 km'
      WHEN shore_distance < 0
        THEN '3. Inland 0-1 km'
      WHEN shore_distance = 0
        THEN '4. Coastline'
      WHEN shore_distance <= 1000
        THEN '5. Offshore 0-1 km'
      WHEN shore_distance <= 10000
        THEN '6. Offshore 1-10 km'
      WHEN shore_distance <= 100000
        THEN '7. Offshore 10-100 km'
      ELSE '8. Offshore >100 km'
    END AS location_category,

    COUNT(*) AS records

  FROM obis_classified
  GROUP BY 1, 2
  ORDER BY 1, 2
")