# 06_budget.R
# Evidence for, and the allocation of, the $1,000,000 marketing budget.
#
# Spending figures come from `transactions_sample`, a sample of receipt lines,
# so they are smaller than a household's true spend. They are used only to
# compare segments with one another, never as absolute dollar forecasts.
#
# Creates: `segment_evidence`, `budget`

n_households <- nrow(customers)

segment_evidence <- customers %>%
  group_by(segment) %>%
  summarise(
    customers       = n(),
    pct_customers   = n() / n_households,
    predicted_return = mean(p_return),
    observed_return = mean(retained),
    spend_9m        = mean(monetary),
    spend_q3        = mean(monetary * recent_share),
    median_recency  = median(recency),
    median_frequency = median(frequency),
    .groups = "drop"
  ) %>%
  mutate(
    # Share of all feature-period spend held by the segment
    share_of_spend  = customers * spend_9m / sum(customers * spend_9m),
    # Spend expected to walk away next quarter if nothing changes
    q_value_at_risk = customers * (1 - predicted_return) * spend_q3,
    # Room to grow: gap between the segment's quarterly run-rate and the
    # Loyal Core's, for customers who are expected to come back
    growth_headroom = customers * predicted_return *
      pmax(spend_q3[segment == "Loyal Core"] - spend_q3, 0)
  )

budget <- tribble(
  ~segment,                ~goal,       ~action,                                                                                         ~allocation,
  "Steady Regulars",       "Grow",      "Personalised cross-category offers (fresh, private label), basket-building and second-trip-per-week incentives", 400000,
  "Loyal Core",            "Protect",   "Recognition and loyalty perks (early access, points multipliers, service), relevant offers; no blanket discounts", 230000,
  "New & Re-activated",    "Onboard",   "Welcome series and time-limited second/third-visit incentives in the first 90 days",              170000,
  "Valuable but Slipping", "Win back",  "Personal win-back offer on their own past categories plus outreach; stop if no response in 6 weeks", 40000,
  "Fading Light Shoppers", "Low touch", "Automated email/app reminders and seasonal digital coupons only",                                    60000,
  "Measurement reserve",   "Learn",     "Randomised hold-out groups in every segment, campaign tracking and a mid-year re-allocation",           100000
)

budget <- budget %>%
  left_join(segment_evidence %>% mutate(segment = as.character(segment)), by = "segment") %>%
  mutate(
    pct_budget    = allocation / sum(allocation),
    per_household = allocation / customers
  )

stopifnot(sum(budget$allocation) == 1e6)
