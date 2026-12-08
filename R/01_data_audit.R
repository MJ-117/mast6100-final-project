################################################################################
# MAST6100 Final Project: Stage 1, data acquisition, audit and cleaning
#
# INPUT   data/telco_churn.csv (downloaded on first run if absent)
# OUTPUT  data/processed/churn_clean.rds, the cleaned modelling table
#         printed audit tables in the run log
#
# WHAT THIS SCRIPT DOES
#   1. Downloads the public IBM Telco Customer Churn file if it is not present.
#   2. Audits the raw file: size, types, missing values, duplicates, ranges,
#      level counts and internal consistency.
#   3. Applies the cleaning decisions listed in Section 5, each with its reason.
#   4. Saves the cleaned table and prints a summary of what changed.
#
# The audit is deliberately printed in full. The report refers back to these
# numbers, and a reader who reruns the script sees the same evidence.
################################################################################

source("R/00_setup.R")

cat("======================================================================\n")
cat("STAGE 1: DATA ACQUISITION, AUDIT AND CLEANING\n")
cat("======================================================================\n\n")

##### 1. ACQUIRE THE DATA ######################################################

source_url <- paste0("https://raw.githubusercontent.com/IBM/",
                     "telco-customer-churn-on-icp4d/master/data/",
                     "Telco-Customer-Churn.csv")

if (!file.exists(path_data_raw)) {
  cat("Downloading the source file from the IBM sample repository.\n")
  download.file(source_url, path_data_raw, mode = "wb", quiet = TRUE)
}

raw <- readr::read_csv(path_data_raw, na = c("", "NA"), show_col_types = FALSE)

cat("Source URL:", source_url, "\n")
cat("Raw file:  ", path_data_raw, "\n")
cat("Rows:      ", nrow(raw), "\n")
cat("Columns:   ", ncol(raw), "\n\n")

##### 2. AUDIT: STRUCTURE AND TYPES ############################################

cat("--- 2.1 Column names and types as read -------------------------------\n")
print_table(data.frame(column = names(raw),
                       class  = vapply(raw, function(x) class(x)[1], character(1))))

cat("\n--- 2.2 Missing values ------------------------------------------------\n")
missing_counts <- colSums(is.na(raw))
print_table(data.frame(variable = names(missing_counts),
                       missing  = as.integer(missing_counts),
                       percent  = round(100 * missing_counts / nrow(raw), 2)) %>%
              filter(missing > 0))

rows_any_missing <- sum(!complete.cases(raw))
max_missing_per_row <- max(rowSums(is.na(raw)))
cat("\nRows with at least one missing value:", rows_any_missing,
    sprintf("(%.2f%% of rows)\n", 100 * rows_any_missing / nrow(raw)))
cat("Largest number of missing values in any one row:", max_missing_per_row,
    "of", ncol(raw), "columns\n")
cat("The brief allows up to 30% of observations with missing data; the file is\n")
cat("far inside that limit, and the 11 affected rows are examined in 2.5.\n\n")

cat("--- 2.3 Duplicate rows and identifiers --------------------------------\n")
cat("Fully duplicated rows including the identifier:", sum(duplicated(raw)), "\n")
# customerID is unique by construction, so a duplicate check on the whole frame
# can never fire. The check that matters compares the content columns only.
content_cols <- setdiff(names(raw), "customerID")
content_key <- do.call(paste, c(lapply(raw[, content_cols], as.character), sep = "|"))
dup_any <- duplicated(content_key) | duplicated(content_key, fromLast = TRUE)
cat("Rows repeating an earlier row on all", length(content_cols), "content columns:",
    sum(duplicated(content_key)), "\n")
cat("Rows belonging to a duplicated profile:", sum(dup_any), "\n")
cat("Distinct duplicated profiles:", length(unique(content_key[dup_any])), "\n")
if (any(dup_any)) {
  cat("Churn rate in duplicated profiles:", sprintf("%.2f%%", 100 * mean(raw$Churn[dup_any] == "Yes")),
      " in the rest:", sprintf("%.2f%%", 100 * mean(raw$Churn[!dup_any] == "Yes")), "\n")
  cat("Decision: kept. These are different customer IDs that happen to share every\n")
  cat("recorded attribute; the sample is a cross-section, not a register, and 22\n")
  cat("redundant copies in 7,043 rows cannot move the results. The split overlap is\n")
  cat("reported in the limitations section of the report.\n")
}
cat("Duplicated customer IDs:    ", sum(duplicated(raw$customerID)), "\n")
cat("Unique customer IDs:        ", length(unique(raw$customerID)), "\n")
cat("Blank customer IDs:         ", sum(is.na(raw$customerID) | raw$customerID == ""), "\n\n")

