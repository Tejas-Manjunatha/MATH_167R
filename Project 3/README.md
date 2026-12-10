# Project 3: Customer Segmentation, Retention Modeling, and a $1 Million Marketing Plan

**Question:** What kinds of customers does a grocery retailer have, which of them will come back, and how should it spend a $1,000,000 marketing budget across them?

### [View the complete report →](https://raw.githack.com/Tejas-Manjunatha/MATH_167R/main/Project%203/project_3_report.html)

GitHub shows HTML files as source code, so the link above opens the rendered report through [raw.githack.com](https://raw.githack.com). To view it offline, download the repository and open `project_3_report.html` (it is self-contained, with all figures and styling embedded).

## Executive summary

Using the dunnhumby **Complete Journey** data (`completejourney` R package), I built one row per household from January–September 2017 and predicted whether each household bought again in October–December 2017. Of 2,325 households, 86% returned.

- **PCA** on 16 behaviour variables: PC1 = *overall engagement* (43% of variance), PC2 = *basket mix* (discounted fresh/private-label food vs. drug & GM), PC3 = *momentum* (spending speeding up vs. fading).
- **K-means** on PC1–PC3 with **k = 4**, chosen on elbow, silhouette, cluster size, stability across reseeds (mean ARI 0.96) and actionability. The clusters overlap (average silhouette 0.31), so they are treated as business groupings rather than natural customer types. Together with one business-rule overlay, they give **five segments**:

| Segment | Households | Share of spend | Predicted return | Budget |
|---|---:|---:|---:|---:|
| Loyal Core | 705 | 66% | 97% | $230,000 |
| Valuable but Slipping (overlay) | 37 | 3% | 93% | $40,000 |
| Steady Regulars | 883 | 25% | 91% | $400,000 |
| New & Re-activated | 328 | 3% | 77% | $170,000 |
| Fading Light Shoppers | 372 | 2% | 59% | $60,000 |
| Measurement reserve (control groups, tracking) | — | — | — | $100,000 |

- **Logistic regression** (70/30 split, 10-fold CV for model selection): recency + frequency + monetary reaches test ROC-AUC = 0.82 and is well calibrated. Adding PCA scores or clusters does not improve it. The 16 raw variables are badly collinear (VIF up to 428), and PCA scores plus the raw variables are perfectly collinear (aliased).
- **Recommendation:** the most money goes to **Steady Regulars**, the largest group with the most room to grow, **not** to the Loyal Core. The Loyal Core has the highest predicted return, but most of those households would come back anyway. *Valuable but Slipping* gets a small budget with a six-week stop rule, because the holdout quarter does not show further decline for that group. Every segment keeps a randomized control group so the company can measure which spending actually caused additional purchases.

## Deliverables checklist

| Required deliverable | Where to find it |
|---|---|
| 1. Quarto report rendered to HTML | `project_3_report.qmd` → `project_3_report.html` |
| 2. R script / R project with the analysis code | `R/01_build_customers.R` … `R/06_budget.R`, run end to end by `R/run_all.R` |
| 3. README (summary, reproduction, Git structure) | this file |
| 4. PCA analysis (explained variance, loading interpretation) | Report §4 |
| 5. K-means analysis (choice of k, cluster sizes, diagnostics) | Report §5 |
| 6. Segmentation table (labels, evidence, marketing actions) | Report §6, *Segment table* |
| 7. Logistic regression evaluated on held-out data | Report §7 |
| 8. $1 million allocation table and written justification | Report §2 |

The report follows the suggested structure (executive summary, budget, data, PCA, k-means, segments, logistic regression). It ends with answers to the ten project questions (§8), limitations (§9) and reproducibility notes (§10).

## How to reproduce

Built and tested with R 4.6.1 and Quarto 1.11.9. Install the packages once:

```r
install.packages(c("completejourney", "tidyverse", "tidymodels",
                   "cluster", "car", "knitr", "scales", "patchwork"))
```

(`tidymodels` supplies `rsample`, `yardstick` and `broom`, which the modelling script uses.)

Then, from the `Project 3` folder:

```bash
# Run the whole analysis without Quarto (prints the key results and writes output/*.csv)
Rscript R/run_all.R

# Render the report to a self-contained HTML file
quarto render project_3_report.qmd
```

All data ship inside the `completejourney` package, so nothing needs to be downloaded. Seeds are fixed (`set.seed(167)`), so the clusters, train/test split and models are reproduced exactly.

## Folder layout

```text
Project 3/
├── README.md                        this file
├── project_3_report.qmd             Quarto report (source)
├── project_3_report.html            rendered report (self-contained)
├── R/
│   ├── 01_build_customers.R         feature/holdout split, one row per household
│   ├── 02_pca.R                     PCA on 16 standardized behaviour variables
│   ├── 03_kmeans.R                  k-means on PC1-PC3, diagnostics for k = 2..6
│   ├── 04_segments.R                clusters -> named business segments (+ overlay)
│   ├── 05_logistic.R                logistic models, CV, VIF, cutoff, calibration
│   ├── 06_budget.R                  segment evidence and the $1M allocation
│   └── run_all.R                    runs 01-06 and writes output/
├── styles/
│   └── blonde_blazer.scss           report theme (bright and deep blues with gold accents on white)
├── output/
│   ├── customer_segments.csv        household_id, segment, cluster, p_return, ...
│   └── budget_allocation.csv        the allocation table
└── .gitignore
```

The report runs the scripts in `R/` in order at the top, then shows each script's code (folded) in the section it belongs to. The report and `run_all.R` therefore always produce the same numbers. The table-of-contents sidebar is currently switched off. To turn it back on, set `toc: true` in the report's YAML header and uncomment the three `toc-` lines below it.

## How the Git repository is structured

The repository [`MATH_167R`](https://github.com/Tejas-Manjunatha/MATH_167R) holds one folder per course project (`Project 1/`, `Project 2/`, `Project 3/`), each self-contained with its own README, code and rendered output. Work happens on the `main` branch, with commits grouped by project (for example *"Project 2 Files"*, *"HTML Link fix"*). Within this project:

- **Committed:** the Quarto source and rendered HTML, all R scripts, the theme stylesheet, the README and the small CSV outputs.
- **Not committed** (see `.gitignore`): the course's assignment instructions (`project_3_customer_segmentation_retention.*`), Quarto's cache (`.quarto/`, `*_files/`) and R/OS clutter (`.Rhistory`, `.RData`, `.DS_Store`). No raw data is stored in the repository, because the data come from the `completejourney` package.
