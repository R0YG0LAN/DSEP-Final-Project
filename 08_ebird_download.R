#creating a new script to download eBird data via GBIF

library(rgbif)

ebird_key <- "4fa7b334-ce0d-4e88-aaae-2e0c138d049e"

#downloading a simplified ocean shapefile
#simplified because coastlines are complex
#R does not like loading in these complex polygons

library(sf)
library(rnaturalearth)

ocean <- ne_download(
  scale = 110,
  type = "ocean",
  category = "physical",
  returnclass = "sf"
)

#repairing ocean polygons to work with GBIF
ocean <- sf::st_make_valid(ocean)

#creating a buffer around the ocean shape file
#this is to limit volume of terrestrial records captured
sf::sf_use_s2(TRUE)

ocean_buffered <- sf::st_buffer(
  ocean,
  dist = 10000,
  max_cells = 1000
)

#creating GBIF spatial filter
ocean_wkt <- sf::st_as_text(
  sf::st_geometry(ocean_buffered),
  digits = 6
)

#subitting eBird download request
ebird_download <- rgbif::occ_download(
  rgbif::pred("datasetKey", ebird_key),
  rgbif::pred("hasCoordinate", TRUE),
  rgbif::pred("hasGeospatialIssue", FALSE),
  rgbif::pred_or(
    rgbif::pred_within(ocean_wkt[1]),
    rgbif::pred_within(ocean_wkt[2])
  ),
  format = "SIMPLE_CSV"
)

#that didn't work, so repairing sf so it is compatible
sf::sf_use_s2(FALSE)

ocean_gbif <- sf::st_make_valid(ocean_buffered)

ocean_gbif <- sf::st_collection_extract(
  ocean_gbif, "POLYGON"
)

#resubmitting the download request
ocean_wkt <- sf::st_as_text(
  sf::st_geometry(ocean_gbif)
)

ebird_download <- rgbif::occ_download(
  rgbif::pred("datasetKey", ebird_key),
  rgbif::pred("hasCoordinate", TRUE),
  rgbif::pred("hasGeospatialIssue", FALSE),
  rgbif::pred_or(
    rgbif::pred_within(ocean_wkt[1]),
    rgbif::pred_within(ocean_wkt[2])
  ),
  format = "SIMPLE_CSV"
)

#that didn't work either, so using different method
#dividing world into 10 x 10 degree cells
#only using those that intersect ocean polygon
sf::sf_use_s2(FALSE)

world_grid <- sf::st_make_grid(
  sf::st_as_sfc(
    sf::st_bbox(
      c(xmin = -180, ymin = -90,
        xmax = 180, ymax = 90),
      crs = sf::st_crs(4326)
    )
  ),
  cellsize = c(10, 10)
)

ocean_grid <- world_grid[
  lengths(sf::st_intersects(world_grid, ocean)) > 0
]

#dissolving adjacent ocean tiles
ocean_tiles <- sf::st_union(ocean_grid)

ocean_tiles <- sf::st_cast(ocean_tiles, "POLYGON")

#submitting a simplified GBIF download request
ocean_wkt <- sf::st_as_text(ocean_tiles)

ebird_download <- rgbif::occ_download(
  rgbif::pred("datasetKey", ebird_key),
  rgbif::pred("hasCoordinate", TRUE),
  rgbif::pred("hasGeospatialIssue", FALSE),
  do.call(
    rgbif::pred_or,
    lapply(ocean_wkt, rgbif::pred_within)
  ),
  format = "SIMPLE_CSV"
)

#downloading the eBird data locally
ebird_download_key <- "0000757-261214114630708"

ebird_metadata <- rgbif::occ_download_meta(
  ebird_download_key
)

#but the eBird data file is far too large 
#to download locally
