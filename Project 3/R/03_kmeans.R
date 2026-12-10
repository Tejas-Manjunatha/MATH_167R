# 03_kmeans.R
# K-means on the first three PCA scores (engagement, basket mix, momentum).
# Compares k = 2..6 on within-cluster sum of squares, silhouette width,
# cluster sizes and stability across random starts.
#
# Creates: `km_input`, `k_diagnostics`, `km_final`, `customers$cluster`

library(cluster)

n_pcs_cluster <- 3
km_input <- pca_fit$x[, 1:n_pcs_cluster]
km_dist  <- dist(km_input)

# Adjusted Rand index: agreement between two partitions (1 = identical, 0 = chance)
adj_rand <- function(a, b) {
  tab   <- table(a, b)
  n     <- sum(tab)
  index <- sum(choose(tab, 2))
  rows  <- sum(choose(rowSums(tab), 2))
  cols  <- sum(choose(colSums(tab), 2))
  expct <- rows * cols / choose(n, 2)
  (index - expct) / ((rows + cols) / 2 - expct)
}

fit_k <- function(k, seed, nstart = 50) {
  set.seed(seed)
  kmeans(km_input, centers = k, nstart = nstart, iter.max = 100)
}

k_diagnostics <- map_dfr(2:6, function(k) {
  ref <- fit_k(k, seed = 167)
  # Stability: refit with 20 different seeds (10 starts each), compare to reference
  stab <- map_dbl(1:20, ~ adj_rand(ref$cluster, fit_k(k, seed = .x, nstart = 10)$cluster))
  tibble(
    k             = k,
    tot_withinss  = ref$tot.withinss,
    pct_explained = ref$betweenss / ref$totss,
    avg_sil       = mean(silhouette(ref$cluster, km_dist)[, "sil_width"]),
    smallest_pct  = min(ref$size) / length(ref$cluster),
    sizes         = paste(sort(ref$size, decreasing = TRUE), collapse = " / "),
    stability_mean = mean(stab),
    stability_min  = min(stab)
  )
})

k_final  <- 4
km_final <- fit_k(k_final, seed = 167)

# Robustness: does clustering on all Kaiser PCs (eigenvalue > 1) give the same groups?
set.seed(167)
km_kaiser <- kmeans(pca_fit$x[, 1:n_pcs_kaiser], centers = k_final, nstart = 50, iter.max = 100)
ari_3pc_vs_kaiser <- adj_rand(km_final$cluster, km_kaiser$cluster)

sil_final <- silhouette(km_final$cluster, km_dist)

customers <- customers %>%
  mutate(cluster = factor(km_final$cluster))
