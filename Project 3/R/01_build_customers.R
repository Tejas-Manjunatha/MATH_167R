# 01_build_customers.R
# Build one row per household from the Complete Journey data.
#   Feature period : 2017-01-01 to 2017-09-30 (first 9 months)
#   Holdout period : 2017-10-01 to 2017-12-31 (last 3 months)
#   Outcome        : retained = 1 if the household buys anything in the holdout period
#
# Creates: `customers` (one row per household), `tx` (line items joined to products)

library(completejourney)
library(tidyverse)

data(transactions_sample)
data(demographics)
data(products)
data(coupon_redemptions)
data(campaigns)
data(campaign_descriptions)

feature_end   <- as.Date("2017-09-30")
holdout_start <- as.Date("2017-10-01")

# ---- Product roll-ups -------------------------------------------------------
# Department is too detailed (32 levels, many tiny), so departments are rolled up
# into shopping missions. Brand is already a two-level roll-up (National/Private).
fresh_depts   <- c("PRODUCE", "MEAT", "MEAT-PCKGD", "SEAFOOD", "SEAFOOD-PCKGD",
                   "DELI", "PASTRY", "SALAD BAR", "CHEF SHOPPE")
pantry_depts  <- c("GROCERY", "FROZEN GROCERY")
drug_gm_depts <- c("DRUG GM", "COSMETICS", "NUTRITION")

tx <- transactions_sample %>%
  mutate(date = as.Date(transaction_timestamp, tz = "America/New_York")) %>%
  left_join(products, by = "product_id") %>%
  mutate(
    discount = retail_disc + coupon_disc + coupon_match_disc,
    mission  = case_when(
      department %in% fresh_depts   ~ "Fresh",
      department %in% pantry_depts  ~ "Pantry",
      department %in% drug_gm_depts ~ "Drug & GM",
      TRUE                          ~ "Other"
    )
  )

feature_tx <- filter(tx, date <= feature_end)
holdout_tx <- filter(tx, date >= holdout_start)

# ---- Behavioural features (feature period only) -----------------------------
share_of <- function(x, total) if (total > 0) x / total else NA_real_

behaviour <- feature_tx %>%
  group_by(household_id) %>%
  summarise(
    recency           = as.numeric(feature_end - max(date)),
    tenure            = as.numeric(feature_end - min(date)),
    frequency         = n_distinct(basket_id),
    monetary          = sum(sales_value),
    product_diversity = n_distinct(product_id),
    category_count    = n_distinct(product_category, na.rm = TRUE),
    department_count  = n_distinct(department, na.rm = TRUE),
    active_months     = n_distinct(lubridate::month(date)),
    n_stores          = n_distinct(store_id),
    recent_share      = share_of(sum(sales_value[date > as.Date("2017-06-30")]), sum(sales_value)),
    discount_rate     = share_of(sum(discount), sum(sales_value + discount)),
    private_share     = share_of(sum(sales_value[brand == "Private"], na.rm = TRUE), sum(sales_value)),
    fresh_share       = share_of(sum(sales_value[mission == "Fresh"]), sum(sales_value)),
    drug_gm_share     = share_of(sum(sales_value[mission == "Drug & GM"]), sum(sales_value)),
    .groups = "drop"
  ) %>%
  mutate(avg_basket = monetary / frequency)

# ---- Marketing exposure and coupon response (full tables, feature period) ---
coupons_fp <- coupon_redemptions %>%
  filter(redemption_date <= feature_end) %>%
  count(household_id, name = "coupons_redeemed")

campaigns_fp <- campaigns %>%
  left_join(campaign_descriptions, by = "campaign_id") %>%
  filter(start_date <= feature_end) %>%
  count(household_id, name = "campaigns_received")

# ---- Holdout outcome --------------------------------------------------------
holdout <- holdout_tx %>%
  group_by(household_id) %>%
  summarise(holdout_spend = sum(sales_value), .groups = "drop")

# ---- Demographics -----------------------------------------------------------
demo <- demographics %>%
  mutate(family_size = as.integer(str_extract(as.character(household_size), "\\d"))) %>%
  select(household_id, family_size, age, income, household_comp)

# ---- Customer table ---------------------------------------------------------
customers_all <- behaviour %>%
  left_join(coupons_fp,   by = "household_id") %>%
  left_join(campaigns_fp, by = "household_id") %>%
  left_join(holdout,      by = "household_id") %>%
  left_join(demo,         by = "household_id") %>%
  mutate(
    coupons_redeemed   = replace_na(coupons_redeemed, 0L),
    campaigns_received = replace_na(campaigns_received, 0L),
    holdout_spend      = replace_na(holdout_spend, 0),
    retained           = as.integer(household_id %in% holdout_tx$household_id),
    has_demographics   = !is.na(family_size)
  )

# Households whose sampled feature-period lines total $0 have no spend mix,
# so they cannot be profiled; they are excluded (reported in the text).
excluded_zero_spend <- customers_all %>% filter(monetary <= 0)
customers <- customers_all %>% filter(monetary > 0)
