# 02_pca.R
# PCA on standardised behavioural variables.
# Skewed counts and dollar amounts are log-transformed first so that a handful
# of very heavy shoppers do not dominate the components.
#
# Creates: `pca_input`, `pca_fit`, `pca_var`, `pca_loadings`, `customers` (+ PC scores)

pca_vars <- c("recency", "frequency", "monetary", "avg_basket", "product_diversity",
              "category_count", "department_count", "active_months", "n_stores",
              "recent_share", "discount_rate", "private_share", "fresh_share",
              "drug_gm_share", "coupons_redeemed", "campaigns_received")

pca_input <- customers %>%
  transmute(
    recency            = log1p(recency),
    frequency          = log(frequency),
    monetary           = log1p(monetary),
    avg_basket         = log1p(avg_basket),
    product_diversity  = log(product_diversity),
    category_count     = log1p(category_count),
    department_count,
    active_months,
    n_stores,
    recent_share,
    discount_rate,
    private_share,
    fresh_share,
    drug_gm_share,
    coupons_redeemed   = log1p(coupons_redeemed),
    campaigns_received
  )

pca_fit <- prcomp(pca_input, center = TRUE, scale. = TRUE)

pca_var <- tibble(
  pc         = seq_along(pca_fit$sdev),
  eigenvalue = pca_fit$sdev^2,
  prop       = eigenvalue / sum(eigenvalue),
  cum_prop   = cumsum(prop)
)

# Sign convention: make PC1 point toward MORE engagement and PC3 toward MORE
# recent activity, so that "high score = more" reads naturally.
if (pca_fit$rotation["frequency", "PC1"] < 0) {
  pca_fit$rotation[, "PC1"] <- -pca_fit$rotation[, "PC1"]
  pca_fit$x[, "PC1"]        <- -pca_fit$x[, "PC1"]
}
if (pca_fit$rotation["recent_share", "PC3"] < 0) {
  pca_fit$rotation[, "PC3"] <- -pca_fit$rotation[, "PC3"]
  pca_fit$x[, "PC3"]        <- -pca_fit$x[, "PC3"]
}
if (pca_fit$rotation["discount_rate", "PC2"] < 0) {
  pca_fit$rotation[, "PC2"] <- -pca_fit$rotation[, "PC2"]
  pca_fit$x[, "PC2"]        <- -pca_fit$x[, "PC2"]
}
pca_loadings <- pca_fit$rotation %>% as_tibble(rownames = "variable")

n_pcs_kaiser <- sum(pca_var$eigenvalue > 1)

customers <- customers %>%
  bind_cols(as_tibble(pca_fit$x[, 1:5]))
