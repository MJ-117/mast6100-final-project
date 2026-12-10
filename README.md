# MAST6100 Final Project: Predicting Customer Churn

**Module:** MAST6100 Machine Learning and Deep Learning
**Author:** MJ-117
**Deadline:** 11 December 2026

## Research question

> How well can a customer's account and service attributes predict whether they
> will churn, and does a neural network improve on classical classifiers at the
> decision threshold a retention team would actually use?

The question is a classification problem with a binary target (`churn`). It is
useful rather than academic: a retention team can act on a predicted risk only
if the model separates leavers from stayers well enough, and only if the
threshold is chosen to match the cost of a wasted retention offer against the
cost of a lost customer.

## Data

IBM Telco Customer Churn, a public sample published by IBM with its watsonx
sample notebooks. The copy used here is the one maintained in the IBM GitHub
repository `IBM/telco-customer-churn-on-icp4d`.

- 7,043 customers and 20 predictors (19 after the identifier is dropped)
- Target: `Churn`, 1,869 Yes (26.54%) and 5,174 No
- One variable with missing values: `TotalCharges`, 11 blanks (0.16% of rows)
- The dataset is not used in the course, and is not one of the standard examples
  the brief excludes (Iris, MNIST, Boston Housing)
- Limitation: it is a single cross-section from one North American telecoms
  provider, so the results describe that customer base, not the industry

The file is downloaded automatically by `R/01_data_audit.R` if it is missing.
`data/DATA_DICTIONARY.md` documents every variable and every cleaning decision.

## Repository layout

```
R/00_setup.R          paths, packages, plotting theme, helpers
R/01_data_audit.R     download, audit, cleaning, saved modelling table
R/02_eda.R            exploratory figures and association tables
R/03_models.R         logistic and LDA specifications, split and cross-validation
R/04_trees.R          classification tree and random forest tuning
R/05_neural_network.R neural network trained from scratch in base R
R/06_evaluation.R     test comparison, calibration, thresholds, error analysis
R/model_utils.R       shared splitting, cross-validation and metric code
run_all.R             runs every stage in order and writes a log
data/                 source CSV and data dictionary
figures/              every figure used in the report
output/               printed tables, model objects and run logs
report/               the report source and PDF
slides/               the five-page deck: PPTX, HTML source and renders
docs/                 the analysis plan written before the work
```

## How to run

From the project root:

```r
source("run_all.R")
```

The script prints every table it reports and writes a timestamped log to
`output/`. Stages depend on the ones before them: stage 1 creates the cleaned
table, stage 3 creates the split and the fitted models, and stages 4 to 6 read
them. To rerun one stage, run its prerequisites first, for example:

```r
source("R/00_setup.R")
source("R/01_data_audit.R")
source("R/02_eda.R")
```

Stages 4, 5 and 6 additionally require stage 3.

Requirements: R 4.5 or later with dplyr, tidyr, readr, ggplot2, scales, MASS,
randomForest, rpart, rpart.plot, pROC, car and MLmetrics. No Python or
TensorFlow is required:
the neural network is implemented in base R so that the forward pass, the
backward pass and the gradient step are all visible in the code.

## Work log

The brief asks for meaningful commits throughout development. Each stage below
is a separate commit, with the five fields the brief requires (Task, Changes,
Testing, Issues, Resolution) in the commit message.

| Date | Stage | What was done |
|---|---|---|
| 2026-12-04 | 1 | Repository set up; data downloaded and audited; cleaning rules applied and checked |
| 2026-12-04 | 2 | Exploratory analysis; five figures; association tables |
| 2026-12-06 | 3 | Logistic regression and LDA fitted; cross-validation harness built; chosen GLM at CV AUC 0.847 |
| 2026-12-06 | 4 | Classification tree and random forest tuned; CV AUC 0.809 and 0.829 |
| 2026-12-07 | 5 | Neural network built and tuned; best CV AUC 0.840 with one hidden layer of 16 |
| 2026-12-08 | 6 | Test comparison, Platt calibration, CV-chosen thresholds, DeLong tests, error profile |
| 2026-12-09 | 7 | Report written and compiled: 10 pages, source and PDF in report/ |
| 2026-12-09 | 8 | Five-page deck built: 16:9 PPTX, HTML source and rendered slides |
| planned | 9 | Final QA: clean-clone reproduction, README, submission ZIP |

Rows dated 4 to 9 December are committed work. Rows marked planned are not yet
in the repository; the table is updated as each one lands.

The table is updated as each stage lands. The commit history is the primary
record; this table is a summary for the reader.

## Results

Held-out test set (2,114 customers), predicted once after all model choices were
fixed on the development rows:

| Model | AUC | PR-AUC | Brier |
|---|---|---|---|
| Logistic regression | 0.852 | 0.665 | 0.132 |
| LDA | 0.847 | 0.655 | 0.134 |
| Neural net (16) | 0.843 | 0.647 | 0.136 |
| Random forest | 0.843 | 0.638 | 0.141 |
| Neural net (32-16) | 0.841 | 0.634 | 0.139 |
| Classification tree | 0.816 | 0.541 | 0.141 |

Every difference from the logistic model is significant in a paired DeLong test
(p < 0.01). The logistic model is also the best calibrated (slope 0.984); the raw
random forest has slope 0.729 and needs Platt scaling, which brings it to 1.028.
At a cost rule of 50 per offer against 500 per lost customer (contact when the
predicted risk exceeds 0.10), the calibrated forest gives the lowest expected
cost per 1,000 customers in this sample (37,796 against 39,026 for the logistic
model, 38,458 for the two-layer net, 50,000 for a campaign to everyone and
132,687 for no campaign). Every number above is printed by the code and stored
in `output/`.

Caveats to carry into the report:

- Model choices and thresholds were made on cross-validation. The test set was
  predicted once, after those choices were fixed, so its numbers are the honest
  ones but a small amount of selection remains across the seven comparisons.
- The five DeLong tests are not adjusted for multiple comparisons.
- Subgroup AUCs for one-year and two-year contracts rest on 52 and 16 churners
  in the test set, so they are indicative rather than precise.
- The campaign cost is a decision-cost comparison under the assumption that an
  offer prevents churn, not a causal estimate of retention.
- 22 rows repeat an earlier row on all 20 content columns; 7 of those profiles
  appear on both sides of the split. They are kept, and the overlap is a
  limitation rather than a claim of independence.
- The two neural networks train on 85% of each fold because 15% is held out for
  early stopping, while the other models use all rows. Their AUC gap to the
  logistic model is therefore, if anything, conservative.
- The random forest predicts exactly 0 for 150 test rows, so its log loss
  depends on the probability floor; AUC and Brier do not. This is one reason the
  raw forest is calibrated before its probabilities are used.
- The seven service variables collapse "service not applicable" into "No", which
  attenuates their pooled association with churn; stage 2 reports the
  within-internet Cramer's V alongside the pooled value.

## Source and acknowledgements

The dataset is the public IBM Telco Customer Churn sample, cited in the report
and in `data/DATA_DICTIONARY.md`. The analysis code in this repository was
written for this project; no third-party analysis code was copied. Methods
follow the MAST6100 course material and the references listed in the report.
