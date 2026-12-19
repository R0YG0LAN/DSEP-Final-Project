# DSEP-Final-Project
A limited geospatial and temporal analysis of avian observation on the high seas using global biodiversity data for the ETH course "Data Science for Environmental Policy"

_Please see below for the general methodology I used from the data source to the final analysis dataset_


**1. Accessing eBird observations through GBIF**
I accessed eBird occurrence records through the Global Biodiversity Information Facility (GBIF) in RStudio. An initial GBIF download request returned 1,670,015,700 records with a reported file size of 183.45 GiB (DOI 10.15468/dl.xnqem2). For the analysis, I queried GBIF’s September 2026 cloud-hosted Parquet snapshot directly from RStudio using DuckDB. The cloud snapshot was the source of the analyzed records. The DOI identifies the separate GBIF download request.

I used DuckDB’s httpfs, h3 and spatial extensions to query the remote files. The snapshot contained 122 H3 base-cell partitions. I filtered for the eBird dataset and used an ocean mask at progressively finer H3 resolutions (3, 5 and 7) to identify candidate marine records. I then tested the original observation coordinates against the detailed ocean polygons using sf::st_intersects(). To avoid repeating the same spatial test for observations from the same location, I classified each unique coordinate pair once and joined the result back to the occurrence records.
eBird acquisition stage	Records retained	Records removed at this step
H3 ocean-cell screen	262,230,323	Starting count for the spatial audit
Point-in-polygon screen and locally assembled Parquet extract	96,874,858	165,355,465 fewer than the H3 candidate count
The 262.2 million were candidates because a cell touching the ocean could also contain observations on land. In one test partition, only 2,317,214 of 8,093,293 candidate records (28.63%) passed the coordinate-level test. The global extract contained 96,874,858 distinct GBIF record IDs, equal to its row count. The initial GBIF download request used a different extraction route, so its 1.67 billion records should be reported separately from this retention calculation.

**2. Data quality and tracking exclusions**
eBird. I inspected species assignments, dates, occurrence status and GBIF quality flags. The marine extract had 26,788 records missing a species assignment, no missing years and no absences. I retained 96,845,043 records representing 7,159 source species IDs after quality filtering, a loss of 29,815 records (0.031%). The flag counts overlap, so the individual flag frequencies cannot be added to reconstruct the number removed. For example, all records carried TAXON_CONCEPT_ID_NOT_FOUND, including retained records. For the final methods, the exact list of exclusion flags should be copied from the SQL that created ebird_clean.

OBIS. I queried records assigned to class Aves (taxon ID 1836) using robisdb and DuckDB in RStudio and saved 41,337,813 records from 820 datasets to Parquet. I screened dataset titles and abstracts for tracking data and reviewed ambiguous candidates. For example, I retained the Tasman Sea at-sea observations dataset after its abstract confirmed that observers collected the records from a boat. The tracking screen operated at the dataset level on OBIS.
OBIS dataset decision	Datasets	Records
Retained	722	28,810,183
Excluded as tracking	80	12,527,217
Set aside because dataset metadata were missing	18	413
Total	820	41,337,813
Tracking removal particularly affected the high seas. When the excluded records were classified geographically for comparison, 773,512 tracking records fell in the high seas, compared with 384,203 records from retained datasets and 10 from datasets missing metadata. Thus, tracking accounted for about two-thirds of the OBIS records initially classified as high seas.

**3. Identifying marine records and assigning jurisdiction**
eBird. After quality filtering, I classified 941,835 unique marine locations against the Marine Regions World High Seas v2 polygon (High_Seas_v2.gpkg, October 2024). I used sf::st_intersects() to identify coordinates intersecting the polygon and classified the remaining marine coordinates as national waters. The resulting dataset contained 187,218 high seas records and 96,657,825 national-waters records. This was the first high seas count in the eBird workflow, so the earlier eBird losses cannot be broken down by jurisdiction from the available summaries.

