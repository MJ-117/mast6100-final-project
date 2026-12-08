################################################################################
# MAST6100 Final Project: run every stage in order
#
# Usage, from the project root:
#     source("run_all.R")
#
# The full console output is also written to output/run_all.log, so the marker
# can compare their run with the one described in the report. Warnings and
# errors still appear in the console, because the log uses sink(split = TRUE).
################################################################################

log_file <- file.path("output", sprintf("run_all_%s.log", format(Sys.time(), "%Y%m%d_%H%M%S")))
if (!dir.exists("output")) dir.create("output")

log_con <- file(log_file, open = "wt")
sink(log_con, split = TRUE)

run_started_at <- Sys.time()
tryCatch({
  source("R/00_setup.R")
  source("R/01_data_audit.R")
  source("R/02_eda.R")
  source("R/03_models.R")
  source("R/04_trees.R")
  source("R/05_neural_network.R")
  source("R/06_evaluation.R")
}, finally = {
  cat("\nRun finished:", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "\n")
  cat("Elapsed:", round(as.numeric(difftime(Sys.time(), run_started_at, units = "mins")), 2), "minutes\n")
  sink()
  close(log_con)
  cat("Log written to:", log_file, "\n")
})
