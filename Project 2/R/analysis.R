# =============================================================================
# R/analysis.R
# Every data step behind yelp_new_orleans_project.qmd.
#
# The report sources this file once, then shows each labelled section next to
# the matching step (knitr::read_chunk). It only reads the small .rds files made
# by R/import.R plus public boundary files, so it never touches the raw JSON.
# =============================================================================

## ---- packages ----
suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
  library(sf)
  library(tigris)
  library(scales)
  library(viridis)
  library(patchwork)
  library(ggrepel)
})
options(tigris_use_cache = TRUE)

## ---- settings ----
# Every analysis decision lives here. The report text is written from these
# values, so changing one updates the whole report.
selected_categories   <- c("Seafood", "Cajun/Creole", "Southern")
min_reviewer_reviews  <- 5    # reviewer must have >= 5 reviews in the group
min_eligible_reviews  <- 25   # restaurant needs >= 25 reviews from them
min_area_restaurants  <- 8    # areas with fewer rated restaurants are not ranked
min_zcta_city_share   <- 0.25 # ZCTA must lie >= 25% inside the city
analysis_crs          <- 26915 # UTM zone 15N (metres) for planar spatial work

# Yelp labels that describe a business type or activity, not a dining place.
# Businesses with these labels are festivals, cooking classes or tours that
# also carry a food category; they are not restaurants a visitor can pick.
non_dining_categories <- c("Festivals", "Cooking Schools", "Specialty Schools",
                           "Food Tours", "Tours", "Walking Tours",
                           "Boat Tours", "Boat Charters")

# Labels that are not a kind of food (used only to keep charts readable).
non_cuisine_labels <- c(
  "Restaurants", "Food", "Nightlife", "Bars", "Event Planning & Services",
  "Specialty Food", "Arts & Entertainment", "Caterers", "Venues & Event Spaces",
  "Party & Event Planning", "Hotels & Travel", "Hotels", "Shopping",
  "Local Flavor", "Music Venues", "Cocktail Bars", "Wine Bars", "Lounges",
  "Beer", "Wine & Spirits", "Sports Bars", "Dive Bars", "Pubs", "Jazz & Blues",
  "Food Delivery Services", "Seafood Markets", "Grocery", "Convenience Stores",
  "Active Life", "Event Spaces", "Breweries", "Coffee & Tea"
)

## ---- load ----
business   <- readRDS("data/new_orleans/business_new_orleans.rds") |> as_tibble()
reviews    <- readRDS("data/new_orleans/reviews_new_orleans.rds") |> as_tibble()
import_log <- readRDS("data/new_orleans/import_log.rds")

## ---- city-labels ----
# How Yelp's free-text city field spells New Orleans, before and after cleaning
city_variants <- business |>
  count(city_raw, city, name = "restaurants", sort = TRUE)

label_vs_parish <- business |>
  count(city_label_new_orleans, in_orleans_parish, name = "restaurants")

# Census place join for EVERY saved restaurant (Step 2 / Step 5 of the brief)
la_places <- places(state = "LA", cb = TRUE, year = 2024,
                    progress_bar = FALSE) |>
  st_transform(analysis_crs)
new_orleans_boundary <- la_places |> filter(NAME == "New Orleans")

restaurant_points <- business |>
  filter(!is.na(longitude), !is.na(latitude)) |>
  st_as_sf(coords = c("longitude", "latitude"), crs = 4326, remove = FALSE) |>
  st_transform(analysis_crs)

restaurants_with_place <- restaurant_points |>
  st_join(la_places |> select(GEOID, place_name = NAME),
          join = st_within, left = TRUE)

place_check <- restaurants_with_place |>
  st_drop_geometry() |>
  count(city, place_name, name = "restaurants", sort = TRUE)

new_orleans_restaurants <- restaurants_with_place |>
  filter(place_name == "New Orleans")

## ---- categories ----
# One row per restaurant-category pair
restaurant_categories <- new_orleans_restaurants |>
  st_drop_geometry() |>
  select(business_id, categories) |>
  separate_rows(categories, sep = ",") |>
  mutate(category = str_squish(categories)) |>
  filter(category != "") |>
  distinct(business_id, category)