OBIS. I used the OBIS ON_LAND flag, shore-distance information and coordinate checks to distinguish marine, terrestrial and geographically unknown records. Among the 28,810,183 records retained after dataset screening, 11,412,769 were classified as marine, 17,368,892 as terrestrial and 28,522 as unknown. I assigned jurisdiction using the OBIS area IDs attached to each occurrence, including its Areas Beyond National Jurisdiction (ABNJ) tags.
OBIS stage	High seas	National waters	Unclassified
Marine records from retained datasets	384,203	11,011,187	17,379
Cleaned records saved to obis_final.parquet	239,275	9,713,095	0
Removed between stages	144,928	1,298,092	17,379
The available outputs establish the combined loss across this OBIS cleaning step. They do not provide separate high seas counts for each predicate, such as absence status, dropped status or species assignment. I would report the combined loss unless you rerun those predicates sequentially.

**4. Harmonizing species names and removing duplicate observations**
I harmonized species names against AviList v2026 using exact accepted-name matches, protonym matches and a manual crosswalk for selected genus reassignments and taxonomic lumps. I retained the source name and match method so that each assignment could be traced. All 187,218 eBird and 239,275 OBIS high seas records had a harmonized species assignment before cross-source deduplication. Harmonization yielded 321 eBird and 249 OBIS high seas species at this stage. A taxonomic lump could reduce the number of distinct species while preserving every occurrence row.

I identified cross-source duplicates using shared occurrence IDs. All 61,366 matching records came from the OBIS dataset eBird Australia – marine records (1901–2019). I kept the eBird copy and removed the OBIS copy. Both sources agreed on jurisdiction for every match. This removed 1 high seas record and 61,365 national-waters records, leaving 239,274 high seas and 9,651,730 national-waters records in OBIS.

I also inspected 13,427 occurrence IDs that repeated within the remaining OBIS data. All occurred across multiple datasets, and many referred to different species, years or coordinates. I therefore retained those records rather than treating a reused publisher ID as sufficient evidence of duplication. The cross-source procedure addresses duplicates identifiable by a shared ID; the amount of overlap among records with different or missing IDs remains unknown.

**5. Applying the final offshore filters**
I applied three additional geographic filters to both sources. First, I removed coordinates intersecting a continent or island polygon in the USGS–Esri–WCMC Global Islands layers, including big, small and very small islands. Second, I applied a 5 km minimum distance from shore, using the OBIS shore-distance field for OBIS and distances calculated from the coastline layer for unique eBird coordinates. In the locations compared, the two distance measures agreed on which side of the 5 km cutoff a point fell 98.7% of the time. Finally, I excluded locations flagged by the separate detailed island-proximity check. This last check addressed small islands whose coastlines were missing from the initial distance calculation.

This is the clearest table to use when presenting how much high seas data you retained. Each row gives the number of occurrence records remaining after that step.
Offshore filtering stage	eBird high seas	OBIS high seas	eBird national waters	OBIS national waters
Before final geographic filters, after cross-source deduplication	187,218	239,274	96,657,825	9,651,730
After removing points on mapped land	186,341	238,374	17,033,281	9,172,562
After applying the 5 km shore-distance cutoff	129,878	219,309	5,017,512	4,898,915
After the detailed island-proximity filter	126,302	219,303	4,609,283	4,878,259
Share retained through these three filters	67.5%	91.7%	4.8%	50.5%
For the high seas specifically, the land mask removed 877 eBird and 900 OBIS records. The 5 km shore-distance cutoff then removed 56,463 eBird and 19,065 OBIS records. The final island-proximity screen removed a further 3,576 eBird and 6 OBIS records. The 5 km cutoff therefore accounted for the largest high seas reduction among the final geographic filters for both sources.

**Final analysis dataset**
The combined offshore file contained 9,833,147 observation records, including 345,605 in the high seas (3.51%) and 9,487,542 in national waters (96.49%). All final high seas records had harmonized species assignments. The national-waters data retained 7,930 records with unmatched species names, which matters when distinguishing total record counts from harmonized species richness.

These totals describe the full offshore dataset across all available years. Figures restricted to 2000–2024, including the seasonal comparison, use the records eligible for that particular analysis.
