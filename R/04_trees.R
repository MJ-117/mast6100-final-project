################################################################################
# MAST6100 Final Project: Stage 4, classification tree and random forest
#
# INPUT   data/processed/churn_clean.rds, output/split.rds, output/chosen_glm.rds
# OUTPUT  output/cv_metrics_stage4.csv
#         output/cv_predictions_stage4.rds
#         figures/fig06_tree.png, figures/fig07_importance.png
#
# WHAT THIS SCRIPT DOES
#   1. Reuses the development rows, the five folds and the predictor set chosen
#      in stage 3, so every model in the project is judged on the same data.
#   2. Tunes a classification tree over a grid of cost-complexity values, and a
#      random forest over three values of mtry, by cross-validation.
#   3. Fits the chosen tree and forest on the full development set, plots the
#      tree, and ranks variable importance.
#   4. Reports the cross-validated metrics at 0.5 and at the Youden threshold.
#
# WHY THESE TWO MODELS
#   The tree is the most transparent non-linear classifier: it partitions the
#   customers into rectangles and gives one probability per rectangle. It is
#   included as a baseline that a non-specialist can read, not because it is
#   expected to win. The random forest averages many trees fitted to bootstrap
#   samples with a random subset of predictors at each split. Averaging cuts the
#   variance that makes a single tree unstable, at the cost of interpretability.
#   The pair shows what is gained by moving from one tree to an ensemble.
################################################################################

source("R/00_setup.R")
source("R/model_utils.R")

cat("======================================================================\n")
cat("STAGE 4: CLASSIFICATION TREE AND RANDOM FOREST\n")
cat("======================================================================\n\n")

clean <- add_features(readRDS(path_data_clean))
clean$row_id <- seq_len(nrow(clean))
split <- readRDS(file.path(path_output, "split.rds"))
chosen <- readRDS(file.path(path_output, "chosen_glm.rds"))

dev   <- clean[split$train_idx, ]
folds <- split$folds
formula_used <- chosen$formula

cat("Development rows:", nrow(dev), "  Folds:", length(folds), "\n")
cat("Formula reused from stage 3:", deparse(formula_used), "\n\n")

##### 1. CLASSIFICATION TREE ####################################################
#
# rpart grows a tree by choosing, at each node, the split that most reduces the
# Gini impurity
#     G = 1 - sum_k p_k^2,
# where p_k is the share of class k in the node. A split is kept only if the
# improvement exceeds the cost-complexity penalty cp. Larger cp means a smaller
# tree. cp is tuned here because the right value is a property of the data, not
# of the algorithm.
################################################################################

cat("--- 1. Tree: tuning the cost-complexity parameter ---------------------\n")

tree_grid <- c(0.0005, 0.001, 0.003, 0.01, 0.03)
tree_tune <- lapply(tree_grid, function(cp) {
  fit <- function(d) rpart(formula_used, data = d, method = "class",
                           control = rpart.control(cp = cp, minsplit = 20,
                                                   minbucket = 10, xval = 0))
  cv <- cv_predict(dev, fit, function(m, newdata) predict(m, newdata, type = "prob")[, "Yes"], folds)
  data.frame(cp = cp,
             auc = as.numeric(pROC::auc(pROC::roc(cv$truth, cv$prob,
                                                  levels = c("No", "Yes"), direction = "<", quiet = TRUE))),
             brier = mean((cv$prob - as.integer(cv$truth == "Yes"))^2),
             leaves = sum(fit(dev)$frame$var == "<leaf>"))
})
tree_tune <- do.call(rbind, tree_tune)
print_table(format_metrics(tree_tune, digits = 5), digits = 5)

best_cp <- tree_tune$cp[which.max(tree_tune$auc)]
cat("Chosen cp:", best_cp, "  (cross-validated AUC", sprintf("%.4f", max(tree_tune$auc)), ")\n")
cat("A tree with cp near zero grows until every leaf is pure or too small; the\n")
cat("tuning table shows whether that complexity buys any held-out accuracy.\n\n")

fit_tree_final <- rpart(formula_used, data = dev, method = "class",
                        control = rpart.control(cp = best_cp, minsplit = 20,
                                                minbucket = 10, xval = 10))
cat("Final tree: ", nrow(fit_tree_final$frame) - 1, "splits and",
    sum(fit_tree_final$frame$var == "<leaf>"), "leaves\n")
cat("Resubstitution accuracy:", sprintf("%.3f",
    mean(predict(fit_tree_final, dev, type = "class") == dev$churn)), "\n")
cat("\nTen most important splits in the final tree (by improvement):\n")
splits <- fit_tree_final$splits
splits <- splits[order(-splits[, "improve"]), c("improve", "count", "index")]
print(head(splits, 10))

# A 24-leaf tree cannot be read on a page, so the figure shows a deliberately
# simpler tree grown at cp = 0.01. The tuned tree is still the model that is
# evaluated; this figure is for the reader, and its caption says so.
tree_simple <- rpart(formula_used, data = dev, method = "class",
                     control = rpart.control(cp = 0.01, minsplit = 20,
                                             minbucket = 10, xval = 0))
png(file.path(path_figures, "fig06_tree.png"), width = 2200, height = 1500, res = 200)
rpart.plot::rpart.plot(tree_simple, type = 2, extra = 104, fallen.leaves = TRUE,
                       cex = 1, box.palette = "BuOr", shadow.col = "grey85",
                       branch.lty = 3,
                       main = paste0("Simplified classification tree (cp = 0.01)\n",
                                     "Shown for readability; the tuned tree at cp = ",
                                     best_cp, " has ",
                                     sum(fit_tree_final$frame$var == "<leaf>"),
                                     " leaves"))