n_city_restaurants <- n_distinct(restaurant_categories$business_id)

category_counts <- restaurant_categories |>
  count(category, name = "restaurants", sort = TRUE) |>
  mutate(share = restaurants / n_city_restaurants)

# Which categories appear on the same restaurant as each selected category?
co_occurrence <- map_dfr(selected_categories, \(focus) {
  focus_ids <- restaurant_categories |>
    filter(category == focus) |>
    pull(business_id)
  restaurant_categories |>
    filter(business_id %in% focus_ids, category != focus,
           !category %in% non_cuisine_labels) |>
    count(category, name = "restaurants") |>
    mutate(focus = focus, share_of_focus = restaurants / length(focus_ids))
})

# Pair statistics for the three selected categories
selected_flags <- restaurant_categories |>
  filter(category %in% selected_categories) |>
  mutate(value = TRUE) |>
  pivot_wider(names_from = category, values_from = value, values_fill = FALSE)

pair_stats <- combn(selected_categories, 2, simplify = FALSE) |>
  map_dfr(\(pair) {
    a <- selected_flags[[pair[1]]]; b <- selected_flags[[pair[2]]]
    n_a <- sum(a); n_b <- sum(b); n_ab <- sum(a & b)
    tibble(
      pair       = paste(pair, collapse = " + "),
      both       = n_ab,
      share_of_a = n_ab / n_a,
      share_of_b = n_ab / n_b,
      jaccard    = n_ab / sum(a | b),
      # lift > 1: the pair appears together more often than chance
      lift       = (n_ab / n_city_restaurants) /
                   ((n_a / n_city_restaurants) * (n_b / n_city_restaurants))
    )
  })

combo_counts <- selected_flags |>
  count(Seafood, `Cajun/Creole`, Southern, name = "restaurants") |>
  arrange(desc(restaurants))

## ---- inclusion-rule ----
# Rule: a restaurant qualifies if it has AT LEAST ONE of the three categories,
# minus businesses that are festivals, cooking schools or tours.
selected_ids <- restaurant_categories |>
  filter(category %in% selected_categories) |>
  distinct(business_id)

excluded_non_dining <- new_orleans_restaurants |>
  st_drop_geometry() |>
  semi_join(selected_ids, by = "business_id") |>
  semi_join(restaurant_categories |> filter(category %in% non_dining_categories),
            by = "business_id") |>
  select(business_id, name, address, review_count, categories)

selected_restaurants <- new_orleans_restaurants |>
  semi_join(selected_ids, by = "business_id") |>
  anti_join(excluded_non_dining |> select(business_id), by = "business_id") |>
  mutate(
    is_seafood  = str_detect(categories, "\\bSeafood\\b"),
    is_cajun    = str_detect(categories, "Cajun/Creole"),
    is_southern = str_detect(categories, "\\bSouthern\\b"),
    category_group = pmap_chr(
      list(is_seafood, is_cajun, is_southern),
      \(s, c, so) paste(c("Seafood", "Cajun/Creole", "Southern")[c(s, c, so)],
                        collapse = " + ")
    )
  )

saveRDS(st_drop_geometry(selected_restaurants),
        "data/new_orleans/selected_restaurants.rds", compress = "xz")

## ---- boundaries ----
nsa_fix <- function(x) {
  x |> str_squish() |> str_to_title() |>
    str_replace("Mcdonogh", "McDonogh") |>
    str_replace("Village De Lest", "Village de L'Est") |>
    str_replace(" Dev$", " Development") |>
    str_replace("^St\\. ", "St. ")
}

wards <- st_read("data/boundaries/wards.geojson", quiet = TRUE) |>
  transmute(ward = as.integer(ward)) |>
  st_transform(analysis_crs) |>
  arrange(ward)

neighborhoods <- st_read("data/boundaries/neighborhoods.geojson", quiet = TRUE) |>
  transmute(neighborhood = nsa_fix(gnocdc_lab)) |>
  st_transform(analysis_crs)

