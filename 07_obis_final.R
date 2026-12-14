#This is a script to finalize OBIS data for use in analysis

dbExecute(con, "
  CREATE OR REPLACE VIEW obis_clean AS
  SELECT *
  FROM obis_maritime
  WHERE exclusion_reason = 'retained'
    AND maritime_class IN ('high_seas', 'national_waters')
    AND absence IS NOT TRUE
    AND dropped IS NOT TRUE
    AND year BETWEEN 1 AND 2026
    AND species_id IS NOT NULL
    AND species IS NOT NULL
    AND NOT list_has_any(flags, [
      'DATE_IN_FUTURE',
      'DATE_BEFORE_MIN',
      'NO_COORD',
      'ZERO_COORD',
      'LON_OUT_OF_RANGE',
      'LAT_OUT_OF_RANGE'
    ])
")

#deduplicating OBIS data
dbExecute(con, "
  CREATE OR REPLACE VIEW obis_deduplicated AS
  SELECT *
  FROM obis_clean
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY
      dataset_id,
      COALESCE(
        NULLIF(TRIM(occurrence_id), ''),
        obis_id
      )
    ORDER BY coordinate_uncertainty ASC NULLS LAST,
             obis_id
  ) = 1
")

#exporting the OBIS data
system.time({
  dbExecute(con, "
    COPY (
      SELECT
        'OBIS' AS source,
        obis_id AS record_id,
        dataset_id,
        occurrence_id,
        event_id,
        scientific_name,
        species,
        species_id,
        aphia_id,
        authorship,
        family,
        bird_order,
        latitude,
        longitude,
        coordinate_uncertainty,
        event_date,
        date_start,
        date_end,
        year,
        individual_count,
        basis_of_record,
        maritime_class,
        shore_distance
      FROM obis_deduplicated
    )
    TO 'data/processed/obis_final.parquet'
    (FORMAT PARQUET, COMPRESSION ZSTD)
  ")
})