# 04_segments.R
# Turn k-means clusters into business segments.
#
# 1. Each cluster is named from its profile (not from its cluster number, which
#    k-means assigns arbitrarily): the cluster with the highest mean PC1 is the
#    loyal core, the one with the highest mean PC3 (momentum) is the new /
#    re-activated group, the lowest-PC1 remaining cluster is fading, and the last
#    one is the steady middle.
# 2. A business-rule overlay then pulls "valuable but slipping" households out of
#    whatever cluster they fell into: top-quartile spend, but no purchase in the
#    last 30+ days of the feature period. K-means cannot see this group because it
#    is small and sits between clusters, yet it needs a different action.
#
# Creates: `cluster_key`, `customers$segment`, `segment_levels`, `high_value_cut`

cluster_means <- customers %>%
  group_by(cluster) %>%
  summarise(PC1 = mean(PC1), PC3 = mean(PC3), .groups = "drop")

loyal_cl  <- cluster_means$cluster[which.max(cluster_means$PC1)]
new_cl    <- cluster_means %>% filter(cluster != loyal_cl) %>% slice_max(PC3, n = 1) %>% pull(cluster)
fading_cl <- cluster_means %>% filter(!cluster %in% c(loyal_cl, new_cl)) %>% slice_min(PC1, n = 1) %>% pull(cluster)
steady_cl <- setdiff(cluster_means$cluster, c(loyal_cl, new_cl, fading_cl))

segment_levels <- c("Loyal Core", "Valuable but Slipping", "Steady Regulars",
                    "New & Re-activated", "Fading Light Shoppers")

cluster_key <- tibble(
  cluster       = factor(c(loyal_cl, steady_cl, new_cl, fading_cl), levels = levels(customers$cluster)),
  cluster_label = c("Loyal Core", "Steady Regulars", "New & Re-activated", "Fading Light Shoppers")
)

high_value_cut <- quantile(customers$monetary, 0.75)
slipping_days  <- 30

customers <- customers %>%
  left_join(cluster_key, by = "cluster") %>%
  mutate(
    segment = if_else(monetary >= high_value_cut & recency > slipping_days,
                      "Valuable but Slipping", cluster_label),
    segment = factor(segment, levels = segment_levels)
  )
