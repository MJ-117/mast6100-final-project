################################################################################
# MAST6100 Final Project: Stage 6, comparison on the held-out test set
#
# INPUT   data/processed/churn_clean.rds, output/split.rds, output/chosen_glm.rds,
#         output/tree_models.rds, output/mlp_model.rds,
#         output/cv_predictions_stage3.rds, stage4, stage5
# OUTPUT  output/test_metrics.csv, output/test_predictions.csv,
#         output/thresholds.csv, output/error_profile.csv
#         figures/fig09_roc_test.png, fig10_calibration.png, fig11_threshold.png
#
# WHAT THIS SCRIPT DOES
#   1. Refits every model on the development rows only and predicts the 2,114
#      test rows once. The test set has not been used before this point.
#   2. Chooses three thresholds for each model on the cross-validated
#      out-of-fold predictions, never on the test set:
#        Youden   sensitivity + specificity - 1 is maximised
#        sens80   the cut-off that catches 80% of churners
#        cost     c_offer / (c_offer + c_lost), the cost-minimising rule
#   3. Reports discrimination, calibration, confusion matrices and the expected
#      cost of a retention campaign at each threshold.
#   4. Calibrates the random forest with Platt scaling, because its raw
#      probabilities are much lower than the observed churn rate.
#   5. Compares each model with the logistic regression using a paired DeLong
#      test on the test set.
#   6. Profiles the false negatives of the logistic model: who is missed.
#
# COST SCENARIO
#   Every customer contacted receives a retention offer costing 50, whether or
#   not they would have left. A customer who leaves costs 500 in lost margin.
#   Contacting is worthwhile when 50 < 500 * p, so the cost-minimising threshold
#   is 50 / 500 = 0.10. The calculation assumes the offer prevents churn; it is
#   a decision-cost comparison under that assumption, not a causal estimate.
################################################################################

source("R/00_setup.R")
source("R/model_utils.R")
source("R/mlp.R")

cat("======================================================================\n")
cat("STAGE 6: TEST-SET COMPARISON, CALIBRATION AND ERRORS\n")
cat("======================================================================\n\n")

clean <- add_features(readRDS(path_data_clean))
clean$row_id <- seq_len(nrow(clean))
split <- readRDS(file.path(path_output, "split.rds"))
chosen <- readRDS(file.path(path_output, "chosen_glm.rds"))
tree_models <- readRDS(file.path(path_output, "tree_models.rds"))
mlp16 <- readRDS(file.path(path_output, "mlp_model.rds"))

dev <- clean[split$train_idx, ]
test <- clean[split$test_idx, ]
predictors <- attr(terms(chosen$formula), "term.labels")

cat("Development rows:", nrow(dev), "  Test rows:", nrow(test), "\n")
cat("Test churn rate:", sprintf("%.2f%%", 100 * mean(test$churn == "Yes")), "\n\n")

##### 1. REFIT AND PREDICT THE TEST SET ########################################

cat("--- 1. Refit on development, predict test once ------------------------\n")

glm_final <- glm(chosen$formula, data = dev, family = binomial())
lda_formula <- if (!is.null(chosen$lda_formula)) chosen$lda_formula else chosen$formula
lda_final <- MASS::lda(lda_formula, data = dev)
tree_final <- rpart(chosen$formula, data = dev, method = "class",
                    control = rpart.control(cp = tree_models$tree_cp, minsplit = 20,
                                            minbucket = 10, xval = 0))
set.seed(seed_value)
rf_final <- randomForest(chosen$formula, data = dev, ntree = 1000,
                         mtry = tree_models$rf_mtry, importance = FALSE)
mlp32 <- fit_mlp_model(dev, predictors, c(32, 16), seed_value)

test_pred <- data.frame(
  row_id = test$row_id,
  truth  = test$churn,
  glm    = predict(glm_final, test, type = "response"),
  lda    = as.numeric(predict(lda_final, test)$posterior[, "Yes"]),
  tree   = as.numeric(predict(tree_final, test, type = "prob")[, "Yes"]),
  rf     = as.numeric(predict(rf_final, test, type = "prob")[, "Yes"]),
  mlp_16 = predict_mlp_model(mlp16, test),
  mlp_32_16 = predict_mlp_model(mlp32, test)
)

model_map <- c(glm = "glm_log", lda = "lda_log", tree = "tree_tuned",
               rf = "rf_tuned", rf_cal = "rf_calibrated",
               mlp_16 = "mlp_16", mlp_32_16 = "mlp_32_16")
