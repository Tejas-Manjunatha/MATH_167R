# Where to Find the Best Seafood, Cajun/Creole & Southern Food in New Orleans

**Research question:** Where can a visitor find the best seafood, Cajun/Creole and Southern restaurants in New Orleans, and do wards or ZIP codes better identify where the most reliably high-rated options are?

### [View the complete report →](https://raw.githack.com/Tejas-Manjunatha/MATH_167R/main/Project%202/docs/yelp_new_orleans_project.html)

### [Open the Interactive Tool →](https://raw.githack.com/Tejas-Manjunatha/MATH_167R/main/Project%202/docs/interactive_tool.html)

The report is a small Quarto website with two tabs: **Report** (this analysis) and **Interactive Tool**, a map-based search of all 2,193 restaurants inside New Orleans that filters by food type, ZIP code, ward, neighborhood and rating. GitHub shows HTML files as source code, so the links above open the rendered site through [raw.githack.com](https://raw.githack.com), a free service that serves the files in [`docs/`](docs/) straight from this repository. To view it offline instead, download the repository and open `docs/index.html`.

## Executive summary

I filtered 6,990,280 Yelp reviews down to the 246,470 written about 629 New Orleans Seafood, Cajun/Creole and Southern restaurants. I then ranked the restaurants by how far *experienced* reviewers rated each one above or below their own usual rating. **Tito's Ceviche & Pisco, Restaurant August and Brigtsen's** come out on top. **ZIP codes** are the better way to divide the city for this question. **ZIP 70117** (Bywater, Marigny, St. Roch) has the highest average reviewer-adjusted score at every review threshold tested, with 70115 (Uptown) and 70119 (Mid-City) next.

## Main findings

1. **The best restaurants are spread out.** The top 10 span 8 different ZIP codes, from Uptown (Tito's) to the Warehouse District (Restaurant August) to New Orleans East (Castnet Seafood). There is no single "restaurant row" for this food.
2. **The tourist core is not where the best-scoring restaurants are.** ZIP 70117's rated restaurants average +0.07 stars above experienced reviewers' usual rating. The French Quarter and CBD ZIP codes (70112, 70116 and 70130) average -0.09. The lead is small (0.03 stars over 70115), but 70117 stays on top at all 5 review thresholds tested.
3. **ZIP codes beat wards for this question.** Eight ZIP codes have enough rated restaurants to compare, meeting the project's requirement of at least 7 areas. ZIP codes are part of every modern address (Yelp stores them in `postal_code`), while most ward lines date from 1852–1874 and today mainly number voting precincts. ZIP codes are also compact: the median ZIP code is 1.3 times as long as it is wide, against 3.1 for wards, which are long strips running back from the river.
4. **Reviewer habits matter.** Adjusting for how generous each reviewer is lifts old-line Creole dining rooms (Arnaud's, Galatoire's) and lowers some casual favourites.

![Top 10 restaurants on a ZIP code map](figures/fig_top10_map.png)

![Average reviewer-adjusted score by ZIP code](figures/fig_zip_ranking.png)

![ZIP codes vs. wards](figures/fig_zip_vs_ward.png)

## Data and methods

| Step | What was done |
|---|---|
| Data | [Yelp Open Dataset](https://business.yelp.com/data/resources/open-dataset/): the business and review JSON files. Ward and neighborhood boundaries come from [data.nola.gov](https://data.nola.gov); Census place and ZCTA boundaries from TIGER/Line via `tigris` |
| Import | The 5.3 GB review file is read in 250,000-line chunks. Only reviews of New Orleans restaurants are parsed, and the review text is dropped. Saved as compressed `.rds` (15 MB) |
| New Orleans restaurant | Yelp category includes `Restaurants`, and the point lies inside the official New Orleans Census place boundary. 57 restaurants labelled "New Orleans" are in suburbs and are excluded |
| Categories | Seafood, Cajun/Creole or Southern (at least one), chosen using category counts and co-occurrence. Festivals, cooking schools and tours are removed |
| Normalized score | Stars minus the reviewer's **mean** rating within the group, for reviewers with 5+ reviews in the group |
| "Best" restaurant | Open, with 25+ eligible reviews, ranked by average normalized score |
| "Best" area | Highest average normalized score of its rated restaurants, among ZIP codes with 8+ rated restaurants |

## Repository layout

```text
├── README.md                        this page
├── _quarto.yml                      website settings (two tabs)
├── yelp_new_orleans_project.qmd     Report tab
├── interactive_tool.qmd             Interactive Tool tab (restaurant search map)
├── docs/                            rendered website
├── figures/                         every figure as a PNG
├── R/
│   ├── import.R                     large-file JSON import -> data/new_orleans/*.rds
│   ├── analysis.R                   cleaning, joins, spatial joins, ratings
│   └── tool_data.R                  data for the Interactive Tool, as JSON
├── tool/finder.js                   filters, map and results list (runs in the browser)
├── data/
│   ├── new_orleans/                 filtered .rds outputs from import.R (local only)
│   └── boundaries/                  ward and neighborhood GeoJSON (data.nola.gov)
├── styles/nola.scss                 report design
├── renv.lock                        package versions
└── .gitignore                       keeps Yelp's raw and filtered data out of Git
```

## Reproducing the project

1. Download the Yelp Open Dataset from <https://business.yelp.com/data/resources/open-dataset/> and extract the JSON files into `yelp_dataset/` in the project folder.
2. Restore the packages: `renv::restore()`.
3. Import once (about 7 minutes): `Rscript R/import.R`.
4. Render the website: `quarto render` (writes to `docs/`).

**Why the raw data is not on GitHub.** The raw JSON files total about 9.3 GB. That is far beyond GitHub's 100 MB file limit, and Yelp's dataset license does not allow redistribution. `yelp_dataset/` is listed in `.gitignore`, and so is `data/new_orleans/`: the filtered `.rds` files (15 MB) are still Yelp's data, so they stay local as well and are rebuilt with `R/import.R`. The finished website in `docs/` can be viewed without running any code or downloading any data.

## Source code

- [Data import code](R/import.R)
- [Analysis code](R/analysis.R)
- [Quarto source](yelp_new_orleans_project.qmd)
- [Interactive Tool data](R/tool_data.R) and [browser code](tool/finder.js)