# ZCTAs: Census approximations of ZIP codes. Keep those that lie mostly inside
# the city so ZIP areas that are almost entirely in Jefferson or St. Bernard
# Parish do not distort the comparison.
zcta_all <- zctas(cb = TRUE, year = 2020, progress_bar = FALSE) |>
  filter(str_starts(ZCTA5CE20, "70")) |>
  transmute(zcta = ZCTA5CE20) |>
  st_transform(analysis_crs)
zcta_all$zcta_area <- as.numeric(st_area(zcta_all))
st_agr(zcta_all) <- "constant"

zcta_city_share <- st_intersection(zcta_all, st_geometry(new_orleans_boundary)) |>
  mutate(city_share = as.numeric(st_area(geometry)) / zcta_area) |>
  st_drop_geometry() |>
  select(zcta, city_share)

zctas_city <- zcta_all |>
  inner_join(zcta_city_share, by = "zcta") |>
  filter(city_share >= min_zcta_city_share)

## ---- spatial-join ----
# Attach a ward, a ZIP area (ZCTA) and a neighborhood to each restaurant
selected_points <- selected_restaurants |>
  st_join(wards, join = st_within, left = TRUE) |>
  st_join(zctas_city |> select(zcta), join = st_within, left = TRUE) |>
  st_join(neighborhoods, join = st_within, left = TRUE)

stopifnot(nrow(selected_points) == nrow(selected_restaurants)) # no duplicates

# Readable labels: name each ward / ZIP by the neighborhoods that hold most of
# its selected restaurants
area_neighborhoods <- function(area_col) {
  selected_points |>
    st_drop_geometry() |>
    filter(!is.na(.data[[area_col]]), !is.na(neighborhood)) |>
    count(area = as.character(.data[[area_col]]), neighborhood) |>
    group_by(area) |>
    arrange(desc(n), .by_group = TRUE) |>
    summarise(main_neighborhoods = paste(head(neighborhood, 3), collapse = ", "),
              .groups = "drop")
}
ward_names <- area_neighborhoods("ward")
zcta_names <- area_neighborhoods("zcta")

## ---- join-reviews ----
# Filter the 476k New Orleans reviews down to the selected restaurants first
category_reviews <- reviews |>
  semi_join(st_drop_geometry(selected_points), by = "business_id") |>
  mutate(review_date = as_date(date), review_year = year(review_date))

## ---- all-reviewers ----
all_reviewer_summary <- category_reviews |>
  group_by(business_id) |>
  summarise(
    number_of_reviews_all_reviewers = n(),
    average_stars_all_reviewers     = mean(stars, na.rm = TRUE),
    median_stars_all_reviewers      = median(stars, na.rm = TRUE),
    .groups = "drop"
  )

## ---- reviewer-activity ----
reviewer_activity <- category_reviews |>
  count(user_id, name = "reviews_in_selected_categories")

threshold_table <- map_dfr(c(1, 2, 3, 5, 10, 20), \(k) {
  kept <- reviewer_activity |> filter(reviews_in_selected_categories >= k)
  tibble(
    min_reviews       = k,
    reviewers_kept    = nrow(kept),
    pct_reviewers     = nrow(kept) / nrow(reviewer_activity),
    reviews_covered   = sum(kept$reviews_in_selected_categories),
    pct_reviews       = sum(kept$reviews_in_selected_categories) / nrow(category_reviews)
  )
})

eligible_reviewers <- reviewer_activity |>
  filter(reviews_in_selected_categories >= min_reviewer_reviews)

## ---- normalize ----
reviewer_baselines <- category_reviews |>
  group_by(user_id) |>
  summarise(
    reviewer_mean         = mean(stars, na.rm = TRUE),
    reviewer_median       = median(stars, na.rm = TRUE),
    reviewer_review_count = n(),
    .groups = "drop"
  )

category_reviews_adjusted <- category_reviews |>
  left_join(reviewer_baselines, by = "user_id") |>
  mutate(
    normalized_mean_score   = stars - reviewer_mean,   # primary score
    normalized_median_score = stars - reviewer_median  # kept for comparison
  )

eligible_adjusted_reviews <- category_reviews_adjusted |>
  semi_join(eligible_reviewers, by = "user_id")

# Why the mean: median baselines of eligible reviewers are almost always whole
# or half stars, which makes the median-based score lumpy
eligible_baselines <- reviewer_baselines |>
  semi_join(eligible_reviewers, by = "user_id")
