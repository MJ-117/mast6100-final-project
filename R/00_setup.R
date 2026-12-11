################################################################################
# MAST6100 Final Project: shared setup
#
# This file defines the folder layout, loads the packages used by every stage,
# checks their versions, and holds the small helper functions used by more than
# one script. Every analysis script starts by sourcing this file, so the paths
# and the plotting style are defined in one place only.
#
# Run every script from the project root (the folder that holds README.md), for
# example with source("run_all.R"), so that the relative paths below resolve.
################################################################################

if (!exists("project_ready")) {

  if (!file.exists("README.md")) {
    stop("Run from the project root (the folder containing README.md).", call. = FALSE)
  }

  # ---- paths ----------------------------------------------------------------
  path_data_raw     <- file.path("data", "telco_churn.csv")            # downloaded source file, untouched
  path_data_clean   <- file.path("data", "processed", "churn_clean.rds")  # cleaned modelling table
  path_figures      <- "figures"                                        # every figure is written here
  path_output       <- "output"                                         # printed tables and model objects

  for (d in c(path_figures, path_output, file.path("data", "processed"))) {
    if (!dir.exists(d)) dir.create(d, recursive = TRUE, showWarnings = FALSE)
  }

  # ---- packages -------------------------------------------------------------
  # dplyr, tidyr, readr, ggplot2, scales: data handling and plots.
  # MASS: linear discriminant analysis.
  # randomForest: bagged ensemble of classification trees.
  # rpart, rpart.plot: a single classification tree and its picture.
  # pROC: ROC curves, AUC and threshold statistics.
  # nnet is not used: the neural network is written from scratch in mlp.R so
  # that every step of the training algorithm can be inspected.
  needed <- c("dplyr", "tidyr", "readr", "ggplot2", "scales",
              "MASS", "randomForest", "rpart", "rpart.plot", "pROC",
              "car", "MLmetrics")

  missing_pkgs <- needed[!vapply(needed, requireNamespace, logical(1), quietly = TRUE)]
  if (length(missing_pkgs) > 0) {
    stop("Missing packages: ", paste(missing_pkgs, collapse = ", "),
         ". Install them with install.packages().", call. = FALSE)
  }

  suppressPackageStartupMessages({
    library(MASS)          # loaded before dplyr: both define select(), dplyr must win
    library(dplyr); library(tidyr); library(readr); library(ggplot2); library(scales)
    library(randomForest); library(rpart); library(rpart.plot); library(pROC)
  })

  # ---- one seed for every random step ---------------------------------------
  seed_value <- 2026
  set.seed(seed_value)

  # ---- plotting defaults ----------------------------------------------------
  # A single theme keeps every figure in the report consistent: white background,
  # light grid, readable base size, and no chart junk.
  theme_project <- theme_minimal(base_size = 11) +
    theme(
      panel.grid.minor  = element_blank(),
      panel.grid.major  = element_line(colour = "grey90", linewidth = 0.3),
      plot.title        = element_text(face = "bold", size = 11),
      plot.subtitle     = element_text(size = 9, colour = "grey35"),
      plot.caption      = element_text(size = 8, colour = "grey45", hjust = 0),
      legend.position   = "bottom",
      legend.title      = element_text(size = 9),
      axis.title        = element_text(size = 9),
      axis.text         = element_text(size = 8)
    )
  theme_set(theme_project)

  col_churn <- c("No" = "#2c7fb8", "Yes" = "#d95f0e")   # same two colours in every chart

  save_fig <- function(plot, filename, width = 7, height = 4.2) {
    path <- file.path(path_figures, filename)
    ggsave(path, plot, width = width, height = height, dpi = 200, bg = "white")
    cat("  figure saved:", path, "\n")
    invisible(path)
  }

  # ---- helper functions -----------------------------------------------------

  # Churn rate with a Wilson 95% interval, used whenever a rate is reported for
  # a subgroup so that small groups are not over-interpreted.
  wilson_ci <- function(successes, n, z = 1.96) {
    p <- successes / n
    denom <- 1 + z^2 / n
    centre <- (p + z^2 / (2 * n)) / denom
    half <- z * sqrt(p * (1 - p) / n + z^2 / (4 * n^2)) / denom
    c(lower = max(0, centre - half), upper = min(1, centre + half))
  }

  # Cramer's V measures the strength of association between two categorical
  # variables on a 0 to 1 scale. It is chi-square rescaled by the sample size,
  # so it can be compared across predictors with different numbers of levels.
  cramers_v <- function(x, y) {
    tab <- table(x, y)
    if (any(dim(tab) < 2)) return(NA_real_)
    chi <- suppressWarnings(chisq.test(tab, correct = FALSE))
    n <- sum(tab)
    sqrt(as.numeric(chi$statistic) / (n * (min(dim(tab)) - 1)))
  }

  # Print a small data frame as a plain table, with rounding controlled per call.
  print_table <- function(x, digits = 3) {
    print(as.data.frame(x), digits = digits, row.names = FALSE)
  }

  project_ready <- TRUE
  cat("Setup complete. Seed:", seed_value, "\n")
  cat("R version:", R.version.string, "\n")
  cat("Package versions:\n")
  for (p in needed) cat(sprintf("  %-12s %s\n", p, as.character(packageVersion(p))))
  cat("Working directory: project root\n\n")
}
