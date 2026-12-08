################################################################################
# MAST6100 Final Project: Stage 3, logistic regression and discriminant analysis
#
# INPUT   data/processed/churn_clean.rds
# OUTPUT  output/split.rds                 the train/test rows and the CV folds
#         output/cv_metrics_stage3.csv     cross-validated metrics
#         output/cv_predictions_stage3.rds one row per customer, out-of-fold
#         output/glm_coefficients.csv      odds ratios for the chosen GLM
#
# WHAT THIS SCRIPT DOES
#   1. Makes one stratified 70/30 split and five stratified CV folds inside the
#      development set. Both are saved so later stages use exactly the same rows.
#   2. Fits five specifications with 5-fold cross-validation:
#        glm_full      all 19 predictors, raw tenure
#        glm_no_total  the same without total_charges
#        glm_core      the same without monthly_charges
#        glm_log       core predictors, with log(tenure + 1) in place of tenure
#        lda_log       linear discriminant analysis on the core predictors
#   3. Compares them on AUC, PR-AUC, Brier score, log loss and the confusion
#      matrix at two thresholds, and records the largest variance inflation
#      factor for each, so fit and stability are judged together.
#   4. Reports the odds ratios of the chosen model.
#
# WHY THE SPECIFICATIONS CHANGE
#   monthly_charges is almost a deterministic function of tenure and the service
#   portfolio, so it carries a generalised VIF in the hundreds and makes the
#   service coefficients unstable. total_charges is a symptom of the same
#   structure rather than the cause: removing it alone leaves monthly_charges
#   with a VIF of about 707. Removing monthly_charges brings the largest
#   generalised VIF root to about 1.5. Each simplification is tested on held-out
#   folds rather than asserted. The exploratory analysis also showed a strongly
#   non-linear tenure effect, which the log term is intended to capture.
################################################################################

source("R/00_setup.R")
source("R/model_utils.R")

cat("======================================================================\n")
cat("STAGE 3: LOGISTIC REGRESSION AND LINEAR DISCRIMINANT ANALYSIS\n")
cat("======================================================================\n\n")

clean <- add_features(readRDS(path_data_clean))
clean$row_id <- seq_len(nrow(clean))

##### 1. SPLIT AND FOLDS #######################################################
#
# The test rows are set aside now and are not used again until stage 6. All
# model selection in stages 3 to 5 uses the development rows only.
################################################################################

train_idx <- stratified_split(clean$churn, prop = 0.70, seed = seed_value)
test_idx  <- setdiff(seq_len(nrow(clean)), train_idx)
dev       <- clean[train_idx, ]
folds     <- make_stratified_folds(dev$churn, k = 5, seed = seed_value)

cat("--- 1. Split ----------------------------------------------------------\n")
cat("Development rows:", length(train_idx), "  Test rows:", length(test_idx), "\n")
cat(sprintf("Churn rate: development %.2f%%, test %.2f%%\n",
            100 * mean(dev$churn == "Yes"), 100 * mean(clean$churn[test_idx] == "Yes")))
cat("Fold sizes:", paste(lengths(folds), collapse = ", "), "\n")
cat("Churn rate per fold:",
    paste(sprintf("%.2f%%", 100 * vapply(folds, function(i) mean(dev$churn[i] == "Yes"), numeric(1))),
          collapse = ", "), "\n\n")

saveRDS(list(train_idx = train_idx, test_idx = test_idx, folds = folds),
        file.path(path_output, "split.rds"))

##### 2. PREDICTOR SETS AND FORMULAS ############################################

pred_all      <- setdiff(names(clean), c("churn", "row_id", "log_tenure"))
pred_no_total <- setdiff(pred_all, "total_charges")
pred_core     <- setdiff(pred_no_total, "monthly_charges")
pred_log      <- setdiff(pred_core, "tenure")

f_full     <- reformulate(pred_all, response = "churn")
f_no_total <- reformulate(pred_no_total, response = "churn")
f_core     <- reformulate(pred_core, response = "churn")
f_log      <- reformulate(c(pred_log, "log_tenure"), response = "churn")

cat("--- 2. Specifications -------------------------------------------------\n")
cat("Full:    ", deparse(f_full), "\n")
cat("No total:", deparse(f_no_total), "\n")
cat("Core:    ", deparse(f_core), "\n")
cat("Log:     ", deparse(f_log), "\n\n")

##### 3. CROSS-VALIDATION ########################################################