median_whole_share <- mean(eligible_baselines$reviewer_median %% 1 == 0)
median_at_4_or_5   <- mean(eligible_baselines$reviewer_median %in% c(4, 5))
mean_distinct      <- n_distinct(round(eligible_baselines$reviewer_mean, 2))
median_distinct    <- n_distinct(eligible_baselines$reviewer_median)
share_zero_median  <- mean(eligible_adjusted_reviews$normalized_median_score == 0)
share_zero_mean    <- mean(abs(eligible_adjusted_reviews$normalized_mean_score) < 1e-9)

## ---- restaurant-summary ----
restaurant_summary <- selected_points |>
  st_drop_geometry() |>
  select(business_id, name, address, postal_code, stars, review_count, is_open,
         category_group, is_seafood, is_cajun, is_southern,
         ward, zcta, neighborhood, latitude, longitude) |>
  left_join(all_reviewer_summary, by = "business_id") |>
  left_join(
    eligible_adjusted_reviews |>
      group_by(business_id) |>
      summarise(
        number_of_reviews_eligible_reviewers = n(),
        average_stars_eligible_reviewers     = mean(stars, na.rm = TRUE),
        average_normalized_score  = mean(normalized_mean_score, na.rm = TRUE),
        median_normalized_score   = median(normalized_mean_score, na.rm = TRUE),
        average_normalized_median = mean(normalized_median_score, na.rm = TRUE),
        .groups = "drop"
      ),
    by = "business_id"
  ) |>
  mutate(number_of_reviews_eligible_reviewers =
           coalesce(number_of_reviews_eligible_reviewers, 0L))

# Spread of single normalized reviews -> how many reviews give a precise mean
normalized_sd <- sd(eligible_adjusted_reviews$normalized_mean_score)
reviews_for_se_0.2 <- (normalized_sd / 0.2)^2

## ---- define-best ----
# A restaurant is RANKED if it is open (as of the Jan 2022 snapshot) and has
# enough reviews from eligible reviewers for its normalized score to be stable.
rank_restaurants <- function(min_rev = min_reviewer_reviews,
                             min_el  = min_eligible_reviews) {
  eligible <- reviewer_activity |>
    filter(reviews_in_selected_categories >= min_rev)
  category_reviews_adjusted |>
    semi_join(eligible, by = "user_id") |>
    group_by(business_id) |>
    summarise(n_el = n(), score = mean(normalized_mean_score), .groups = "drop") |>
    inner_join(restaurant_summary |> select(business_id, name, is_open, ward, zcta),
               by = "business_id") |>
    filter(is_open == 1, n_el >= min_el) |>
    arrange(desc(score)) |>
    mutate(rank = row_number())
}

ranked_restaurants <- restaurant_summary |>
  filter(is_open == 1,
         number_of_reviews_eligible_reviewers >= min_eligible_reviews) |>
  arrange(desc(average_normalized_score)) |>
  mutate(
    rank_adjusted = row_number(),
    rank_raw      = min_rank(desc(average_stars_all_reviewers)),
    rank_change   = rank_raw - rank_adjusted
  )

top10 <- ranked_restaurants |> slice_head(n = 10)

# The same restaurants ranked by ordinary Yelp-style averages (all reviewers)
top10_raw <- ranked_restaurants |>
  arrange(desc(average_stars_all_reviewers), desc(number_of_reviews_all_reviewers)) |>
  slice_head(n = 10)

## ---- threshold-sensitivity ----
# How the top 10 changes with the reviewer threshold and restaurant threshold
reviewer_sensitivity <- map_dfr(c(2, 3, 5, 10), \(k) {
  r <- rank_restaurants(min_rev = k)
  tibble(min_reviewer_reviews = k, restaurants_ranked = nrow(r),
         same_as_main_top10 = sum(head(r$business_id, 10) %in% top10$business_id),
         number_one = r$name[1])
})
restaurant_sensitivity <- map_dfr(c(10, 15, 20, 25, 30, 40), \(m) {
  r <- rank_restaurants(min_el = m)
  tibble(min_eligible_reviews = m, restaurants_ranked = nrow(r),
         same_as_main_top10 = sum(head(r$business_id, 10) %in% top10$business_id),
         number_one = r$name[1])
})

