#harminizing the taxonomies between the OBIS and GBIF (eBird) datasets
#They use different taxonomical codes, from what I understand

#how much overlap exists between the two datasets
library(DBI)
library(duckdb)
library(dplyr)

obis_taxa <- dbGetQuery(con, "
  SELECT
    species,
    COUNT(DISTINCT species_id) AS distinct_ids,
    COUNT(*) AS records
  FROM read_parquet('data/processed/obis_final.parquet')
  GROUP BY species
  ORDER BY records DESC
")

ebird_taxa <- dbGetQuery(con, "
  SELECT
    species,
    COUNT(DISTINCT species_id) AS distinct_ids,
    COUNT(*) AS records
  FROM read_parquet('data/processed/ebird_final.parquet')
  GROUP BY species
  ORDER BY records DESC
")

shared_species <- intersect(
  obis_taxa$species,
  ebird_taxa$species
)

obis_only_species <- setdiff(
  obis_taxa$species,
  ebird_taxa$species
)

ebird_only_species <- setdiff(
  ebird_taxa$species,
  obis_taxa$species
)

#seeing how many unmatched names exist in OBIS
dbWriteTable(
  con,
  "shared_species",
  data.frame(species = shared_species),
  overwrite = TRUE
)

obis_taxonomic_overlap <- dbGetQuery(con, "
  SELECT
    b.maritime_class,
    CASE
      WHEN s.species IS NOT NULL THEN 'matched'
      ELSE 'unmatched'
    END AS name_status,
    COUNT(*) AS records,
    COUNT(DISTINCT b.species) AS species
  FROM read_parquet(
    'data/processed/obis_final.parquet'
  ) AS b
  LEFT JOIN shared_species AS s
    ON b.species = s.species
  GROUP BY 1, 2
  ORDER BY 1, 2
")

#saving taxonomic classifications from Avilist in a new directory
dir.create(
  "data/taxonomy",
  recursive = TRUE,
  showWarnings = FALSE
)

#inspecting the Avilist workbook
library(readxl)

avilist_path <- paste0(
  "data/taxonomy/",
  "AviList-v2026-20Oct2026-extended-version.xlsx"
)

excel_sheets(avilist_path)

#importing Avilist
avilist <- read_excel(
  avilist_path,
  sheet = "AviList v2026"
)

table(avilist$RANK, useNA = "ifany")

#creating Avilist species reference
avilist_species <- avilist |>
  filter(RANK == "species") |>
  transmute(
    accepted_name = `SCIENTIFIC NAME`,
    avibase_id = `AVIBASE ID`,
    authority = AUTHORITY,
    protonym = PROTONYM,
    family = FAMILY,
    bird_order = ORDER,
    english_name = `ENGLISH NAME: AVILIST`,
    cornell_code = `SPECIES CODE CORNELL LAB`,
    description_year = as.integer(
      stringr::str_extract(authority, "\\b[0-9]{4}\\b")
    ),
    taxonomic_changes = `v2026 CHANGES`,
    decision_summary = `DECISION SUMMARY`
  )

#establishing exact matches against Avilist
obis_unmatched <- obis_taxa |>
  filter(!species %in% avilist_species$accepted_name)

ebird_unmatched <- ebird_taxa |>
  filter(!species %in% avilist_species$accepted_name)

#matching the unmatched records against Avilist protonyms
normalize_name <- function(x) {
  stringr::str_squish(tolower(x))
}

avilist_protonyms <- avilist_species |>
  mutate(
    match_name = normalize_name(protonym)
  ) |>
  filter(
    !is.na(match_name),
    match_name != ""
  ) |>
  group_by(match_name) |>
  filter(n_distinct(avibase_id) == 1) |>
  ungroup() |>
  select(
    match_name,
    accepted_name,
    avibase_id
  )

unmatched_taxa <- bind_rows(
  obis_unmatched |> mutate(source = "OBIS"),
  ebird_unmatched |> mutate(source = "eBird")
)

protonym_matches <- unmatched_taxa |>
  mutate(
    match_name = normalize_name(species)
  ) |>
  inner_join(
    avilist_protonyms,
    by = "match_name"
  )

#identifying remaining unmatched species
remaining_unmatched <- unmatched_taxa |>
  anti_join(
    protonym_matches,
    by = c("source", "species")
  )

high_seas_taxa <- dbGetQuery(con, "
  SELECT
    'OBIS' AS source,
    species,
    COUNT(*) AS high_seas_records
  FROM read_parquet('data/processed/obis_final.parquet')
  WHERE maritime_class = 'high_seas'
  GROUP BY species

  UNION ALL

  SELECT
    'eBird' AS source,
    species,
    COUNT(*) AS high_seas_records
  FROM read_parquet('data/processed/ebird_final.parquet')
  WHERE maritime_class = 'high_seas'
  GROUP BY species
")

remaining_unmatched <- remaining_unmatched |>
  left_join(
    high_seas_taxa,
    by = c("source", "species")
  ) |>
  mutate(
    high_seas_records = coalesce(high_seas_records, 0)
  ) |>
  arrange(desc(high_seas_records))

#trying to further identify species by secondary name
high_seas_unmatched <- remaining_unmatched |>
  filter(high_seas_records > 0) |>
  distinct(species) |>
  mutate(
    epithet = stringr::word(species, 2)
  )

avilist_epithets <- avilist_species |>
  mutate(
    epithet = stringr::word(accepted_name, 2)
  ) |>
  select(
    epithet,
    accepted_name,
    family,
    english_name,
    authority
  )

high_seas_candidates <- high_seas_unmatched |>
  left_join(
    avilist_epithets,
    by = "epithet",
    relationship = "many-to-many"
  ) |>
  arrange(species, accepted_name)

#recording straightforward taxonomic matching
manual_matches <- tibble::tribble(
  ~species, ~accepted_name,
  "Larus novaehollandiae", "Chroicocephalus novaehollandiae",
  "Larus philadelphia", "Chroicocephalus philadelphia",
  "Oceanodroma homochroa", "Hydrobates homochroa",
  "Oceanodroma hornbyi", "Hydrobates hornbyi",
  "Oceanodroma markhami", "Hydrobates markhami",
  "Oceanodroma matsudairae", "Hydrobates matsudairae",
  "Oceanodroma melania", "Hydrobates melania",
  "Oceanodroma microsoma", "Hydrobates microsoma",
  "Oceanodroma tethys", "Hydrobates tethys",
  "Phalacrocorax niger", "Microcarbo niger",
  "Pterodroma rostrata", "Pseudobulweria rostrata",
  "Puffinus gravis", "Ardenna gravis",
  "Puffinus tenuirostris", "Ardenna tenuirostris"
)

#preserving species-subspecies distinction from above code chunk
additional_matches <- tibble::tribble(
  ~species, ~accepted_name, ~match_method,
  "Puffinus griseus", "Ardenna grisea", "genus_reassignment",
  "Puffinus pacificus", "Ardenna pacifica", "genus_reassignment",
  "Oceanodroma leucorhoa", "Hydrobates leucorhous", "genus_reassignment",
  "Oceanodroma furcata", "Hydrobates furcatus", "genus_reassignment",
  "Procelsterna cerulea", "Anous ceruleus", "genus_reassignment",
  "Larus thayeri", "Larus glaucoides", "taxonomic_lump",
  "Thalassarche steadi", "Thalassarche cauta", "taxonomic_lump",
  "Thalassarche impavida", "Thalassarche melanophris", "taxonomic_lump",
  "Leucocarbo bransfieldensis", "Leucocarbo atriceps", "taxonomic_lump",
  "Leucocarbo georgianus", "Leucocarbo atriceps", "taxonomic_lump",
  "Puffinus mauretanicus", "Puffinus yelkouan", "taxonomic_lump"
)

manual_matches <- bind_rows(
  manual_matches |>
    mutate(match_method = "genus_reassignment"),
  additional_matches
) |>
  distinct()

#constructing the consolidated taxonomic crosswalk
#in other words, matching the taxonomic steps we used for species ID with the records we have
all_taxa <- bind_rows(
  obis_taxa |> mutate(source = "OBIS"),
  ebird_taxa |> mutate(source = "eBird")
)

exact_matches <- all_taxa |>
  filter(species %in% avilist_species$accepted_name) |>
  transmute(
    source,
    species,
    accepted_name = species,
    match_method = "exact"
  )

protonym_crosswalk <- protonym_matches |>
  transmute(
    source,
    species,
    accepted_name,
    match_method = "protonym"
  )

manual_crosswalk <- remaining_unmatched |>
  inner_join(manual_matches, by = "species") |>
  select(
    source,
    species,
    accepted_name,
    match_method
  )

taxonomic_crosswalk <- all_taxa |>
  left_join(
    bind_rows(
      exact_matches,
      protonym_crosswalk,
      manual_crosswalk
    ),
    by = c("source", "species")
  ) |>
  mutate(
    match_method = coalesce(match_method, "unmatched")
  ) |>
  left_join(
    avilist_species,
    by = "accepted_name"
  )

#saving the taxonomic crosswalk
write.csv(
  taxonomic_crosswalk,
  "data/processed/taxonomic_crosswalk.csv",
  row.names = FALSE
)

dbWriteTable(
  con,
  "taxonomic_crosswalk",
  taxonomic_crosswalk,
  overwrite = TRUE
)