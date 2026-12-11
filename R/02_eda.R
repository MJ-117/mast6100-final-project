################################################################################
# MAST6100 Final Project: Stage 2, exploratory data analysis
#
# INPUT   data/processed/churn_clean.rds
# OUTPUT  figures/fig01 ... fig05 (PNG), printed tables in the run log
#
# WHAT THIS SCRIPT DOES
#   1. Describes the target and the imbalance.
#   2. Quantifies how churn varies with contract, internet service, payment
#      method and tenure, with confidence intervals so thin groups are visible.
#   3. Measures the strength of association of every predictor with churn,
#      using Cramer's V for categorical variables and a point-biserial
#      correlation for numeric ones.
#   4. Compares the charges of churned and retained customers.
#   5. Saves five figures used in the report.
#
# The purpose is to let the data choose the models: if effects are mostly
# additive and monotone, a logistic model should do well; if there are strong
# interactions and thresholds, tree ensembles and a neural network should add
# something. Both possibilities are checked here rather than assumed.
################################################################################

source("R/00_setup.R")

cat("======================================================================\n")
cat("STAGE 2: EXPLORATORY DATA ANALYSIS\n")
cat("======================================================================\n\n")

clean <- readRDS(path_data_clean)

##### 1. TARGET ################################################################

cat("--- 1. Target distribution -------------------------------------------\n")
churn_n <- table(clean$churn)
print(churn_n)
cat(sprintf("Churn rate: %.2f%%  (95%% CI %.2f%% to %.2f%%)\n",
            100 * mean(clean$churn == "Yes"),
            100 * wilson_ci(sum(clean$churn == "Yes"), nrow(clean))[1],
            100 * wilson_ci(sum(clean$churn == "Yes"), nrow(clean))[2]))

##### 2. CHURN BY CONTRACT #####################################################
#
# Contract is expected to be the strongest single predictor. A month-to-month
# customer can leave at any time; a two-year customer faces a penalty for
# leaving early. If the data show the expected ordering, contract is a real
# signal rather than noise, and the models must be able to represent it.
################################################################################

cat("\n--- 2. Churn by contract ---------------------------------------------\n")
by_contract <- clean %>%
  group_by(contract) %>%
  summarise(n = n(), churned = sum(churn == "Yes"), rate = churned / n, .groups = "drop")
ci <- t(mapply(wilson_ci, by_contract$churned, by_contract$n))
by_contract$lower <- ci[, 1]
by_contract$upper <- ci[, 2]
by_contract$rate_pct <- round(100 * by_contract$rate, 2)
print_table(by_contract %>% select(contract, n, churned, rate_pct,
                                   lower = lower, upper = upper) %>%
              mutate(lower = round(100 * lower, 1), upper = round(100 * upper, 1)))

p1 <- ggplot(by_contract, aes(x = contract, y = rate, fill = contract)) +
  geom_col(width = 0.62, show.legend = FALSE) +
  geom_errorbar(aes(ymin = lower, ymax = upper), width = 0.12, linewidth = 0.4) +
  geom_text(aes(y = upper, label = sprintf("%.1f%%\n(n = %s)", 100 * rate, comma(n))),
            vjust = -0.35, size = 3) +
  scale_fill_manual(values = c("#9ecae1", "#4292c6", "#08519c")) +
  scale_y_continuous(labels = percent_format(accuracy = 1),
                     limits = c(0, max(by_contract$upper) * 1.25),
                     expand = expansion(mult = c(0, 0.02))) +
  labs(title = "Churn rate by contract type",
       subtitle = "Bars show the observed rate; whiskers are Wilson 95% intervals",
       x = NULL, y = "Churn rate",
       caption = "Source: IBM Telco Customer Churn (n = 7,043).") +
  theme(panel.grid.major.x = element_blank())
save_fig(p1, "fig01_churn_by_contract.png", width = 6.6, height = 4.2)

##### 3. CHURN BY TENURE #######################################################
#
# Tenure is continuous and is likely to act non-linearly: new customers churn
# far more than established ones, and the risk may flatten after the first year.
# Six-month bins keep at least 100 customers per point, so the rates are stable
# enough to plot without smoothing.
################################################################################

cat("\n--- 3. Churn by tenure -----------------------------------------------\n")
clean <- clean %>%
  mutate(tenure_bin = cut(tenure, breaks = c(-1, seq(5, 65, by = 6), 72),
                          labels = c("0-5", "6-11", "12-17", "18-23", "24-29",
                                     "30-35", "36-41", "42-47", "48-53", "54-59",
                                     "60-65", "66-72")))

by_tenure <- clean %>%
  group_by(tenure_bin) %>%
  summarise(n = n(), churned = sum(churn == "Yes"), rate = churned / n, .groups = "drop")