## ---- areas ----
# Each area is scored by the AVERAGE normalized score of its rated restaurants
# (open, with enough eligible reviews). Areas with fewer than
# min_area_restaurants rated restaurants are listed but not ranked.
summarise_areas <- function(rated, area_col) {
  rated |>
    filter(!is.na(.data[[area_col]])) |>
    group_by(area = as.character(.data[[area_col]])) |>
    summarise(
      rated_restaurants = n(),
      avg_normalized    = mean(average_normalized_score),
      avg_stars_all     = mean(average_stars_all_reviewers),
      .groups = "drop"
    ) |>
    mutate(enough_data = rated_restaurants >= min_area_restaurants) |>
    arrange(desc(enough_data), desc(avg_normalized))
}

ward_results <- summarise_areas(ranked_restaurants, "ward") |>
  left_join(ward_names, by = "area") |>
  mutate(label = paste("Ward", area))
zcta_results <- summarise_areas(ranked_restaurants, "zcta") |>
  left_join(zcta_names, by = "area") |>
  mutate(label = paste("ZIP", area))

## ---- geo-compare ----
# Shape of each area: length / width of the smallest rectangle that fits
# around it (1 = a square; 3 = three times as long as it is wide)
area_shape <- function(boundaries, area_col, system) {
  dims <- map_dfr(seq_len(nrow(boundaries)), \(i) {
    corners <- st_geometry(boundaries)[i] |>
      st_minimum_rotated_rectangle() |>
      st_coordinates()
    sides <- sqrt(rowSums(diff(corners[1:3, 1:2])^2))  # two adjacent sides
    tibble(length_km = max(sides) / 1000, width_km = min(sides) / 1000)
  })
  tibble(system = system, area = as.character(boundaries[[area_col]])) |>
    bind_cols(dims) |>
    mutate(elongation = length_km / width_km)
}
area_shapes <- bind_rows(
  area_shape(zctas_city, "zcta", "ZIP code (ZCTA)"),
  area_shape(wards, "ward", "Ward")
)

compare_system <- function(system, area_col, boundaries, results) {
  pts <- st_drop_geometry(selected_points)
  shp <- area_shapes |> filter(system == !!system)
  counts <- pts |> filter(!is.na(.data[[area_col]])) |>
    count(.data[[area_col]], name = "n")
  usable <- results |> filter(enough_data)
  tibble(
    `Geographic system`         = system,
    `Number of areas`           = nrow(boundaries),
    `Restaurants assigned`      = sum(!is.na(pts[[area_col]])),
    `Unmatched restaurants`     = sum(is.na(pts[[area_col]])),
    `Smallest area count`       = min(counts$n),
    `Largest area count`        = max(counts$n),
    `Largest area share`        = max(counts$n) / sum(counts$n),
    `Median length ÷ width`     = median(shp$elongation),
    `Areas over twice as long as wide` = sprintf("%d of %d", sum(shp$elongation > 2), nrow(shp)),
    `Average business stars`    = mean(pts$stars[!is.na(pts[[area_col]])]),
    `Areas with ≥ min rated`    = nrow(usable),
    `Rated restaurants in those`= sum(usable$rated_restaurants) /
                                    sum(results$rated_restaurants),
    `Best area`                 = usable$label[1],
    `Best area avg normalized score` = usable$avg_normalized[1]
  )
}

geo_comparison <- bind_rows(
  compare_system("ZIP code (ZCTA)", "zcta", zctas_city, zcta_results),
  compare_system("Ward", "ward", wards, ward_results)
)

# Area-level counts and averages for the comparison maps
area_map_data <- function(boundaries, area_col) {
  pts <- st_drop_geometry(selected_points)
  boundaries |>
    mutate(area = as.character(.data[[area_col]])) |>
    left_join(
      pts |> filter(!is.na(.data[[area_col]])) |>
        group_by(area = as.character(.data[[area_col]])) |>
        summarise(restaurants = n(), avg_stars = mean(stars), .groups = "drop"),
      by = "area"
    ) |>
    mutate(restaurants = coalesce(restaurants, 0L))
}
ward_map    <- area_map_data(wards, "ward")
zcta_map    <- area_map_data(zctas_city, "zcta")

