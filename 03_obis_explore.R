library(DBI)
library(duckdb)

con <- dbConnect(
  duckdb(),
  dbdir = "data/ocean_birds.duckdb"
)

#viewing parquet file created in "02_obis_download"
dbExecute(con, "
  CREATE OR REPLACE VIEW obis_birds AS
  SELECT *
  FROM read_parquet('data/raw/obis_birds.parquet')
")

#produce initial summary stats
dbGetQuery(con, "
  SELECT
    COUNT(*) AS total_records,
    COUNT(DISTINCT obis_id) AS unique_records,
    COUNT(DISTINCT dataset_id) AS datasets,
    COUNT(DISTINCT species_id) AS species,
    MIN(year) AS earliest_year,
    MAX(year) AS latest_year,
    COUNT(*) FILTER (WHERE absence = TRUE) AS absences,
    COUNT(*) FILTER (WHERE dropped = TRUE) AS dropped_records
  FROM obis_birds
")

#Examining the largest contributing database
obis_dataset_counts <- dbGetQuery(con, "
  SELECT
    dataset_id,
    COUNT(*) AS records,
    ROUND(COUNT(*) * 100.0 /
      SUM(COUNT(*)) OVER (), 2) AS pct_total,
    COUNT(DISTINCT species_id) AS species,
    MIN(year) AS earliest_year,
    MAX(year) AS latest_year
  FROM obis_birds
  GROUP BY dataset_id
  ORDER BY records DESC
")

head(obis_dataset_counts, 15)

#identify the largest datasets
obis_dataset_counts <- dplyr::left_join(
  obis_dataset_counts,
  obis_datasets[, c("id", "title", "abstract")],
  by = c("dataset_id" = "id")
)

#Rather than manually reading 820 dataset descriptions, we can search their titles and abstracts for tracking-related terminology.
tracking_pattern <- paste(
  c(
    "tracking",
    "telemetry",
    "GPS",
    "geolocator",
    "satellite.tag",
    "Argos",
    "data.logger",
    "Movebank",
    "bio.logging",
    "transmitter",
    "accelerometer"
  ),
  collapse = "|"
)

obis_dataset_counts$potential_tracking <- grepl(
  tracking_pattern,
  paste(
    obis_dataset_counts$title,
    obis_dataset_counts$abstract
  ),
  ignore.case = TRUE
)

#reviewing the 94 flagged datasets identified as potential tracking datasets (I aim to exclude tracking data)
tracking_candidates <- obis_dataset_counts |>
  dplyr::filter(potential_tracking) |>
  dplyr::select(
    dataset_id,
    title,
    records,
    pct_total,
    species,
    abstract
  ) |>
  dplyr::arrange(dplyr::desc(records))

#identifying unambiguous tracking datasets (above analysis was too broad)
explicit_tracking_pattern <- paste(
  c(
    "tracking",
    "telemetry",
    "GPS locations",
    "GPS tracks",
    "using GPS",
    "geolocat",
    "tagging",
    "NanoTag"
  ),
  collapse = "|"
)

tracking_candidates$classification <- ifelse(
  grepl(
    explicit_tracking_pattern,
    tracking_candidates$title,
    ignore.case = TRUE
  ),
  "exclude_candidate",
  "review"
)

#identifying if any of the 820 datasets are bird-tracking datasets based on confirmed language found in 5 bird-tracking datasets
obis_dataset_counts$confirmed_tracking <- grepl(
  "is a bird tracking dataset",
  obis_dataset_counts$abstract,
  ignore.case = TRUE
)

#reviewing the remaining 74 candidates
remaining_candidates <- obis_dataset_counts |>
  dplyr::filter(
    potential_tracking,
    !confirmed_tracking
  ) |>
  dplyr::arrange(dplyr::desc(records))

#recording the exclusion decisions
additional_tracking_ids <- remaining_candidates |>
  dplyr::slice_head(n = 19) |>
  dplyr::pull(dataset_id)

obis_dataset_counts$confirmed_tracking <-
  obis_dataset_counts$confirmed_tracking |
  obis_dataset_counts$dataset_id %in%
  additional_tracking_ids

#review final 55 flagged datasets
remaining_candidates <- obis_dataset_counts |>
  dplyr::filter(
    potential_tracking,
    !confirmed_tracking
  ) |>
  dplyr::arrange(dplyr::desc(records))

#classify remaining datasets
final_candidates <- remaining_candidates

exclude_rows <- c(
  5:10, 13, 14, 16, 20:32,
  40:43, 47, 48, 50, 53, 54
)

retain_rows <- c(
  1:4, 11, 12, 15, 18,
  34, 36, 37, 39, 49, 52
)

final_candidates$classification <- "review"

final_candidates$classification[exclude_rows] <-
  "exclude"

final_candidates$classification[retain_rows] <-
  "retain"

#finalize classification
final_candidates$classification[
  final_candidates$classification == "review"
] <- "exclude"

additional_tracking_ids <- final_candidates |>
  dplyr::filter(classification == "exclude") |>
  dplyr::pull(dataset_id)

obis_dataset_counts$confirmed_tracking <-
  obis_dataset_counts$confirmed_tracking |
  obis_dataset_counts$dataset_id %in%
  additional_tracking_ids

#investigate missing metadata
missing_metadata <- obis_dataset_counts |>
  dplyr::filter(is.na(title)) |>
  dplyr::arrange(dplyr::desc(records))

#flag datasets with missing metadata
obis_dataset_counts$missing_metadata <-
  is.na(obis_dataset_counts$title)

#check for tracking datasets missed by initial screening
secondary_pattern <- paste(
  c(
    "biologging",
    "bio-logging",
    "tagging",
    "tagged",
    "animal movement",
    "movement data",
    "geolocation",
    "PTT",
    "GLS logger",
    "radio tag",
    "Motus"
  ),
  collapse = "|"
)

secondary_candidates <- obis_dataset_counts |>
  dplyr::filter(
    !potential_tracking,
    !confirmed_tracking,
    !missing_metadata,
    grepl(
      secondary_pattern,
      paste(title, abstract),
      ignore.case = TRUE
    )
  ) |>
  dplyr::arrange(dplyr::desc(records))

#create a dataset classification
obis_dataset_counts$exclusion_reason <- dplyr::case_when(
  obis_dataset_counts$confirmed_tracking ~ "tracking",
  obis_dataset_counts$missing_metadata ~ "missing_metadata",
  TRUE ~ "retained"
)

#save the classification
dir.create(
  "data/processed",
  recursive = TRUE,
  showWarnings = FALSE
)

write.csv(
  obis_dataset_counts[, c(
    "dataset_id",
    "title",
    "records",
    "exclusion_reason"
  )],
  "data/processed/obis_dataset_classification.csv",
  row.names = FALSE
)

#creating classified OBIS view
dbExecute(con, "
  CREATE OR REPLACE TABLE obis_classification AS
  SELECT *
  FROM read_csv_auto(
    'data/processed/obis_dataset_classification.csv'
  )
")

dbExecute(con, "
  CREATE OR REPLACE VIEW obis_classified AS
  SELECT
    b.*,
    c.exclusion_reason
  FROM obis_birds b
  LEFT JOIN obis_classification c
    ON b.dataset_id = c.dataset_id
")

#create retaied dataset view
dbExecute(con, "
  CREATE OR REPLACE VIEW obis_retained AS
  SELECT *
  FROM obis_classified
  WHERE exclusion_reason = 'retained'
")

#check coordinate availability of data
obis_coordinate_summary <- dbGetQuery(con, "
  SELECT
    exclusion_reason,
    COUNT(*) AS total_records,

    COUNT(*) FILTER (
      WHERE latitude IS NULL
         OR longitude IS NULL
    ) AS missing_coordinates,

    COUNT(*) FILTER (
      WHERE latitude BETWEEN -90 AND 90
        AND longitude BETWEEN -180 AND 180
    ) AS valid_coordinates,

    COUNT(*) FILTER (
      WHERE latitude = 0 AND longitude = 0
    ) AS zero_coordinates

  FROM obis_classified
  GROUP BY exclusion_reason
")