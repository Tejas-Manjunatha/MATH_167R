# =============================================================================
# R/import.R
# Import the raw Yelp Open Dataset JSON files and save the New Orleans subsets.
#
# Run once from the project folder:
#   Rscript R/import.R
#
# Inputs (local only, never committed to GitHub -- see .gitignore):
#   yelp_dataset/yelp_academic_dataset_business.json   (~119 MB, 150,346 lines)
#   yelp_dataset/yelp_academic_dataset_review.json     (~5.3 GB, 6,990,280 lines)
#
# Outputs (xz-compressed .rds files in data/new_orleans/):
#   business_new_orleans.rds  ALL New Orleans restaurants (every category)
#   reviews_new_orleans.rds   ALL reviews of those restaurants (no review text)
#   import_log.rds            timings and sizes, used in the report
#
# No rating, review-count, or category filters are applied here. Those are
# analysis decisions made later in yelp_new_orleans_project.qmd after looking
# at the data.
# =============================================================================

suppressPackageStartupMessages({
  library(tidyverse)
  library(jsonlite)
  library(stringi)
  library(sf)
  library(tigris)
})
options(tigris_use_cache = TRUE)

raw_dir    <- "yelp_dataset"
output_dir <- "data/new_orleans"
chunk_size <- 250000 # review lines read per pass

business_file <- file.path(raw_dir, "yelp_academic_dataset_business.json")
review_file   <- file.path(raw_dir, "yelp_academic_dataset_review.json")
dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

log <- list(started = Sys.time())

# -----------------------------------------------------------------------------
# 1. Businesses: small enough to read whole with stream_in()
# -----------------------------------------------------------------------------
t0 <- Sys.time()
business_raw <- stream_in(file(business_file), verbose = FALSE)

business <- business_raw |>
  select(business_id, name, address, city, state, postal_code,
         latitude, longitude, stars, review_count, is_open, categories)
log$business_rows_raw <- nrow(business_raw)
rm(business_raw); invisible(gc())

# Yelp's `city` field is typed by business owners. Louisiana has variants such
# as "New Orlaens", "New Orleans " (trailing space) and neighborhood names used
# as a city ("French Quarter", "Algiers", "Bywater", "Gentilly").
new_orleans_labels <- c(
  "New Orleans", "New Orlaens", "New Orleans Ap",
  "Algiers", "Bywater", "French Quarter", "French Quarter - Cbd", "Gentilly"
)

# Orleans Parish has exactly the same borders as the City of New Orleans.
orleans_parish <- counties(state = "LA", cb = TRUE, year = 2024,
                           progress_bar = FALSE) |>
  filter(NAME == "Orleans") |>
  st_transform(4326)

la_restaurants <- business |>
  filter(state == "LA", !is.na(categories),
         str_detect(categories, regex("\\bRestaurants\\b")))

in_parish <- la_restaurants |>
  filter(!is.na(latitude), !is.na(longitude)) |>
  st_as_sf(coords = c("longitude", "latitude"), crs = 4326, remove = FALSE) |>
  st_join(orleans_parish |> transmute(in_orleans_parish = TRUE),
          join = st_within) |>
  st_drop_geometry() |>
  select(business_id, in_orleans_parish)

# Keep a restaurant if its cleaned city label is a New Orleans variant OR its
# coordinates fall inside Orleans Parish. Both tests are saved as columns so the
# report can investigate disagreements instead of silently dropping them.
business_new_orleans <- la_restaurants |>
  left_join(in_parish, by = "business_id") |>
  mutate(
    city_raw               = city,
    city                   = str_to_title(str_squish(city)),
    city_label_new_orleans = city %in% new_orleans_labels,
    in_orleans_parish      = coalesce(in_orleans_parish, FALSE),
    name                   = str_squish(name),
    address                = na_if(str_squish(address), ""),
    postal_code            = na_if(str_squish(postal_code), ""),
    categories             = str_squish(categories)
  ) |>
  filter(city_label_new_orleans | in_orleans_parish) |>
  distinct(business_id, .keep_all = TRUE) |>
  relocate(city_raw, .after = city)

saveRDS(business_new_orleans,
        file.path(output_dir, "business_new_orleans.rds"), compress = "xz")
log$business_rows_kept <- nrow(business_new_orleans)
log$business_seconds   <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
message(sprintf("Restaurants kept: %s", nrow(business_new_orleans)))

# -----------------------------------------------------------------------------
# 2. Reviews: far too large to parse whole, so read in chunks.
#    For each chunk, pull business_id out of each line with a cheap regular
#    expression, and only parse the lines that belong to a kept restaurant.
# -----------------------------------------------------------------------------
t0 <- Sys.time()
keep_ids <- business_new_orleans$business_id
con <- file(review_file, open = "r", encoding = "UTF-8")
pieces <- list()
lines_read <- 0
repeat {
  lines <- readLines(con, n = chunk_size, warn = FALSE)
  if (length(lines) == 0) break
  lines_read <- lines_read + length(lines)
  ids  <- stri_extract_first_regex(lines, '(?<="business_id":")[^"]+')
  keep <- lines[ids %in% keep_ids]
  if (length(keep) > 0) {
    pieces[[length(pieces) + 1]] <-
      fromJSON(paste0("[", paste(keep, collapse = ","), "]")) |>
      # drop the review text immediately: it is most of the file's size and
      # nothing in the analysis uses it
      select(review_id, business_id, user_id, stars, date)
  }
  message(sprintf("  %s review lines scanned", format(lines_read, big.mark = ",")))
}
close(con)

reviews_new_orleans <- bind_rows(pieces) |>
  mutate(stars = as.numeric(stars), date = ymd_hms(date)) |>
  distinct(review_id, .keep_all = TRUE)
rm(pieces); invisible(gc())

saveRDS(reviews_new_orleans,
        file.path(output_dir, "reviews_new_orleans.rds"), compress = "xz")

log$review_lines_scanned <- lines_read
log$review_rows_kept     <- nrow(reviews_new_orleans)
log$review_seconds       <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
log$chunk_size           <- chunk_size
log$raw_sizes <- file.info(c(business_file, review_file))$size
log$out_sizes <- file.info(file.path(output_dir, c("business_new_orleans.rds",
                                                   "reviews_new_orleans.rds")))$size
log$finished <- Sys.time()
saveRDS(log, file.path(output_dir, "import_log.rds"))

message(sprintf("Done. %s restaurants, %s reviews.",
                format(nrow(business_new_orleans), big.mark = ","),
                format(nrow(reviews_new_orleans), big.mark = ",")))
