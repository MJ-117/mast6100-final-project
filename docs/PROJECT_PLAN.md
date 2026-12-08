# Project plan and analysis design

This note records what will be done, in what order, and why, before the work is
done. It is committed early so the design can be assessed separately from the
results.

## 1. Question and scope

Research question: how well do customer account and service attributes predict
churn, and does a neural network improve on classical classifiers at the
threshold a retention team would use?

Sub-questions:

1. Which variables carry most of the signal, and is the effect additive?
2. How much does each model gain over the naive rule that nobody churns?
3. At a fixed operating point (for example 80% sensitivity), which model gives
   the fewest false alarms?
4. Are the predicted probabilities calibrated, or only well ranked?

Scope: binary classification, one cross-sectional sample, no causal claims, no
time-series validation.

## 2. Data split

- Stratified 70/30 split, seed 2026: 4,929 rows for development and 2,114 for a
  single held-out test.
- The test set is created once, in `R/03_models.R`, and is not used for tuning.
- Model selection uses 5-fold stratified cross-validation inside the development
  set only. Mean and standard deviation across folds are reported.
- The holdout is touched once, after the model and threshold are fixed, so the
  reported test performance is not selected.

## 3. Models

| Model | Role | Key settings |
|---|---|---|
| Logistic regression (GLM) | required baseline, interpretable | all main effects; VIF check; reduced specification compared by CV |
| Linear discriminant analysis | classical generative alternative | same predictors, prior estimated from the data |
| Classification tree | transparent nonlinear baseline | cost-complexity pruning, cp tuned by CV |
| Random forest | bagged ensemble, variance reduction | mtry tuned over 2, 4, 6; 500 trees for tuning, 1,000 for the final fit |
| Neural network (2 hidden layers) | required deep learning model | 32 and 16 ReLU units, dropout-free, L2 penalty, mini-batch SGD with momentum, early stopping on a validation fold |

The neural network is written from scratch in base R (`R/mlp.R`), not through a
deep learning library. The course code in Week 8 does the same, and writing it
out makes the forward pass, the loss, the backward pass and the update rule
visible and examinable. It also removes a heavy TensorFlow dependency that the
marker may not have.

## 4. Preprocessing

- Factors are one-hot encoded for the models that need a numeric matrix
  (LDA internally, neural network explicitly). The GLM and the tree use factors
  directly.
- Numeric predictors are standardised (mean 0, standard deviation 1) for the
  neural network only. Trees and the GLM do not need scaling, and scaling would
  make the GLM coefficients harder to read.
- No imputation is needed: the cleaned table has no missing values.
- No resampling of the training set. Class imbalance is handled by choosing a
  threshold on the predicted probability, not by inventing synthetic customers,
  because the probabilities are part of what the retention team needs.

## 5. Evaluation

Primary metric: AUC, because it measures ranking across all thresholds and does
not depend on the class balance of the test set.

Secondary metrics:

- PR-AUC, which is more informative than AUC when the positive class is 26.5%
- Brier score and log loss, for calibration and sharpness together
- Accuracy, sensitivity, specificity and balanced accuracy at two thresholds:
  the default 0.5 and a cost-based threshold chosen on cross-validation
- Calibration slope and intercept, plus a reliability plot

Comparison: paired DeLong tests for AUC differences on the holdout, with
DeLong confidence intervals for the difference. A difference is reported only
with its interval; a point estimate alone is not treated as a finding.

Threshold choice: the report frames one retention campaign as a worked example.
If a retention offer costs a fixed amount and a lost customer costs the expected
remaining margin, the optimal threshold follows from those two numbers. The
assumed costs are stated explicitly and sensitivity to them is shown, rather
than presenting one threshold as objectively correct.

## 6. Report structure (8 to 10 pages)

1. Introduction: the business problem, the research question, the contribution
2. Data: source, variables, audit findings, cleaning, limitations
3. Methods: the five models, their assumptions, loss functions and decision
   rules, with the mathematics stated
4. Validation design: split, cross-validation, metrics, threshold rule
5. Results: EDA figures, model comparison table, ROC and calibration curves,
   variable importance, learning curve
6. Discussion: interpretation, error analysis, limitations, conclusion

## 7. Slides (five pages)

1. Question and motivation
2. Data and what the exploratory analysis shows
3. Methods and validation in one diagram
4. Results: comparison table and ROC
5. Conclusions and limitations

## 8. Schedule

| Date | Deliverable | Commit |
|---|---|---|
| 04 Dec | Setup, data audit, cleaning, EDA | 3 commits |
| 06 Dec | GLM and LDA, cross-validation harness | 1 commit |
| 06 Dec | Tree and random forest, tuning | 1 commit |
| 07 Dec | Neural network from scratch, learning curves | 1 commit |
| 08 Dec | Comparison, calibration, threshold, errors | 1 commit |
| 09 Dec | Report draft and compile | 2 commits |
| 10 Dec | Slides | 1 commit |
| 11 Dec | Final QA and reproduction from a clean clone | 2 commits |

## 9. Risks and mitigations

- **Collinearity between tenure and total charges.** Check VIF; if the GLM is
  unstable, report both the full and the reduced specification instead of hiding
  the choice.
- **A flexible model that memorises the training set.** Every model is judged on
  the holdout, and the neural network uses early stopping on a validation split
  inside the training set.
- **Runtime.** The from-scratch network is the slowest step. Training uses
  mini-batches, vectorised matrix algebra, and a fixed epoch budget; the full
  pipeline is kept under about 15 minutes on a laptop.
- **Leakage.** The test split is created before any tuning, and the threshold is
  selected on cross-validated training predictions, never on the test set.
- **Overclaiming.** The data are observational and from one provider. The report
  says what the model ranks, not what causes churn.