# Robustness: is the best area the same if the restaurant threshold changes?
area_robustness <- map_dfr(c(15, 20, 25, 30, 40), \(m) {
  r <- restaurant_summary |>
    filter(is_open == 1, number_of_reviews_eligible_reviewers >= m)
  z <- summarise_areas(r, "zcta") |> filter(enough_data)
  w <- summarise_areas(r, "ward") |> filter(enough_data)
  show <- function(d, i, prefix = "") {
    sprintf("%s%s (%+.2f, %d rated)", prefix, d$area[i],
            d$avg_normalized[i], d$rated_restaurants[i])
  }
  tibble(
    min_eligible_reviews = m,
    best_zip     = show(z, 1),
    second_zip   = show(z, 2),
    best_zip_id  = z$area[1],
    usable_zips  = nrow(z),
    best_ward    = show(w, 1, "Ward "),
    best_ward_id = w$area[1],
    usable_wards = nrow(w)
  )
})

## ---- context ----
# The selected group compared with every New Orleans restaurant
city_context <- new_orleans_restaurants |>
  st_drop_geometry() |>
  mutate(group = if_else(business_id %in% selected_points$business_id,
                         "Seafood, Cajun/Creole & Southern", "All other restaurants")) |>
  group_by(group) |>
  summarise(restaurants = n(), avg_stars = mean(stars),
            median_reviews = median(review_count), share_open = mean(is_open == 1),
            .groups = "drop")

## ---- raw-files ----
# Raw file sizes in bytes, measured with `ls -l yelp_dataset/` after extraction
# (hard-coded so the report still renders after the raw files are deleted)
raw_files <- tibble(
  file  = c("yelp_academic_dataset_business.json",
            "yelp_academic_dataset_review.json",
            "yelp_academic_dataset_user.json",
            "yelp_academic_dataset_checkin.json",
            "yelp_academic_dataset_tip.json"),
  bytes = c(118863795, 5341868833, 3363329011, 286958945, 180604475),
  used  = c("Yes: read whole with stream_in()",
            "Yes: read in 250,000-line chunks",
            "No: reviewer activity comes from the review file",
            "No", "No")
)

## ---- figure-style ----
nola_colors <- c("Seafood" = "#2a7f8f", "Cajun/Creole" = "#b5452b",
                 "Southern" = "#c9a227")
nola_grey  <- "#cfc8bc"
nola_ink   <- "#1f2430"
nola_green <- "#1d4d4f"

theme_nola <- function(base_size = 12) {
  theme_minimal(base_size = base_size) +
    theme(
      plot.title       = element_text(face = "bold", size = rel(1.2), color = nola_ink),
      plot.subtitle    = element_text(color = "#4b5563", margin = margin(b = 8)),
      plot.caption     = element_text(color = "#6b7280", size = rel(0.75), hjust = 0),
      plot.title.position   = "plot",
      plot.caption.position = "plot",
      panel.grid.minor = element_blank(),
      panel.grid.major = element_line(color = "#ece6dc"),
      axis.text        = element_text(color = "#374151"),
      axis.title       = element_text(color = "#374151"),
      legend.position  = "bottom",
      strip.text       = element_text(face = "bold", hjust = 0, size = rel(1)),
      plot.background  = element_rect(fill = "white", color = NA),
      plot.margin      = margin(12, 14, 10, 12)
    )
}

theme_nola_map <- function(base_size = 12) {
  theme_nola(base_size) +
    theme(axis.text = element_blank(), axis.title = element_blank(),
          panel.grid.major = element_blank())
}

# Save every figure as a PNG in figures/ (viewable without running code) and
# show that same PNG in the report.
save_fig <- function(plot, name, width = 10, height = 6, dpi = 200) {
  dir.create("figures", showWarnings = FALSE)
  path <- file.path("figures", paste0(name, ".png"))
  ggsave(path, plot, width = width, height = height, dpi = dpi, bg = "white")
  knitr::include_graphics(path)
}