model_labels <- c(glm = "Logistic regression", lda = "LDA", tree = "Tree",
                  rf = "Random forest", rf_cal = "Random forest (calibrated)",
                  mlp_16 = "Neural net (16)", mlp_32_16 = "Neural net (32-16)")

cat("Test predictions made for", nrow(test_pred), "customers and",
    length(model_map), "model columns.\n\n")

##### 2. THRESHOLDS FROM CROSS-VALIDATED PREDICTIONS ###########################
#
# The threshold is part of the model. Choosing it on the test set would use the
# test set twice, so every threshold below is computed on the out-of-fold
# predictions from stages 3 to 5 and only then applied to the test rows.
################################################################################

cat("--- 2. Thresholds chosen on out-of-fold predictions -------------------\n")

cv3 <- readRDS(file.path(path_output, "cv_predictions_stage3.rds"))
cv4 <- readRDS(file.path(path_output, "cv_predictions_stage4.rds"))
cv5 <- readRDS(file.path(path_output, "cv_predictions_stage5.rds"))
cv_all <- rbind(cv3[, c("model", "truth", "prob")],
                cv4[, c("model", "truth", "prob")],
                cv5[, c("model", "truth", "prob")])
cv_all <- cv_all[cv_all$model %in% c("glm_log", "lda_log", "tree_tuned",
                                     "rf_tuned", "mlp_16", "mlp_32_16"), ]

cost_offer <- 50
cost_lost <- 500

thresholds <- lapply(unique(cv_all$model), function(m) {
  d <- cv_all[cv_all$model == m, ]
  data.frame(model = m,
             youden = youden_threshold(d$truth, d$prob),
             sens80 = sensitivity_threshold(d$truth, d$prob, 0.80),
             cost   = cost_offer / cost_lost)
})
thresholds <- do.call(rbind, thresholds)
print_table(format_metrics(thresholds), digits = 3)

# Platt scaling for the random forest: fit a one-variable logistic regression
# from the out-of-fold probability to the outcome, then apply it to the test
# probabilities. This changes the probabilities, not the ranking, so AUC is
# unchanged while calibration and threshold behaviour improve.
rf_cv <- cv_all[cv_all$model == "rf_tuned", ]
rf_cv$lp <- qlogis(pmin(pmax(rf_cv$prob, 1e-6), 1 - 1e-6))
platt <- glm(as.integer(truth == "Yes") ~ lp, data = rf_cv, family = binomial())
rf_raw <- test_pred$rf
test_lp <- qlogis(pmin(pmax(rf_raw, 1e-6), 1 - 1e-6))
test_pred$rf_cal <- as.numeric(predict(platt, newdata = data.frame(lp = test_lp),
                                       type = "response"))
rf_cv$prob_cal <- as.numeric(predict(platt, newdata = data.frame(lp = rf_cv$lp),
                                     type = "response"))
thresholds <- rbind(thresholds, data.frame(
  model = "rf_calibrated",
  youden = youden_threshold(rf_cv$truth, rf_cv$prob_cal),
  sens80 = sensitivity_threshold(rf_cv$truth, rf_cv$prob_cal, 0.80),
  cost = cost_offer / cost_lost
))
cat("\nPlatt calibration: intercept", round(coef(platt)[1], 3),
    " slope", round(coef(platt)[2], 3), "\n")
cat("Random forest mean probability before calibration:",
    sprintf("%.3f", mean(rf_raw)), " after:", sprintf("%.3f", mean(test_pred$rf_cal)),
    " observed:", sprintf("%.3f", mean(test$churn == "Yes")), "\n\n")

##### 3. TEST METRICS AT THE CROSS-VALIDATED THRESHOLDS ########################

cat("--- 3. Test-set metrics -----------------------------------------------\n")

metric_row <- function(col, label, threshold) {
  m <- compute_metrics(test_pred$truth, test_pred[[col]], threshold)
  data.frame(model = label, threshold = threshold,
             auc = m["auc"], pr_auc = m["pr_auc"], brier = m["brier"],
             log_loss = m["log_loss"], accuracy = m["accuracy"],
             sensitivity = m["sensitivity"], specificity = m["specificity"],
             balanced_accuracy = m["balanced_accuracy"],
             row.names = NULL)
}

test_metrics <- do.call(rbind, lapply(names(model_map), function(col) {
  th <- thresholds$youden[thresholds$model == model_map[col]]
  metric_row(col, model_labels[col], th)
}))
cat("At each model's cross-validated Youden threshold:\n")
print_table(format_metrics(test_metrics), digits = 3)

