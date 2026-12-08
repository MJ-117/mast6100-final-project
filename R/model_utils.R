################################################################################
# MAST6100 Final Project: shared modelling helpers
#
# Every model in this project is fitted and judged in the same way, so the
# splitting, cross-validation and metric code lives here and is sourced by the
# model stages. Keeping one implementation avoids the situation where two
# models are compared using slightly different definitions of AUC or accuracy.
################################################################################

# ---- features ----------------------------------------------------------------

# A plain column is used instead of an inline I(log1p(tenure)) term because the
# random forest formula interface does not evaluate inline terms reliably when
# the formula is reloaded from disk. One column keeps every model identical.
add_features <- function(d) {
  d$log_tenure <- log1p(d$tenure)
  d
}

# ---- splitting ---------------------------------------------------------------

# Stratified split: take the same proportion from each class, so the training
# and test sets keep the 26.5% churn rate of the full file. A plain random split
# would usually be close, but with 1,869 positives the variation is avoidable.
stratified_split <- function(y, prop = 0.7, seed = 2026) {
  set.seed(seed)
  idx <- unlist(lapply(split(seq_along(y), y), function(i) {
    i[sample.int(length(i), size = floor(prop * length(i)))]
  }), use.names = FALSE)
  sort(idx)
}

# Stratified k-fold folds: each fold holds roughly the same share of churners
# and non-churners. Returns a list of k integer vectors of row positions.
make_stratified_folds <- function(y, k = 5, seed = 2026) {
  set.seed(seed)
  fold_id <- integer(length(y))
  for (lev in unique(y)) {
    i <- which(y == lev)
    i <- sample(i)
    fold_id[i] <- rep(seq_len(k), length.out = length(i))
  }
  split(seq_along(y), factor(fold_id, levels = seq_len(k)))
}

# ---- model wrappers ----------------------------------------------------------
# Each model is a pair: a fit function that takes a data frame and returns a
# fitted object, and a predict function that returns P(churn = Yes). The rest of
# the pipeline does not need to know which model it is running.

fit_glm <- function(formula) {
  force(formula)
  function(d) glm(formula, data = d, family = binomial())
}
predict_glm <- function(m, newdata) as.numeric(predict(m, newdata, type = "response"))

fit_lda <- function(formula) {
  force(formula)
  function(d) MASS::lda(formula, data = d)
}
predict_lda <- function(m, newdata) {
  as.numeric(predict(m, newdata)$posterior[, "Yes"])
}

# ---- cross-validation --------------------------------------------------------

# Fit on k-1 folds and predict the held-out fold, for every fold. The returned
# data frame has one row per observation, with its true class, its predicted
# probability and the fold it was predicted in.
cv_predict <- function(data, fit_fn, predict_fn, folds) {
  out <- vector("list", length(folds))
  for (k in seq_along(folds)) {
    tr <- data[-folds[[k]], , drop = FALSE]
    te <- data[folds[[k]], , drop = FALSE]
    m <- fit_fn(tr)
    out[[k]] <- data.frame(row_id = te$row_id,
                           truth = te$churn,
                           prob = predict_fn(m, te),
                           fold = k)
  }
  do.call(rbind, out)
}

# ---- metrics -----------------------------------------------------------------

# All metrics are computed from the same probability vector, so they describe
# one operating model rather than several.
compute_metrics <- function(truth, prob, threshold = 0.5) {
  truth <- factor(truth, levels = c("No", "Yes"))
  prob <- pmin(pmax(prob, 1e-6), 1 - 1e-6)
  y01 <- as.integer(truth == "Yes")

  roc_obj <- pROC::roc(truth, prob, levels = c("No", "Yes"), direction = "<", quiet = TRUE)
  pred <- factor(ifelse(prob >= threshold, "Yes", "No"), levels = c("No", "Yes"))
  cm <- table(truth, pred)
  tp <- cm["Yes", "Yes"]; fn <- cm["Yes", "No"]
  tn <- cm["No", "No"];  fp <- cm["No", "Yes"]

  c(
    auc        = as.numeric(pROC::auc(roc_obj)),
    pr_auc     = as.numeric(MLmetrics::PRAUC(y_pred = prob, y_true = y01)),
    brier      = mean((prob - y01)^2),
    log_loss   = -mean(ifelse(y01 == 1, log(prob), log(1 - prob))),
    accuracy   = as.numeric((tp + tn) / sum(cm)),
    sensitivity = as.numeric(tp / (tp + fn)),
    specificity = as.numeric(tn / (tn + fp)),
    balanced_accuracy = as.numeric(0.5 * (tp / (tp + fn) + tn / (tn + fp)))
  )
}

# Threshold that maximises Youden's J = sensitivity + specificity - 1. This is
# the threshold that treats a missed churner and a wasted offer as equally bad.
youden_threshold <- function(truth, prob) {
  r <- pROC::roc(truth, prob, levels = c("No", "Yes"), direction = "<", quiet = TRUE)
  as.numeric(pROC::coords(r, "best", best.method = "youden",
                          ret = "threshold", transpose = FALSE)$threshold[1])
}

# Threshold that reaches a target sensitivity on the training predictions. A
# retention team that wants to catch 80% of leavers can be given the cut-off
# that does that. Because the rule used elsewhere is prob >= threshold and
# scores can tie, the realised sensitivity can exceed the target by a fraction
# of one customer.
sensitivity_threshold <- function(truth, prob, target = 0.80) {
  sort(prob[truth == "Yes"], decreasing = TRUE)[ceiling(target * sum(truth == "Yes"))]
}

# Calibration: regress the outcome on the logit of the predicted probability.
# A perfectly calibrated model has slope 1 and intercept 0. A slope below 1
# means the predictions are too extreme; above 1 means too timid.
calibration_fit <- function(truth, prob) {
  y01 <- as.integer(truth == "Yes")
  p <- pmin(pmax(prob, 1e-6), 1 - 1e-6)
  m <- glm(y01 ~ qlogis(p), family = binomial())
  c(slope = unname(coef(m)[2]), intercept = unname(coef(m)[1]))
}

# A small helper for formatting metric tables in the log.
format_metrics <- function(x, digits = 3) {
  as.data.frame(lapply(x, function(col) if (is.numeric(col)) round(col, digits) else col))
}
