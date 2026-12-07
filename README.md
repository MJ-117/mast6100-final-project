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
R/06_evaluation.R     comparison, calibration, threshold analysis         (planned)
R/model_utils.R       shared splitting, cross-validation and metric code
run_all.R             runs every stage in order and writes a log
data/                 source CSV and data dictionary
figures/              every figure used in the report
output/               printed tables, model objects and run logs
report/               the report source and PDF
slides/               the five-page presentation
```

## How to run

From the project root:

```r
source("run_all.R")
```

The script prints every table it reports and writes a timestamped log to
`output/`. Individual stages can be rerun on their own, for example:

```r
source("R/00_setup.R")
source("R/02_eda.R")
```

Requirements: R 4.5 or later with dplyr, tidyr, readr, ggplot2, scales, MASS,
randomForest, rpart, rpart.plot and pROC. No Python or TensorFlow is required:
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
| 2026-12-08 | 6 | Model comparison, calibration, threshold and error analysis |
| 2026-12-09 | 7 | Report written and compiled |
| 2026-12-10 | 8 | Five-page slide deck prepared |
| 2026-12-11 | 9 | Final QA: clean-clone reproduction, README, submission ZIP |

The table is updated as each stage lands. The commit history is the primary
record; this table is a summary for the reader.

## Results

Results are reported in `report/` once stage 6 is complete. Every number in the
report is printed by the code in this repository: the run log in `output/` can
be compared against the report directly.

## Source and acknowledgements

The dataset is the public IBM Telco Customer Churn sample, cited in the report
and in `data/DATA_DICTIONARY.md`. The analysis code in this repository was
written for this project; no third-party analysis code was copied. Methods
follow the MAST6100 course material and the references listed in the report.
