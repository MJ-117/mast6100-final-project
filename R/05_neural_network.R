################################################################################
# MAST6100 Final Project: Stage 5, neural network
#
# INPUT   data/processed/churn_clean.rds, output/split.rds, output/chosen_glm.rds
# OUTPUT  output/cv_metrics_stage5.csv, output/cv_predictions_stage5.rds
#         output/mlp_model.rds, figures/fig08_learning_curve.png
#
# WHAT THIS SCRIPT DOES
#   1. Reuses the development rows, folds and predictors chosen in stage 3.
#   2. Compares three architectures (one hidden layer of 16, two layers of 32
#      and 16, two layers of 64 and 32) by the same five-fold cross-validation
#      used for every other model.
#   3. Fits the best architecture on the full development set, plots the
#      training and validation loss by epoch, and reports the metrics.
#
# WHY THESE ARCHITECTURES
#   The sample has 4,929 development rows and 21 design-matrix columns after
#   one-hot encoding. A network much larger than that will memorise. The
#   three sizes span a small, a moderate and a generous model, and the choice is
#   made on held-out folds rather than on the training loss.
################################################################################

source("R/00_setup.R")
source("R/model_utils.R")
source("R/mlp.R")

cat("======================================================================\n")
cat("STAGE 5: NEURAL NETWORK\n")
cat("======================================================================\n\n")

clean <- add_features(readRDS(path_data_clean))
clean$row_id <- seq_len(nrow(clean))
split <- readRDS(file.path(path_output, "split.rds"))
chosen <- readRDS(file.path(path_output, "chosen_glm.rds"))

dev <- clean[split$train_idx, ]
folds <- split$folds
predictors <- attr(terms(chosen$formula), "term.labels")

x_dim <- ncol(model.matrix(reformulate(predictors), data = dev)) - 1
n_epochs <- 200
cat("Development rows:", nrow(dev), "  Design-matrix columns:", x_dim, "\n")
cat("Predictors:", length(predictors), "\n\n")

##### 1. ARCHITECTURE COMPARISON ###############################################

architectures <- list(
  mlp_16    = c(16),
  mlp_32_16 = c(32, 16),
  mlp_64_32 = c(64, 32)
)

cat("--- 1. Five-fold cross-validation over three architectures ------------\n")

cv5 <- list()
fit_time <- numeric(0)
for (nm in names(architectures)) {
  cat("  fitting", nm, "...")
  t_fit <- Sys.time()
  fit_fn <- local({
    h <- architectures[[nm]]
    function(d) fit_mlp_model(d, predictors, h, seed_value)
  })
  cv5[[nm]] <- cv_predict(dev, fit_fn, predict_mlp_model, folds)
  cv5[[nm]]$model <- nm
  fit_time[nm] <- as.numeric(difftime(Sys.time(), t_fit, units = "secs"))
  cat(sprintf(" %.1f s\n", fit_time[nm]))
}
cv5_all <- do.call(rbind, cv5)

rows <- lapply(names(cv5), function(nm) {
  d <- cv5[[nm]]
  m05 <- compute_metrics(d$truth, d$prob, 0.5)
  j <- youden_threshold(d$truth, d$prob)
  mj <- compute_metrics(d$truth, d$prob, j)
  p <- ncol(model.matrix(reformulate(predictors), data = dev)) - 1
  h <- architectures[[nm]]
  n_par <- p * h[1] + h[1] + h[1] + 1
  if (length(h) > 1) n_par <- p * h[1] + h[1] + h[1] * h[2] + h[2] + h[2] + 1
  data.frame(model = nm, hidden = paste(h, collapse = "-"), parameters = n_par,
             fit_seconds = fit_time[nm],
             auc = m05["auc"], pr_auc = m05["pr_auc"],
             brier = m05["brier"], log_loss = m05["log_loss"],
             accuracy_05 = m05["accuracy"], sens_05 = m05["sensitivity"],
             spec_05 = m05["specificity"], youden = j,
             accuracy_j = mj["accuracy"], sens_j = mj["sensitivity"],
             spec_j = mj["specificity"], row.names = NULL)
})
cv5_summary <- do.call(rbind, rows)
cat("\nCross-validated metrics:\n")
print_table(format_metrics(cv5_summary), digits = 3)

best_arch <- cv5_summary$model[which.max(cv5_summary$auc)]
best_hidden <- architectures[[best_arch]]
cat("\nChosen architecture:", best_arch, "with hidden layers",
    paste(best_hidden, collapse = " and "),
    sprintf("(CV AUC %.4f)\n", max(cv5_summary$auc)))

##### 2. FINAL FIT AND LEARNING CURVE ##########################################

cat("\n--- 2. Final fit on the development set -------------------------------\n")
set.seed(seed_value)
final <- fit_mlp_model(dev, predictors, best_hidden, seed_value, epochs = n_epochs)
cat("Stopped at epoch", max(final$history$epoch), "of", n_epochs, "; best epoch",
    final$best_epoch, "with validation loss", sprintf("%.4f", final$best_val_loss), "\n")
cat("Training loss at best epoch:",
    sprintf("%.4f", final$history$train_loss[final$best_epoch]), "\n")

p8 <- final$history %>%
  pivot_longer(c(train_loss, val_loss), names_to = "series", values_to = "loss") %>%
  mutate(series = factor(series, levels = c("train_loss", "val_loss"),
                         labels = c("Training loss", "Validation loss"))) %>%
  ggplot(aes(x = epoch, y = loss, colour = series)) +
  geom_line(linewidth = 0.6) +
  geom_vline(xintercept = final$best_epoch, linetype = "dashed", colour = "grey40",
             linewidth = 0.4) +
  annotate("text", x = final$best_epoch, y = max(final$history$train_loss),
           label = paste("best epoch", final$best_epoch), hjust = -0.05, size = 2.8,
           colour = "grey30") +
  scale_colour_manual(values = c("Training loss" = "#2c7fb8", "Validation loss" = "#d95f0e"),
                      name = NULL) +
  labs(title = sprintf("Validation loss bottoms out at epoch %d", final$best_epoch),
       subtitle = "Cross-entropy loss on the training rows and on the held-out validation rows",
       x = "Epoch", y = "Loss (cross-entropy + L2)",
       caption = paste0("Network with hidden layers ", paste(best_hidden, collapse = " and "),
                        "; mini-batch SGD with momentum; L2 penalty 1e-4.")) +
  theme(legend.position = "top")
save_fig(p8, "fig08_learning_curve.png", width = 7, height = 3.8)

# The final model's in-sample fit, reported only to show it is not memorising:
# the gap between this and the cross-validated AUC is the optimism.
p_dev <- predict_mlp_model(final, dev)
m_dev <- compute_metrics(dev$churn, p_dev, 0.5)
cat("\nMetrics on the development rows (optimistic; 15% of them also chose the epoch):\n")
print(round(m_dev, 4))
cat("Cross-validated AUC for the same architecture:",
    sprintf("%.4f", cv5_summary$auc[cv5_summary$model == best_arch]), "\n")

write_csv(cv5_summary %>% select(-fit_seconds), file.path(path_output, "cv_metrics_stage5.csv"))
saveRDS(cv5_all, file.path(path_output, "cv_predictions_stage5.rds"))
saveRDS(final, file.path(path_output, "mlp_model.rds"))

cat("\nStage 5 complete. Test rows still untouched:", length(split$test_idx), "\n")
