# run_all.R
# Run the full Project 3 analysis from the command line (no Quarto needed):
#   Rscript R/run_all.R            (from the "Project 3" folder)
# The Quarto report sources these same scripts, so both always agree.

suppressPackageStartupMessages({
  source("R/01_build_customers.R")  # customer table + holdout outcome
  source("R/02_pca.R")              # PCA on 16 behavioural variables
  source("R/03_kmeans.R")           # k-means on PC1-PC3, choice of k
  source("R/04_segments.R")         # clusters -> business segments
  source("R/05_logistic.R")         # logistic regression for return
  source("R/06_budget.R")           # $1M allocation
})

cat("Households analysed:", nrow(customers), "\n")
cat("Holdout return rate:", round(mean(customers$retained), 3), "\n\n")

cat("Choice of k:\n")
print(k_diagnostics %>% select(k, avg_sil, pct_explained, smallest_pct, stability_mean))

cat("\nLogistic model comparison (10-fold CV on training data):\n")
print(cv_results %>% select(model, n_terms, cv_auc, aic, test_auc))

cat("\nFinal model:", final_model_name, " | test ROC-AUC:", round(test_auc, 3),
    " | cutoff:", chosen_cutoff, "\n\n")

cat("Budget:\n")
print(budget %>% select(segment, customers, predicted_return, spend_9m, allocation, pct_budget))

dir.create("output", showWarnings = FALSE)
write_csv(customers %>% select(household_id, segment, cluster, p_return, retained,
                               recency, frequency, monetary, PC1:PC3),
          "output/customer_segments.csv")
write_csv(budget, "output/budget_allocation.csv")
cat("\nWrote output/customer_segments.csv and output/budget_allocation.csv\n")