# Also at the fixed 0.5 rule, for reference.
at_half <- do.call(rbind, lapply(names(model_map), function(col) {
  metric_row(col, model_labels[col], 0.5)
}))
cat("\nAt the default 0.5 threshold:\n")
print_table(format_metrics(at_half), digits = 3)
write_csv(at_half, file.path(path_output, "test_metrics_half.csv"))

# The operational rule a retention team would use: catch 80% of leavers.
sens80_metrics <- do.call(rbind, lapply(names(model_map), function(col) {
  th <- thresholds$sens80[thresholds$model == model_map[col]]
  metric_row(col, model_labels[col], th)
}))
cat("\nAt each model's 80%-sensitivity threshold:\n")
print_table(format_metrics(sens80_metrics), digits = 3)
write_csv(sens80_metrics, file.path(path_output, "test_metrics_sens80.csv"))

write_csv(test_metrics, file.path(path_output, "test_metrics.csv"))
write_csv(thresholds, file.path(path_output, "thresholds.csv"))
write_csv(test_pred, file.path(path_output, "test_predictions.csv"))

##### 4. DELONG TESTS AGAINST THE LOGISTIC MODEL ###############################
#
# DeLong's test compares two ROC curves computed on the same rows, accounting
# for the correlation between them. It answers whether the difference in AUC is
# larger than sampling noise.
################################################################################

cat("\n--- 4. Paired DeLong tests against the logistic model ------------------\n")
roc_glm <- pROC::roc(test_pred$truth, test_pred$glm, levels = c("No", "Yes"),
                     direction = "<", quiet = TRUE)
delong_rows <- lapply(c("lda", "tree", "rf", "mlp_16", "mlp_32_16"), function(col) {
  r <- pROC::roc(test_pred$truth, test_pred[[col]], levels = c("No", "Yes"),
                 direction = "<", quiet = TRUE)
  tt <- pROC::roc.test(roc_glm, r, method = "delong")
  data.frame(model = col,
             auc_glm = as.numeric(pROC::auc(roc_glm)),
             auc_other = as.numeric(pROC::auc(r)),
             difference = as.numeric(pROC::auc(roc_glm) - pROC::auc(r)),
             ci_low = as.numeric(tt$conf.int[1]),
             ci_high = as.numeric(tt$conf.int[2]),
             p_value = tt$p.value)
})
delong <- do.call(rbind, delong_rows)
print_table(delong %>% mutate(across(where(is.numeric), ~ round(.x, 4))), digits = 4)
write_csv(delong, file.path(path_output, "delong_tests.csv"))

##### 5. CALIBRATION ON THE TEST SET ###########################################

cat("\n--- 5. Calibration ----------------------------------------------------\n")
cal_rows <- lapply(c("glm", "lda", "tree", "rf", "rf_cal", "mlp_16", "mlp_32_16"), function(col) {
  cal <- calibration_fit(test_pred$truth, test_pred[[col]])
  data.frame(model = col, slope = cal["slope"], intercept = cal["intercept"],
             mean_predicted = mean(test_pred[[col]]),
             observed = mean(test_pred$truth == "Yes"))
})
calibration <- do.call(rbind, cal_rows)
print_table(format_metrics(calibration), digits = 3)
write_csv(calibration, file.path(path_output, "calibration_test.csv"))

# Reliability table: ten bins of predicted risk, observed rate in each bin.
reliability <- function(truth, prob, bins = 10) {
  d <- data.frame(y = as.integer(truth == "Yes"), p = prob)
  br <- unique(quantile(d$p, probs = seq(0, 1, length.out = bins + 1), na.rm = TRUE))
  d$bin <- cut(d$p, breaks = br, include.lowest = TRUE)
  d %>% group_by(bin) %>%
    summarise(n = n(), predicted = mean(p), observed = mean(y), .groups = "drop") %>%
    mutate(mid = predicted)
}
rel <- rbind(
  reliability(test_pred$truth, test_pred$glm) %>% mutate(model = "Logistic regression"),
  reliability(test_pred$truth, test_pred$rf) %>% mutate(model = "Random forest (raw)"),
  reliability(test_pred$truth, test_pred$rf_cal) %>% mutate(model = "Random forest (calibrated)"),
  reliability(test_pred$truth, test_pred$mlp_16) %>% mutate(model = "Neural net (16)")
)

# ---- figures ----------------------------------------------------------------

