# 05_logistic.R
# Logistic regression for P(household returns in the holdout period).
#
# * 70/30 train/test split, stratified on the outcome.
# * Candidate models are compared with 10-fold cross-validated ROC-AUC on the
#   training set only; the test set is used once, for the final model.
# * Multicollinearity is checked with variance inflation factors (VIF).
# * The probability cutoff is chosen on the training data (Youden's J).
#
# Creates: `model_df`, `train`, `test`, `model_specs`, `cv_results`, `vif_*`,
#          `final_fit`, `test_pred`, `test_metrics`, `threshold_table`,
#          `calibration`, `segment_perf`, `customers$p_return`

library(rsample)
library(yardstick)
library(car)

# ---- Modelling data: standardised behaviour + PCA scores + clusters ---------
model_df <- pca_input %>%
  mutate(across(everything(), ~ as.numeric(scale(.x)))) %>%
  bind_cols(customers %>% select(household_id, retained, PC1:PC5, cluster, segment, cluster_label)) %>%
  mutate(cluster_label = factor(cluster_label,
                                levels = c("Steady Regulars", "Loyal Core",
                                           "New & Re-activated", "Fading Light Shoppers")))

set.seed(167)
split <- initial_split(model_df, prop = 0.7, strata = retained)
train <- training(split)
test  <- testing(split)

behaviour_terms <- paste(pca_vars, collapse = " + ")

model_specs <- tribble(
  ~model,                         ~formula,
  "1. RFM only",                  "retained ~ recency + frequency + monetary",
  "2. All 16 behaviour variables", paste("retained ~", behaviour_terms),
  "3. PCA scores (PC1-PC5)",      "retained ~ PC1 + PC2 + PC3 + PC4 + PC5",
  "4. Cluster only",              "retained ~ cluster_label",
  "5. RFM + cluster",             "retained ~ recency + frequency + monetary + cluster_label",
  "6. PCA scores + cluster",      "retained ~ PC1 + PC2 + PC3 + PC4 + PC5 + cluster_label"
)

fit_glm <- function(f, data) glm(as.formula(f), data = data, family = binomial)

auc_of <- function(truth01, prob) {
  roc_auc_vec(factor(truth01, levels = c(1, 0)), prob, event_level = "first")
}

# ---- 10-fold cross-validation on the training data --------------------------
set.seed(167)
folds <- vfold_cv(train, v = 10, strata = retained)

cv_results <- model_specs %>%
  mutate(
    n_terms = map_int(formula, ~ length(coef(fit_glm(.x, train))) - 1L),
    cv_auc  = map_dbl(formula, function(f) {
      mean(map_dbl(folds$splits, function(s) {
        fit <- fit_glm(f, analysis(s))
        auc_of(assessment(s)$retained, predict(fit, assessment(s), type = "response"))
      }))
    }),
    aic = map_dbl(formula, ~ AIC(fit_glm(.x, train)))
  )

# ---- Multicollinearity ------------------------------------------------------
vif_full <- vif(fit_glm(model_specs$formula[2], train)) %>%
  enframe(name = "variable", value = "vif") %>%
  arrange(desc(vif))
vif_pca  <- vif(fit_glm(model_specs$formula[3], train))
vif_rfm  <- vif(fit_glm(model_specs$formula[1], train))

# Adding PCA scores on top of the variables they were built from is perfectly
# collinear: every PC is an exact linear combination of the 16 inputs.
fit_full_plus_pc <- fit_glm(paste("retained ~", behaviour_terms, "+ PC1 + PC2 + PC3"), train)
aliased_terms    <- names(coef(fit_full_plus_pc))[is.na(coef(fit_full_plus_pc))]

# ---- Final model ------------------------------------------------------------
# All six models are within ~0.01 CV-AUC of each other, so the simplest model
# whose CV-AUC is within 0.005 of the best is chosen: RFM only (3 terms).
best_cv_auc      <- max(cv_results$cv_auc)
final_model_name <- cv_results %>%
  filter(cv_auc >= best_cv_auc - 0.005) %>%
  slice_min(n_terms, n = 1, with_ties = FALSE) %>%
  pull(model)
final_formula    <- model_specs$formula[model_specs$model == final_model_name]
final_fit        <- fit_glm(final_formula, train)

# Cutoff chosen on the training data: maximise sensitivity + specificity - 1
train_prob <- predict(final_fit, train, type = "response")
cutoff_grid <- seq(0.30, 0.98, by = 0.01)
youden <- map_dbl(cutoff_grid, function(c) {
  pred <- as.integer(train_prob >= c)
  sens <- mean(pred[train$retained == 1] == 1)
  spec <- mean(pred[train$retained == 0] == 0)
  sens + spec - 1
})
chosen_cutoff <- cutoff_grid[which.max(youden)]

test_pred <- test %>%
  mutate(
    p_return = predict(final_fit, test, type = "response"),
    truth    = factor(if_else(retained == 1, "Returned", "Did not return"),
                      levels = c("Returned", "Did not return"))
  )

class_at <- function(p, c) factor(if_else(p >= c, "Returned", "Did not return"),
                                  levels = c("Returned", "Did not return"))

metrics_at <- function(c) {
  est <- class_at(test_pred$p_return, c)
  tibble(
    cutoff      = c,
    accuracy    = accuracy_vec(test_pred$truth, est),
    sensitivity = sens_vec(test_pred$truth, est),
    specificity = spec_vec(test_pred$truth, est),
    precision   = ppv_vec(test_pred$truth, est),
    npv         = npv_vec(test_pred$truth, est),
    flagged_at_risk = mean(est == "Did not return")
  )
}

threshold_table <- map_dfr(sort(unique(c(0.5, 0.7, 0.8, chosen_cutoff, 0.9, 0.95))), metrics_at)

test_auc <- roc_auc_vec(test_pred$truth, test_pred$p_return)
test_metrics <- metrics_at(chosen_cutoff) %>% mutate(roc_auc = test_auc)
test_conf    <- conf_mat(test_pred %>% mutate(est = class_at(p_return, chosen_cutoff)),
                         truth = truth, estimate = est)
roc_data     <- roc_curve(test_pred, truth, p_return)

# Test AUC of every candidate (reported for transparency, not used for selection)
cv_results <- cv_results %>%
  mutate(test_auc = map_dbl(formula, ~ auc_of(test$retained,
                                               predict(fit_glm(.x, train), test, type = "response"))))

# Calibration: deciles of predicted probability vs observed return rate
calibration <- test_pred %>%
  mutate(bin = ntile(p_return, 10)) %>%
  group_by(bin) %>%
  summarise(mean_pred = mean(p_return), obs_rate = mean(retained), n = n(),
            se = sqrt(obs_rate * (1 - obs_rate) / n), .groups = "drop")

brier <- mean((test_pred$p_return - test_pred$retained)^2)

# Performance within each business segment (test set)
segment_perf <- test_pred %>%
  group_by(segment) %>%
  summarise(
    n            = n(),
    non_returners = sum(retained == 0),
    observed     = mean(retained),
    predicted    = mean(p_return),
    auc          = if (n_distinct(retained) == 2 && min(table(retained)) >= 5)
                     auc_of(retained, p_return) else NA_real_,
    .groups = "drop"
  )

# Odds ratios for the final model
final_or <- broom::tidy(final_fit, conf.int = TRUE, exponentiate = TRUE)

# ---- Score every household with the final model (refit on all data) --------
scoring_fit <- fit_glm(final_formula, model_df)
customers <- customers %>%
  mutate(p_return = predict(scoring_fit, model_df, type = "response"))
