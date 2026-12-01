library(robis)

# Identify datasets containing bird observations
obis_datasets <- robis::dataset(scientificname = "Aves")

# Inspect the results
dim(obis_datasets)
names(obis_datasets)
head(obis_datasets)

aves <- robis::taxon(taxonid = 1836)

aves

names(aves)

bird_stats <- jsonlite::fromJSON(
  "https://api.obis.org/v3/occurrence?taxonid=1836&size=1"
)

names(bird_stats)

bird_stats$total