roc_cols <- setdiff(names(model_map), "rf_cal")   # Platt scaling does not change the ranking
auc_by_label <- setNames(test_metrics$auc, test_metrics$model)
roc_levels <- names(sort(auc_by_label[model_labels[roc_cols]], decreasing = TRUE))

roc_df <- do.call(rbind, lapply(roc_cols, function(col) {
  r <- pROC::roc(test_pred$truth, test_pred[[col]], levels = c("No", "Yes"),
                 direction = "<", quiet = TRUE)
  data.frame(fpr = 1 - r$specificities, tpr = r$sensitivities,
             model = model_labels[col], row.names = NULL)
}))

roc_df$model <- factor(roc_df$model, levels = roc_levels)

p9 <- ggplot(roc_df, aes(x = fpr, y = tpr, colour = model)) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed", colour = "grey60") +
  geom_line(linewidth = 0.6) +
  scale_colour_manual(values = c("Logistic regression" = "#08519c",
                                 "LDA" = "#6baed6",
                                 "Neural net (16)" = "#54278f",
                                 "Random forest" = "#d95f0e",
                                 "Neural net (32-16)" = "#807dba",
                                 "Tree" = "#969696",
                                 "Random forest (calibrated)" = "#fdae6b"),
                      name = NULL) +
  coord_equal() +
  labs(title = "Test-set ROC curves are tightly grouped",
       subtitle = sprintf("AUC from %.3f to %.3f; the diagonal is chance",
                          min(test_metrics$auc), max(test_metrics$auc)),
       x = "False positive rate", y = "True positive rate",
       caption = "Fitted on development rows (nets: 4,190, holding out 15%); tested once on 2,114 rows.") +
  theme(legend.position = "right")
save_fig(p9, "fig09_roc_test.png", width = 7, height = 4.8)

p10 <- ggplot(rel, aes(x = predicted, y = observed)) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed", colour = "grey60") +
  geom_line(aes(group = model), linewidth = 0.4, colour = "grey70") +
  geom_point(aes(colour = model, size = n), alpha = 0.9) +
  scale_colour_manual(values = c("Logistic regression" = "#08519c",
                                 "Random forest (raw)" = "#d95f0e",
                                 "Random forest (calibrated)" = "#fdae6b",
                                 "Neural net (16)" = "#54278f"), name = NULL) +
  scale_size_continuous(range = c(1, 4), guide = "none") +
  coord_equal(xlim = c(0, 0.9), ylim = c(0, 0.9)) +
  labs(title = "The logistic model is calibrated; the raw forest is not",
       subtitle = "Ten risk bins; point size is the number of test customers in the bin",
       x = "Predicted churn probability", y = "Observed churn rate",
       caption = "Raw forest probabilities are too extreme (slope 0.73); Platt scaling corrects them.") +
  theme(legend.position = "bottom")
save_fig(p10, "fig10_calibration.png", width = 6.6, height = 4.6)

# Threshold behaviour of the logistic model.
grid <- seq(0.01, 0.95, by = 0.01)
th_df <- do.call(rbind, lapply(grid, function(t) {
  p <- test_pred$glm; y <- test_pred$truth == "Yes"
  pred <- p >= t
  tp <- sum(pred & y); fp <- sum(pred & !y); fn <- sum(!pred & y); tn <- sum(!pred & !y)
  data.frame(threshold = t,
             sensitivity = tp / (tp + fn),
             specificity = tn / (tn + fp),
             precision = if ((tp + fp) == 0) NA else tp / (tp + fp))
}))
th_long <- th_df %>%
  pivot_longer(c(sensitivity, specificity, precision), names_to = "metric", values_to = "value")
th_glm <- thresholds$youden[thresholds$model == "glm_log"]
th_cost <- thresholds$cost[thresholds$model == "glm_log"]

p11 <- ggplot(th_long, aes(x = threshold, y = value, colour = metric)) +
  geom_line(linewidth = 0.6) +
  geom_vline(xintercept = th_glm, linetype = "dashed", colour = "grey30", linewidth = 0.4) +
  geom_vline(xintercept = th_cost, linetype = "dotted", colour = "grey30", linewidth = 0.4) +
  annotate("text", x = th_glm, y = 0.08, label = "Youden", hjust = -0.05, size = 2.7) +
  annotate("text", x = th_cost, y = 0.08, label = "cost rule", hjust = -0.05, size = 2.7) +
  scale_colour_manual(values = c(sensitivity = "#d95f0e", specificity = "#2c7fb8",
                                 precision = "#54278f"), name = NULL) +
  labs(title = "Lowering the cut-off buys sensitivity at the cost of precision",
       subtitle = "Test-set behaviour of the logistic model across thresholds",
       x = "Threshold", y = "Metric value",
       caption = "Youden threshold chosen on cross-validation; cost rule at a 50 offer against a 500 lost margin.") +
  theme(legend.position = "top")