cat("--- 2.4 Binary columns ------------------------------------------------\n")
# No column is constant; this view lists the two-level variables so their
# balance can be read at a glance.
n_unique <- vapply(raw, function(x) length(unique(x)), integer(1))
print_table(data.frame(variable = names(n_unique), unique_values = as.integer(n_unique)) %>%
              filter(unique_values <= 2))

cat("\n--- 2.5 Numeric ranges and the TotalCharges blanks ---------------------\n")
num_summary <- function(x) {
  c(min = min(x, na.rm = TRUE), q1 = unname(quantile(x, .25, na.rm = TRUE)),
    median = median(x, na.rm = TRUE), mean = mean(x, na.rm = TRUE),
    q3 = unname(quantile(x, .75, na.rm = TRUE)), max = max(x, na.rm = TRUE))
}
print_table(round(rbind(tenure          = num_summary(raw$tenure),
                        MonthlyCharges  = num_summary(raw$MonthlyCharges),
                        TotalCharges    = num_summary(raw$TotalCharges)), 2))

# TotalCharges is parsed as numeric because readr turns the 11 blank entries
# into NA before guessing the column type. Those blanks are not random missing
# data: they belong to customers whose tenure is zero, so no bill has been issued
# yet. The check below confirms that explanation.
total_num <- raw$TotalCharges
blank_total <- is.na(total_num)
cat("\nTotalCharges blank:", sum(blank_total), "\n")
cat("Tenure of the blank rows:",
    paste(sort(unique(raw$tenure[blank_total])), collapse = ", "), "\n")
cat("MonthlyCharges of the blank rows:",
    paste(sort(unique(raw$MonthlyCharges[blank_total])), collapse = ", "), "\n")
cat("All blank TotalCharges belong to tenure-zero customers:",
    all(raw$tenure[blank_total] == 0), "\n\n")

cat("--- 2.6 Internal consistency: TotalCharges against tenure ---------------\n")
# For a customer who has been billed every month at the current monthly charge,
# TotalCharges should be close to tenure times MonthlyCharges. It will not be
# exact, because charges change when a customer adds or drops a service. The
# ratio is therefore reported as a range and as a median, not as a pass or fail.
ratio <- total_num / (raw$tenure * raw$MonthlyCharges)
ratio_ok <- is.finite(ratio) & raw$tenure > 0
cat("Customers with tenure > 0:", sum(raw$tenure > 0), "\n")
cat("Ratio TotalCharges / (tenure * MonthlyCharges):\n")
print(round(quantile(ratio[ratio_ok], c(0, .05, .5, .95, 1)), 3))
cat("Correlation between TotalCharges and tenure: ",
    round(cor(total_num, raw$tenure, use = "complete.obs"), 3), "\n\n")

cat("--- 2.7 Categorical level counts --------------------------------------\n")
cat("(sorted by frequency; the modelling factor order is set in section 3)\n")
cat_vars <- c("gender", "SeniorCitizen", "Partner", "Dependents", "PhoneService",
              "MultipleLines", "InternetService", "OnlineSecurity", "OnlineBackup",
              "DeviceProtection", "TechSupport", "StreamingTV", "StreamingMovies",
              "Contract", "PaperlessBilling", "PaymentMethod", "Churn")
for (v in cat_vars) {
  counts <- sort(table(raw[[v]], useNA = "ifany"), decreasing = TRUE)
  cat(sprintf("%-18s %s\n", v, paste(names(counts), counts, sep = "=", collapse = "; ")))
}

cat("\n--- 2.8 Target balance ------------------------------------------------\n")
churn_tab <- table(raw$Churn)
print(churn_tab)
cat("Churn rate:", sprintf("%.2f%%", 100 * mean(raw$Churn == "Yes")), "\n")
cat("Class ratio (no : yes):", sprintf("%.2f : 1", sum(raw$Churn == "No") / sum(raw$Churn == "Yes")), "\n")
cat("The classes are imbalanced. Accuracy alone would therefore be misleading,\n")
cat("because always predicting 'No' would score about 73%. The comparison in\n")
cat("later stages uses AUC, PR-AUC, sensitivity and specificity as well.\n\n")