ci <- t(mapply(wilson_ci, by_tenure$churned, by_tenure$n))
by_tenure$lower <- ci[, 1]
by_tenure$upper <- ci[, 2]
print_table(by_tenure %>% mutate(rate_pct = round(100 * rate, 1),
                                 lower = round(100 * lower, 1),
                                 upper = round(100 * upper, 1)) %>%
              select(tenure_bin, n, churned, rate_pct, lower, upper))

p2 <- ggplot(by_tenure, aes(x = tenure_bin, y = rate, group = 1)) +
  geom_ribbon(aes(ymin = lower, ymax = upper), fill = "#d95f0e", alpha = 0.15) +
  geom_line(colour = "#d95f0e", linewidth = 0.7) +
  geom_point(colour = "#d95f0e", size = 1.8) +
  scale_y_continuous(labels = percent_format(accuracy = 1), limits = c(0, NA),
                     expand = expansion(mult = c(0, 0.08))) +
  labs(title = "Churn rate falls sharply over the first two years",
       subtitle = "Six-month tenure bands (the final band spans 66-72 months); shaded area is the 95% Wilson interval",
       x = "Tenure (months)", y = "Churn rate",
       caption = "Source: IBM Telco Customer Churn (n = 7,043).") +
  theme(panel.grid.major.x = element_blank())
save_fig(p2, "fig02_churn_by_tenure.png", width = 7, height = 4.2)

##### 4. CHURN BY INTERNET SERVICE AND PAYMENT METHOD ##########################
#
# These two variables are the second and third strongest signals in the file.
# Plotting them together checks whether their effects are separate or whether
# one is explained by the other (for example, fibre customers may simply be
# more likely to pay by electronic check).
################################################################################

cat("\n--- 4. Churn by internet service and payment method -------------------\n")
by_service <- clean %>%
  group_by(internet_service, payment_method) %>%
  summarise(n = n(), churned = sum(churn == "Yes"), rate = churned / n, .groups = "drop") %>%
  mutate(label = sprintf("%.0f%%\n(n=%d)", 100 * rate, n))
print_table(by_service %>% mutate(rate_pct = round(100 * rate, 1)) %>%
              select(internet_service, payment_method, n, churned, rate_pct) %>%
              arrange(internet_service, desc(rate_pct)), digits = 2)

p3 <- ggplot(by_service, aes(x = payment_method, y = internet_service, fill = rate)) +
  geom_tile(colour = "white", linewidth = 1.2) +
  geom_text(aes(label = label), size = 2.9, lineheight = 0.95) +
  scale_fill_gradient(low = "#f7fbff", high = "#d95f0e",
                      labels = percent_format(accuracy = 1),
                      breaks = c(0, 0.2, 0.4, 0.6), limits = c(0, 0.6),
                      name = "Churn rate",
                      guide = guide_colourbar(barwidth = unit(9, "cm"),
                                              barheight = unit(0.35, "cm"))) +
  labs(title = "Fibre customers on electronic checks churn most",
       subtitle = "Cell values are churn rates with group sizes in brackets",
       x = NULL, y = NULL,
       caption = "Source: IBM Telco Customer Churn (n = 7,043).") +
  theme(panel.grid = element_blank(),
        axis.text.x = element_text(angle = 20, hjust = 1))
save_fig(p3, "fig03_churn_service_payment.png", width = 7, height = 4.2)

##### 5. ASSOCIATION OF EVERY PREDICTOR WITH CHURN #############################

cat("\n--- 5. Strength of association with churn ----------------------------\n")
cat_category <- c("gender", "senior_citizen", "partner", "dependents",
                  "phone_service", "multiple_lines", "internet_service",
                  "online_security", "online_backup", "device_protection",
                  "tech_support", "streaming_tv", "streaming_movies",
                  "contract", "paperless_billing", "payment_method")

association <- data.frame(
  variable = cat_category,
  cramers_v = vapply(cat_category, function(v) cramers_v(clean[[v]], clean$churn), numeric(1)),
  levels = vapply(cat_category, function(v) nlevels(clean[[v]]), integer(1))
) %>% arrange(desc(cramers_v))
association$cramers_v <- round(association$cramers_v, 3)
print_table(association)

# The six internet-service variables had a structural "No internet service"
# level and multiple_lines had "No phone service"; both were collapsed to "No"
# in stage 1. The table compares the pooled association with the association
# within the group to which each service applies. It is a population
# comparison, not the causal effect of the collapse.
internet_vars <- c("online_security", "online_backup", "device_protection",
                   "tech_support", "streaming_tv", "streaming_movies")