dev.off()
cat("  figure saved: figures/fig06_tree.png\n\n")

##### 2. RANDOM FOREST ##########################################################
#
# A random forest fits B trees. Each tree sees a bootstrap sample of the rows and,
# at every split, only a random subset of mtry predictors. The forest prediction
# is the average of the B tree probabilities. The two sources of randomness make
# the trees less correlated, which is what makes averaging reduce variance.
# mtry is the main tuning choice: too small and each tree is weak, too large and
# the trees become similar.
################################################################################

cat("--- 2. Random forest: tuning mtry -------------------------------------\n")

rf_grid <- c(2, 4, 6)
set.seed(seed_value)
rf_tune <- lapply(rf_grid, function(mtry) {
  fit <- function(d) randomForest(formula_used, data = d, ntree = 500,
                                  mtry = mtry, importance = TRUE)
  cv <- cv_predict(dev, fit, function(m, newdata) predict(m, newdata, type = "prob")[, "Yes"], folds)
  data.frame(mtry = mtry,
             auc = as.numeric(pROC::auc(pROC::roc(cv$truth, cv$prob,
                                                  levels = c("No", "Yes"), direction = "<", quiet = TRUE))),
             brier = mean((cv$prob - as.integer(cv$truth == "Yes"))^2))
})
rf_tune <- do.call(rbind, rf_tune)
print_table(format_metrics(rf_tune), digits = 4)

best_mtry <- rf_tune$mtry[which.max(rf_tune$auc)]
cat("Chosen mtry:", best_mtry, "  (cross-validated AUC", sprintf("%.4f", max(rf_tune$auc)), ")\n\n")

set.seed(seed_value)
fit_rf_final <- randomForest(formula_used, data = dev, ntree = 1000,
                             mtry = best_mtry, importance = TRUE)
cat("Final forest: 1,000 trees, mtry =", best_mtry,
    ", out-of-bag error =", sprintf("%.4f", fit_rf_final$err.rate[1000, "OOB"]), "\n")

imp <- importance(fit_rf_final)
imp_tab <- data.frame(variable = rownames(imp),
                      mean_decrease_gini = imp[, "MeanDecreaseGini"],
                      mean_decrease_accuracy = imp[, "MeanDecreaseAccuracy"])
imp_tab <- imp_tab[order(-imp_tab$mean_decrease_gini), ]
cat("\nVariable importance (top 10 by mean decrease in Gini):\n")
print_table(imp_tab %>% head(10) %>% mutate(across(where(is.numeric), ~ round(.x, 1))), digits = 1)

p7 <- imp_tab %>% head(12) %>%
  mutate(variable = factor(variable, levels = rev(variable))) %>%
  ggplot(aes(x = mean_decrease_gini, y = variable)) +
  geom_col(fill = "#2c7fb8", width = 0.68) +
  labs(title = "Tenure and contract dominate, with service type and payment close behind",
       subtitle = "Mean decrease in Gini impurity, averaged over 1,000 trees",
       x = "Mean decrease in Gini", y = NULL,
       caption = "Fitted on the 4,929 development customers.") +
  theme(panel.grid.major.y = element_blank())
save_fig(p7, "fig07_importance.png", width = 7, height = 4.4)

##### 3. CROSS-VALIDATED COMPARISON OF THE TWO ##################################

cat("\n--- 3. Tree and forest at their tuned settings ------------------------\n")

fits <- list(
  tree_tuned = list(fit = function(d) rpart(formula_used, data = d, method = "class",
                                            control = rpart.control(cp = best_cp, minsplit = 20,
                                                                    minbucket = 10, xval = 0)),
                    predict = function(m, newdata) predict(m, newdata, type = "prob")[, "Yes"]),
  rf_tuned   = list(fit = function(d) randomForest(formula_used, data = d, ntree = 500,
                                                   mtry = best_mtry, importance = FALSE),
                    predict = function(m, newdata) predict(m, newdata, type = "prob")[, "Yes"])
)

cv4 <- list()
for (nm in names(fits)) {
  cat("  fitting", nm, "...")
  cv4[[nm]] <- cv_predict(dev, fits[[nm]]$fit, fits[[nm]]$predict, folds)
  cv4[[nm]]$model <- nm
  cat(" done\n")
}
cv4_all <- do.call(rbind, cv4)

rows <- lapply(names(cv4), function(nm) {
  d <- cv4[[nm]]
  m05 <- compute_metrics(d$truth, d$prob, 0.5)
  j <- youden_threshold(d$truth, d$prob)
  mj <- compute_metrics(d$truth, d$prob, j)
  data.frame(model = nm, auc = m05["auc"], pr_auc = m05["pr_auc"],
             brier = m05["brier"], log_loss = m05["log_loss"],
             accuracy_05 = m05["accuracy"], sens_05 = m05["sensitivity"],
             spec_05 = m05["specificity"], youden = j,
             accuracy_j = mj["accuracy"], sens_j = mj["sensitivity"],
             spec_j = mj["specificity"], row.names = NULL)
})
cv4_summary <- do.call(rbind, rows)
cat("\nCross-validated metrics:\n")
print_table(format_metrics(cv4_summary), digits = 3)

write_csv(cv4_summary, file.path(path_output, "cv_metrics_stage4.csv"))
saveRDS(cv4_all, file.path(path_output, "cv_predictions_stage4.rds"))
saveRDS(list(tree_cp = best_cp, rf_mtry = best_mtry,
             tree = fit_tree_final, forest = fit_rf_final),
        file.path(path_output, "tree_models.rds"))

cat("\nStage 4 complete. Test rows still untouched:", length(split$test_idx), "\n")
