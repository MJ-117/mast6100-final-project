################################################################################
# MAST6100 Final Project: run every stage in order
#
# Usage, from the project root:
#     source("run_all.R")
#
# Printed output and messages/warnings are written to
# output/run_all_<timestamp>.log. Each stage is announced, and a failure is
# written to the log as "STAGE FAILED" before the error is re-raised, so a
# partial log cannot be mistaken for a complete run.
################################################################################

log_file <- file.path("output", sprintf("run_all_%s.log", format(Sys.time(), "%Y%m%d_%H%M%S")))
if (!dir.exists("output")) dir.create("output")

log_con <- file(log_file, open = "wt")
sink(log_con, split = TRUE)          # printed output to console and log
sink(log_con, type = "message")      # warnings and messages to the log
options(warn = 1)                    # show warnings as they happen

run_started_at <- Sys.time()
run_ok <- FALSE

run_stage <- function(file) {
  cat("\n----------------------------------------------------------------------\n")
  cat(">>> ", file, "\n", sep = "")
  tryCatch(
    source(file),
    error = function(e) {
      cat("STAGE FAILED: ", conditionMessage(e), "\n", sep = "")
      stop(e)
    }
  )
}

tryCatch({
  run_stage("R/00_setup.R")
  run_stage("R/01_data_audit.R")
  run_stage("R/02_eda.R")
  run_stage("R/03_models.R")
  run_stage("R/04_trees.R")
  run_stage("R/05_neural_network.R")
  run_stage("R/05b_gradient_check.R")
  run_stage("R/06_evaluation.R")
  run_ok <- TRUE
}, finally = {
  if (run_ok) {
    cat("\nRun finished:", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "\n")
    cat("Elapsed:", round(as.numeric(difftime(Sys.time(), run_started_at, units = "mins")), 2), "minutes\n")
  } else {
    cat("\nRun ABORTED after",
        round(as.numeric(difftime(Sys.time(), run_started_at, units = "mins")), 2),
        "minutes. See STAGE FAILED above.\n")
  }
  sink(type = "message")
  sink()
  close(log_con)
  cat("Log written to:", log_file, "\n")
})