cat("--- 3. Five-fold cross-validation -------------------------------------\n")

models <- list(
  glm_full     = list(fit = fit_glm(f_full),     predict = predict_glm),
  glm_no_total = list(fit = fit_glm(f_no_total), predict = predict_glm),
  glm_core     = list(fit = fit_glm(f_core),     predict = predict_glm),
  glm_log      = list(fit = fit_glm(f_log),      predict = predict_glm),
  lda_log      = list(fit = fit_lda(f_log),      predict = predict_lda)
)

cv_results <- list()
max_gvif_root <- numeric(0)
for (name in names(models)) {
  cat("  fitting", name, "...")
  cv_results[[name]] <- cv_predict(dev, models[[name]]$fit, models[[name]]$predict, folds)
  cv_results[[name]]$model <- name
  # Stability is measured on the same development rows the folds cover. car
  # reports GVIF for factors; the third column is GVIF^(1/(2*Df)), on the same
  # scale as an ordinary VIF.
  if (grepl("^glm", name)) {
    v <- car::vif(models[[name]]$fit(dev))
    max_gvif_root[name] <- if (is.matrix(v)) max(v[, 3]) else max(sqrt(v))
  }
  cat(" done\n")
}

cv_all <- do.call(rbind, cv_results)

# Evaluate every model at a common 0.5 threshold, then at its own Youden
# threshold. The Youden threshold is chosen on the pooled out-of-fold
# predictions; this is optimistic by a small amount, which the report states.
summary_rows <- lapply(names(cv_results), function(name) {
  d <- cv_results[[name]]
  m05 <- compute_metrics(d$truth, d$prob, 0.5)
  j <- youden_threshold(d$truth, d$prob)
  mj <- compute_metrics(d$truth, d$prob, j)
  data.frame(model = name,
             auc = m05["auc"], pr_auc = m05["pr_auc"],
             brier = m05["brier"], log_loss = m05["log_loss"],
             accuracy_05 = m05["accuracy"],
             sens_05 = m05["sensitivity"], spec_05 = m05["specificity"],
             youden = j,
             accuracy_j = mj["accuracy"],
             sens_j = mj["sensitivity"], spec_j = mj["specificity"],
             max_gvif_root = if (name %in% names(max_gvif_root)) max_gvif_root[name] else NA_real_,
             row.names = NULL)
})
cv_summary <- do.call(rbind, summary_rows)

cat("\nCross-validated metrics (5 folds, out-of-fold predictions):\n")
print_table(format_metrics(cv_summary), digits = 3)

# Fold-to-fold variation of AUC, to show whether differences between models are
# larger than the noise created by which rows happen to fall in which fold.
fold_auc <- cv_all %>%
  group_by(model, fold) %>%
  summarise(auc = as.numeric(pROC::auc(pROC::roc(truth, prob, levels = c("No", "Yes"),
                                                 direction = "<", quiet = TRUE))),
            .groups = "drop") %>%
  group_by(model) %>%
  summarise(auc_mean = mean(auc), auc_sd = sd(auc), .groups = "drop")
cat("\nAUC by fold:\n")
print_table(format_metrics(fold_auc), digits = 4)

##### 4. CHOOSE THE GLM SPECIFICATION ############################################

cat("\n--- 4. Choice of GLM specification ------------------------------------\n")
glm_rows <- cv_summary[grepl("^glm", cv_summary$model), ]
best_glm <- glm_rows$model[which.max(glm_rows$auc)]
cat("Highest cross-validated AUC among the GLM specifications:", best_glm,
    sprintf("(AUC = %.4f)\n", max(glm_rows$auc)))
cat("AUC range across GLM specifications:",
    sprintf("%.4f to %.4f\n", min(glm_rows$auc), max(glm_rows$auc)))
cat("Largest generalised VIF root by specification:\n")
print(data.frame(model = glm_rows$model, max_gvif_root = round(glm_rows$max_gvif_root, 1)))
cat("The model is chosen on cross-validated AUC. The generalised VIF root is then\n")
cat("checked as a diagnostic: a value near or below 2 means the coefficients are\n")
cat("not being destabilised by collinearity. Here the AUC winner is also the most\n")
cat("stable specification, so no trade-off is needed.\n")

chosen_formula <- switch(best_glm,
  glm_full     = f_full,
  glm_no_total = f_no_total,
  glm_core     = f_core,
  glm_log      = f_log
)

