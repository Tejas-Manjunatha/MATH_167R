# =============================================================================
# R/tool_data.R
# Data behind the Interactive Tool tab (interactive_tool.qmd).
#
# Run after R/analysis.R, which supplies the New Orleans restaurants, the ward,
# ZIP code (ZCTA) and neighborhood boundaries, and the report's ranked
# restaurants. The result is one JSON string, `finder_json`, that the page
# embeds. The map and filters then run in the browser (tool/finder.js), so the
# finished website still needs no R and no server.
# =============================================================================

## ---- tool-settings ----
# Food types offered in the filter must cover at least this many restaurants;
# rarer labels can still be found with the search box.
min_food_type_restaurants <- 8

# Yelp labels that are not a type of food. The report's list is reused, except
# that coffee and tea is kept because visitors do search for it.
tool_non_food <- c(setdiff(non_cuisine_labels, "Coffee & Tea"),
                   "Beer Bar", "Meat Shops", "Cheese Shops",
                   "Coffee Roasteries", "Ethnic Food")

geo_tolerance_m <- 15 # simplify boundaries (metres) so the page stays light

## ---- tool-restaurants ----
# Every restaurant inside the city boundary, minus festivals, cooking schools
# and tours (the same rule as the report), joined to its ward, ZIP code and
# neighborhood with the same spatial joins as the report.
non_dining_ids <- restaurant_categories |>
  filter(category %in% non_dining_categories) |>
  distinct(business_id)

tool_points <- new_orleans_restaurants |>
  anti_join(non_dining_ids, by = "business_id") |>
  select(business_id, name, address, latitude, longitude, stars,
         review_count, is_open, categories) |>
  st_join(wards, join = st_within, left = TRUE) |>
  st_join(zctas_city |> select(zcta), join = st_within, left = TRUE) |>
  st_join(neighborhoods, join = st_within, left = TRUE)

stopifnot(!anyDuplicated(tool_points$business_id)) # one area of each kind

## ---- tool-categories ----
# Each restaurant's Yelp labels, without the two that every row shares
tool_categories <- tool_points |>
  st_drop_geometry() |>
  select(business_id, categories) |>
  separate_rows(categories, sep = ",") |>
  mutate(category = str_squish(categories)) |>
  filter(!category %in% c("", "Restaurants", "Food")) |>
  distinct(business_id, category)

category_vocab <- sort(unique(tool_categories$category))

food_types <- tool_categories |>
  filter(!category %in% tool_non_food) |>
  count(category, name = "restaurants") |>
  filter(restaurants >= min_food_type_restaurants) |>
  pull(category)

restaurant_category_index <- tool_categories |>
  mutate(index = match(category, category_vocab) - 1L) |> # 0-based for JS
  group_by(business_id) |>
  summarise(cats = list(sort(index)), .groups = "drop")

## ---- tool-report-scores ----
# The report's reviewer-adjusted results, attached where they exist:
# group = one of the 629 Seafood / Cajun/Creole / Southern restaurants,
# score/rank = one of the 258 open restaurants with 25+ eligible reviews.
report_scores <- ranked_restaurants |>
  transmute(business_id,
            score = round(average_normalized_score, 2),
            rank  = rank_adjusted,
            elig  = number_of_reviews_eligible_reviewers)

tool_restaurants <- tool_points |>
  st_drop_geometry() |>
  left_join(restaurant_category_index, by = "business_id") |>
  left_join(report_scores, by = "business_id") |>
  mutate(
    cats  = map(cats, \(x) if (is.null(x)) integer(0) else x),
    group = as.integer(business_id %in% selected_restaurants$business_id),
    ward  = as.character(ward)
  ) |>
  arrange(stars, review_count) |> # best-rated dots are drawn last, on top
  transmute(name, address, zip = zcta, ward, hood = neighborhood,
            lat = latitude, lng = longitude, stars, reviews = review_count,
            open = is_open, cats, group, score, rank, elig)

## ---- tool-area-names ----
# Label each ZIP code and ward with the neighborhoods holding most of its
# restaurants, so "70117" also reads "Bywater, Marigny, St. Roch".
tool_area_names <- function(area_col) {
  tool_restaurants |>
    filter(!is.na(.data[[area_col]]), !is.na(hood)) |>
    count(area = .data[[area_col]], hood) |>
    group_by(area) |>
    arrange(desc(n), hood, .by_group = TRUE) |>
    summarise(label = paste(head(hood, 3), collapse = ", "), .groups = "drop") |>
    deframe() |>
    as.list()
}

## ---- tool-boundaries ----
# Boundaries as GeoJSON in longitude/latitude. ZIP areas are clipped to the
# city, because only restaurants inside the city are included.
as_geojson <- function(boundaries) {
  path <- tempfile(fileext = ".geojson")
  boundaries |>
    st_simplify(preserveTopology = TRUE, dTolerance = geo_tolerance_m) |>
    st_transform(4326) |>
    st_write(path, driver = "GeoJSON", quiet = TRUE,
             layer_options = c("RFC7946=YES", "COORDINATE_PRECISION=5"))
  paste(readLines(path, warn = FALSE), collapse = "")
}

city_outline <- new_orleans_boundary |> select(name = NAME)
st_agr(city_outline) <- "constant"

zip_shapes <- zctas_city |>
  select(zcta) |>
  st_set_agr("constant") |>
  st_intersection(st_geometry(city_outline)) |>
  filter(zcta %in% tool_restaurants$zip)
ward_shapes <- wards |> mutate(ward = as.character(ward))
hood_shapes <- neighborhoods |>
  group_by(neighborhood) |>
  summarise(.groups = "drop")

## ---- tool-json ----
tool_meta <- list(
  restaurants = nrow(tool_restaurants),
  open        = sum(tool_restaurants$open == 1),
  ranked      = nrow(report_scores),
  group       = nrow(selected_restaurants),
  last_review = format(max(as_date(reviews$date)), "%B %Y"),
  min_eligible_reviews = min_eligible_reviews,
  min_reviewer_reviews = min_reviewer_reviews
)

finder_data <- jsonlite::toJSON(
  list(
    meta      = lapply(tool_meta, jsonlite::unbox),
    cats      = category_vocab,
    food      = food_types,
    focus     = selected_categories,
    zipNames  = lapply(tool_area_names("zip"), jsonlite::unbox),
    wardNames = lapply(tool_area_names("ward"), jsonlite::unbox),
    r         = tool_restaurants
  ),
  dataframe = "columns", na = "null", digits = 5
)

finder_json <- sprintf(
  '{"data":%s,"geo":{"zip":%s,"ward":%s,"hood":%s,"city":%s}}',
  finder_data, as_geojson(zip_shapes), as_geojson(ward_shapes),
  as_geojson(hood_shapes), as_geojson(city_outline)
)
