library(robis)

# Identify datasets containing bird observations
obis_datasets <- robis::dataset(scientificname = "Aves")

# Inspect the results
dim(obis_datasets)
names(obis_datasets)
head(obis_datasets)