internet_only <- clean[clean$internet_service != "No", ]
phone_only <- clean[clean$phone_service != "No", ]
attenuation <- rbind(
  do.call(rbind, lapply(internet_vars, function(v) {
    data.frame(variable = v, group = "internet users",
               pooled = cramers_v(clean[[v]], clean$churn),
               within = cramers_v(internet_only[[v]], internet_only$churn))
  })),
  data.frame(variable = "multiple_lines", group = "phone users",
             pooled = cramers_v(clean$multiple_lines, clean$churn),
             within = cramers_v(phone_only$multiple_lines, phone_only$churn))
)
attenuation$difference <- attenuation$within - attenuation$pooled
cat("\nPooled association against association within the applicable group:\n")
print_table(attenuation %>% mutate(across(where(is.numeric), ~ round(.x, 3))), digits = 3)
cat("Security, support, backup and device protection are stronger within internet\n")
cat("users; streaming is not, and multiple_lines is unchanged within phone users.\n")
cat("The pooled figures therefore mix 'service not applicable' with 'service declined'.\n")

# Point-biserial correlation is the ordinary Pearson correlation between a 0/1
# target and a numeric predictor, so it is comparable in sign and magnitude.
cat("\nPoint-biserial correlation with churn (positive means higher churn):\n")
for (v in c("tenure", "monthly_charges", "total_charges")) {
  r <- cor(clean[[v]], as.integer(clean$churn == "Yes"))
  cat(sprintf("  %-16s r = %+.3f\n", v, r))
}

p5 <- association %>%
  mutate(variable = factor(variable, levels = rev(variable)),
         label = sprintf("%.2f", cramers_v)) %>%
  ggplot(aes(x = cramers_v, y = variable, fill = cramers_v)) +
  geom_col(width = 0.68, show.legend = FALSE) +
  geom_text(aes(label = label), hjust = -0.25, size = 2.9) +
  scale_fill_gradient(low = "#c6dbef", high = "#08519c") +
  scale_x_continuous(limits = c(0, max(association$cramers_v) * 1.18),
                     expand = expansion(mult = c(0, 0.01))) +
  labs(title = "Contract, internet service and payment method carry the signal",
       subtitle = "Cramer's V with churn (0 = no association, 1 = perfect association)",
       x = "Cramer's V", y = NULL,
       caption = "Source: IBM Telco Customer Churn (n = 7,043).") +
  theme(panel.grid.major.y = element_blank())
save_fig(p5, "fig05_association.png", width = 7, height = 4.6)

##### 6. CHARGES OF CHURNED AND RETAINED CUSTOMERS #############################

cat("\n--- 6. Charges by churn status ----------------------------------------\n")
charge_summary <- clean %>%
  group_by(churn) %>%
  summarise(across(c(monthly_charges, total_charges, tenure),
                   list(median = median, mean = mean), .names = "{.col}_{.fn}"),
            .groups = "drop")
print_table(charge_summary %>% mutate(across(where(is.numeric), ~ round(.x, 1))), digits = 1)

# A standardised mean difference puts the three variables on one scale. It is
# the mean difference divided by the pooled standard deviation, so 0.2 is small,
# 0.5 moderate and 0.8 large by the usual convention.
smd <- function(x, g) {
  n1 <- sum(g); n0 <- sum(!g)
  (mean(x[g]) - mean(x[!g])) / sqrt(((n1 - 1) * var(x[g]) + (n0 - 1) * var(x[!g])) / (n1 + n0 - 2))
}
g <- clean$churn == "Yes"
cat("\nStandardised mean difference (churned minus retained):\n")
for (v in c("monthly_charges", "total_charges", "tenure")) {
  cat(sprintf("  %-16s %+.2f\n", v, smd(clean[[v]], g)))
}

p4 <- clean %>%
  select(monthly_charges, total_charges, churn) %>%
  pivot_longer(-churn, names_to = "variable", values_to = "value") %>%
  mutate(variable = factor(variable,
                           levels = c("monthly_charges", "total_charges"),
                           labels = c("Monthly charges (USD)", "Total charges (USD)"))) %>%
  ggplot(aes(x = value, fill = churn)) +
  geom_density(alpha = 0.45, colour = NA, adjust = 1.1) +
  facet_wrap(~variable, scales = "free", nrow = 1) +
  scale_fill_manual(values = col_churn, name = "Churn") +
  scale_x_continuous(labels = dollar_format(accuracy = 1)) +
  scale_y_continuous(labels = NULL) +
  labs(title = "Churned customers pay more per month but have paid less in total",
       subtitle = "Total charges are right-skewed, with most customers below $4,000; both panels use the raw dollar scale",
       x = NULL, y = "Density",
       caption = "Source: IBM Telco Customer Churn (n = 7,043).") +
  theme(panel.grid.major.y = element_blank())
save_fig(p4, "fig04_charges_by_churn.png", width = 7, height = 4)

cat("\nStage 2 complete. Five figures written to", path_figures, "\n")