save_fig(p11, "fig11_threshold.png", width = 7, height = 4.2)

##### 6. ERROR ANALYSIS AT THE CHOSEN THRESHOLD ################################

cat("\n--- 6. Error analysis for the logistic model --------------------------\n")
pred_glm <- factor(ifelse(test_pred$glm >= th_glm, "Yes", "No"), levels = c("No", "Yes"))
cm <- table(truth = test_pred$truth, predicted = pred_glm)
print(cm)
cat("False negatives:", cm["Yes", "No"], "of", sum(test_pred$truth == "Yes"), "\n")
cat("False positives:", cm["No", "Yes"], "of", sum(test_pred$truth == "No"), "\n")

profile <- test_pred %>%
  mutate(cell = case_when(
    truth == "Yes" & pred_glm == "Yes" ~ "True positive",
    truth == "Yes" & pred_glm == "No"  ~ "False negative",
    truth == "No"  & pred_glm == "Yes" ~ "False positive",
    TRUE                               ~ "True negative"
  )) %>%
  left_join(test %>% select(row_id, tenure, contract, internet_service, payment_method,
                            monthly_charges), by = "row_id") %>%
  group_by(cell) %>%
  summarise(n = n(),
            median_tenure = median(tenure),
            month_to_month = mean(contract == "Month-to-month"),
            fibre = mean(internet_service == "Fiber optic"),
            electronic_check = mean(payment_method == "Electronic check"),
            median_monthly = median(monthly_charges),
            .groups = "drop") %>%
  mutate(across(c(month_to_month, fibre, electronic_check), ~ round(100 * .x, 1)))
cat("\nWho is in each cell:\n")
print_table(profile, digits = 1)
write_csv(profile, file.path(path_output, "error_profile.csv"))

# Subgroup discrimination: does the model work equally well for each contract?
cat("\nAUC by contract type (logistic model):\n")
subgroup <- test_pred %>%
  left_join(test %>% select(row_id, contract), by = "row_id") %>%
  group_by(contract) %>%
  group_modify(~ {
    r <- pROC::roc(.x$truth, .x$glm, levels = c("No", "Yes"), direction = "<", quiet = TRUE)
    data.frame(n = nrow(.x), churn = sum(.x$truth == "Yes"),
               auc = as.numeric(pROC::auc(r)))
  })
print_table(subgroup %>% mutate(auc = round(auc, 3)))
write_csv(subgroup, file.path(path_output, "subgroup_auc.csv"))

##### 7. EXPECTED COST OF A CAMPAIGN ###########################################
#
# Expected cost per 1,000 customers = 50 * (true positives + false positives) +
# 500 * false negatives, scaled to 1,000. Every contacted customer receives an
# offer, so the true positives are not free. Two baselines are shown: no campaign
# (every churner is lost) and a campaign to everyone (every customer is offered).
################################################################################

cat("\n--- 7. Expected cost per 1,000 customers ------------------------------\n")
cost_at <- function(prob, threshold) {
  pred <- prob >= threshold
  y <- test_pred$truth == "Yes"
  tp <- sum(pred & y); fp <- sum(pred & !y); fn <- sum(!pred & y)
  # Every contacted customer costs an offer, including the true positives.
  (cost_offer * (tp + fp) + cost_lost * fn) / length(y) * 1000
}
cost_rows <- rbind(
  data.frame(strategy = c("No campaign", "Campaign to everyone"),
             cost_per_1000 = c(
               sum(test_pred$truth == "Yes") * cost_lost / nrow(test_pred) * 1000,
               nrow(test_pred) * cost_offer / nrow(test_pred) * 1000)),
  data.frame(
    strategy = unname(model_labels),
    cost_per_1000 = vapply(names(model_map), function(col) {
      th <- thresholds$cost[thresholds$model == model_map[col]]
      cost_at(test_pred[[col]], th)
    }, numeric(1)))
)
print_table(cost_rows %>% mutate(cost_per_1000 = round(cost_per_1000, 0)), digits = 7)
write_csv(cost_rows, file.path(path_output, "campaign_cost.csv"))

cat("\nStage 6 complete. The test set has now been used once, for this comparison.\n")