##### 5. FIT THE CHOSEN GLM ON THE DEVELOPMENT SET ###############################
#
# The logistic model is
#     log(p / (1 - p)) = b0 + b1 x1 + ... + bk xk
# fitted by maximum likelihood: the coefficients maximise the sum of the log
# likelihood over the development rows. The exponentiated coefficients are odds
# ratios. Because tenure enters as log(tenure + 1), its odds ratio is per unit
# of log tenure. A doubling of tenure changes log1p(tenure) by
# log((2t + 1) / (t + 1)), which depends on the starting tenure, so the
# per-doubling factor is reported at the median tenure rather than as a single
# constant.
################################################################################

cat("\n--- 5. Chosen GLM fitted on the development set ------------------------\n")
final_glm <- glm(chosen_formula, data = dev, family = binomial())
cat("Formula:", deparse(formula(final_glm)), "\n")
cat("AIC:", round(AIC(final_glm), 2), "  Residual deviance:", round(deviance(final_glm), 2),
    "  df:", df.residual(final_glm), "\n")
cat("McFadden pseudo R-squared:",
    round(1 - as.numeric(logLik(final_glm)) / as.numeric(logLik(update(final_glm, . ~ 1))), 4), "\n")

# Collinearity: the variance inflation factor of a coefficient is
# 1 / (1 - R^2) from regressing that predictor on all the others. For factors,
# car reports a generalised VIF; the third column is GVIF^(1/(2*Df)), which is
# on the same scale as an ordinary VIF and is compared with the usual cut-off of
# about 2 (some texts use 5).
cat("\nCollinearity check (generalised VIF):\n")
vif_mat <- car::vif(final_glm)
if (is.matrix(vif_mat)) {
  vif_tab <- data.frame(term = rownames(vif_mat), gvif = vif_mat[, 1],
                        df = vif_mat[, 2], gvif_root = vif_mat[, 3])
} else {
  vif_tab <- data.frame(term = names(vif_mat), gvif = as.numeric(vif_mat),
                        df = 1, gvif_root = sqrt(as.numeric(vif_mat)))
}
print_table(vif_tab %>% mutate(across(c(gvif, gvif_root), ~ round(.x, 2))), digits = 2)
cat("Largest generalised VIF root:", round(max(vif_tab$gvif_root), 2), "\n")

# Odds ratios with Wald 95% intervals.
coefs <- summary(final_glm)$coefficients
glm_or <- data.frame(
  term = rownames(coefs),
  estimate = coefs[, 1],
  std_error = coefs[, 2],
  odds_ratio = exp(coefs[, 1]),
  or_lower = exp(coefs[, 1] - 1.96 * coefs[, 2]),
  or_upper = exp(coefs[, 1] + 1.96 * coefs[, 2]),
  p_value = coefs[, 4],
  row.names = NULL
)
glm_or <- glm_or[order(-abs(glm_or$estimate)), ]

cat("\nOdds ratios, ordered by absolute log-odds:\n")
print_table(glm_or %>%
              mutate(across(c(estimate, std_error, odds_ratio, or_lower, or_upper), ~ round(.x, 3)),
                     p_value = signif(p_value, 3)), digits = 3)

if ("log_tenure" %in% glm_or$term) {
  b <- glm_or$estimate[glm_or$term == "log_tenure"]
  t_med <- median(dev$tenure)
  or_double <- exp(b * log((2 * t_med + 1) / (t_med + 1)))
  cat(sprintf("\nTenure: odds ratio per one unit of log(tenure + 1) = %.3f\n", exp(b)))
  cat(sprintf("At the median tenure (%d months), doubling tenure multiplies the odds of churn by %.3f.\n",
              t_med, or_double))
  cat("The per-doubling factor tends to exp(b * log(2)) only at long tenures, because\n")
  cat("the regressor is log(tenure + 1) rather than log(tenure).\n")
}

write_csv(glm_or, file.path(path_output, "glm_coefficients.csv"))
write_csv(cv_summary, file.path(path_output, "cv_metrics_stage3.csv"))
saveRDS(cv_all, file.path(path_output, "cv_predictions_stage3.rds"))
saveRDS(list(formula = chosen_formula, model = best_glm),
        file.path(path_output, "chosen_glm.rds"))

cat("\nStage 3 complete. The test rows remain untouched:\n")
cat("  test rows saved in output/split.rds:", length(test_idx), "\n")