##### 3. CLEANING DECISIONS ####################################################
#
# D1  Drop customerID from the predictors. It is a unique label with no
#     predictive meaning, and keeping it would let a flexible model memorise.
# D2  Parse TotalCharges as numeric and set the 11 blanks to 0, because those
#     customers have tenure zero and have not been billed.
# D3  Collapse the structural "No internet service" and "No phone service"
#     levels to "No". These levels mean the service does not apply, which is
#     already recorded by InternetService and PhoneService; keeping them would
#     duplicate that information and split thin cells.
# D4  Convert every categorical variable to a factor with an explicit reference
#     level, so coefficients in the logistic model have a stated baseline.
# D5  Keep SeniorCitizen as a two-level factor rather than 0/1, so it enters
#     every model in the same way as the other binary variables.
# D6  Rename columns to snake_case for readability. The mapping is in
#     data/DATA_DICTIONARY.md.
################################################################################

cat("--- 3. Cleaning decisions --------------------------------------------\n")

clean <- raw %>%
  select(-customerID) %>%
  mutate(
    total_charges = TotalCharges,
    total_charges = ifelse(is.na(total_charges) & tenure == 0, 0, total_charges)
  ) %>%
  select(-TotalCharges) %>%
  rename(
    senior_citizen  = SeniorCitizen,
    partner         = Partner,
    dependents      = Dependents,
    phone_service   = PhoneService,
    multiple_lines  = MultipleLines,
    internet_service = InternetService,
    contract        = Contract,
    online_security = OnlineSecurity,
    online_backup   = OnlineBackup,
    device_protection = DeviceProtection,
    tech_support    = TechSupport,
    streaming_tv    = StreamingTV,
    streaming_movies = StreamingMovies,
    paperless_billing = PaperlessBilling,
    payment_method  = PaymentMethod,
    monthly_charges = MonthlyCharges,
    churn           = Churn
  )

# D3: collapse the "service does not apply" levels.
service_vars <- c("multiple_lines", "online_security", "online_backup",
                  "device_protection", "tech_support", "streaming_tv",
                  "streaming_movies")
clean <- clean %>%
  mutate(across(all_of(service_vars),
                ~ ifelse(.x %in% c("No internet service", "No phone service"),
                         "No", .x)))

# D4 and D5: factors with explicit reference levels.
clean <- clean %>%
  mutate(
    gender           = factor(gender, levels = c("Female", "Male")),
    senior_citizen   = factor(senior_citizen, levels = c(0, 1), labels = c("No", "Yes")),
    partner          = factor(partner, levels = c("No", "Yes")),
    dependents       = factor(dependents, levels = c("No", "Yes")),
    phone_service    = factor(phone_service, levels = c("No", "Yes")),
    multiple_lines   = factor(multiple_lines, levels = c("No", "Yes")),
    internet_service = factor(internet_service, levels = c("DSL", "Fiber optic", "No")),
    online_security  = factor(online_security, levels = c("No", "Yes")),
    online_backup    = factor(online_backup, levels = c("No", "Yes")),
    device_protection = factor(device_protection, levels = c("No", "Yes")),
    tech_support     = factor(tech_support, levels = c("No", "Yes")),
    streaming_tv     = factor(streaming_tv, levels = c("No", "Yes")),
    streaming_movies = factor(streaming_movies, levels = c("No", "Yes")),
    contract         = factor(contract, levels = c("Month-to-month", "One year", "Two year")),
    paperless_billing = factor(paperless_billing, levels = c("No", "Yes")),
    payment_method   = factor(payment_method,
                              levels = c("Bank transfer (automatic)",
                                         "Credit card (automatic)",
                                         "Electronic check", "Mailed check")),
    churn            = factor(churn, levels = c("No", "Yes"))
  )

##### 4. POST-CLEANING CHECKS ##################################################

cat("\n--- 4. Post-cleaning checks ------------------------------------------\n")
cat("Rows:", nrow(clean), "  Columns:", ncol(clean), "\n")
cat("Missing values remaining:", sum(is.na(clean)), "\n")
cat("Predictors (excluding the target):", ncol(clean) - 1, "\n")
cat("Numeric predictors: tenure, monthly_charges, total_charges\n")
cat("Categorical predictors:",
    ncol(clean) - 1 - 3, "\n")
cat("Rows where tenure is 0 and total_charges is 0:",
    sum(clean$tenure == 0 & clean$total_charges == 0), "\n")
cat("Factor levels after the collapse:\n")
for (v in service_vars) {
  cat(sprintf("  %-18s %s\n", v, paste(levels(clean[[v]]), collapse = ", ")))
}
cat("Churn:", paste(names(table(clean$churn)), table(clean$churn), sep = "=", collapse = "; "), "\n")

# A final guard: the cleaned table must have no missing values and must contain
# exactly the expected number of rows, because later stages assume both.
stopifnot(nrow(clean) == nrow(raw), sum(is.na(clean)) == 0)

saveRDS(clean, path_data_clean)
cat("\nCleaned table written to:", path_data_clean, "\n")
cat("Stage 1 complete.\n")
