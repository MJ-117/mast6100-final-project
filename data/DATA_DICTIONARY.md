# Data dictionary: IBM Telco Customer Churn

## Source

IBM Telco Customer Churn sample data, published by IBM for its watsonx (formerly
Watson Studio) sample notebooks. The copy used here is taken from the IBM
GitHub repository:

    https://github.com/IBM/telco-customer-churn-on-icp4d

Direct file:

    https://raw.githubusercontent.com/IBM/telco-customer-churn-on-icp4d/master/data/Telco-Customer-Churn.csv

The file is a public sample supplied for demonstration and teaching. It carries
no personal data: `customerID` is a random label, and there are no names,
addresses or payment details.

## Size

- 7,043 rows, one per customer
- 21 columns: 1 identifier, 19 predictors, 1 target
- 0 duplicate rows including the identifier; 22 rows repeat an earlier row on all
  20 content columns (20 profiles, 7 of which appear on both sides of the split).
  They are kept: these are different customer IDs that share every recorded
  attribute, and the report states the overlap as a limitation.
- 11 rows with one missing value each (0.16% of rows)

## Variables

| Column in source | Name in this project | Type | Values | Role |
|---|---|---|---|---|
| customerID | (dropped) | text | random label | identifier, excluded from modelling |
| gender | gender | binary | Female, Male | predictor |
| SeniorCitizen | senior_citizen | binary | 0, 1 (mapped to No, Yes) | predictor |
| Partner | partner | binary | No, Yes | predictor |
| Dependents | dependents | binary | No, Yes | predictor |
| tenure | tenure | integer | 0 to 72 months | predictor |
| PhoneService | phone_service | binary | No, Yes | predictor |
| MultipleLines | multiple_lines | binary after cleaning | No, Yes (source also No phone service) | predictor |
| InternetService | internet_service | 3 levels | DSL, Fiber optic, No | predictor |
| OnlineSecurity | online_security | binary after cleaning | No, Yes (source also No internet service) | predictor |
| OnlineBackup | online_backup | binary after cleaning | No, Yes (source also No internet service) | predictor |
| DeviceProtection | device_protection | binary after cleaning | No, Yes (source also No internet service) | predictor |
| TechSupport | tech_support | binary after cleaning | No, Yes (source also No internet service) | predictor |
| StreamingTV | streaming_tv | binary after cleaning | No, Yes (source also No internet service) | predictor |
| StreamingMovies | streaming_movies | binary after cleaning | No, Yes (source also No internet service) | predictor |
| Contract | contract | 3 levels | Month-to-month, One year, Two year | predictor |
| PaperlessBilling | paperless_billing | binary | No, Yes | predictor |
| PaymentMethod | payment_method | 4 levels | Bank transfer (automatic), Credit card (automatic), Electronic check, Mailed check | predictor |
| MonthlyCharges | monthly_charges | numeric | 18.25 to 118.75 USD | predictor |
| TotalCharges | total_charges | numeric | 0 to 8,684.80 USD; 11 structural zeros from tenure-0 customers | predictor |
| Churn | churn | binary | No, Yes | target |

## Missing data

`TotalCharges` is stored as text in the source file because 11 entries are blank.
All 11 belong to customers with `tenure = 0`: they joined in the current month and
have not been billed yet. The blanks are therefore structural, not unknown, and
are set to 0. No other variable has a missing value, so no imputation is used
anywhere in the analysis.

## Cleaning decisions

1. **Identifier dropped.** `customerID` is unique to each row and carries no
   information about churn. Keeping it would allow a flexible model to memorise
   individual customers.
2. **TotalCharges parsed and blanks set to 0.** Justified above, and checked in
   `R/01_data_audit.R` section 2.5.
3. **Structural levels collapsed.** "No internet service" and "No phone service"
   mean the service does not apply to that customer. That is already recorded by
   `internet_service` and `phone_service`, so the seven service variables are
   reduced to No and Yes. This avoids duplicating the same information and avoids
   splitting thin cells: the six internet-service variables each had 1,526 such
   rows, and `multiple_lines` had 682 (the no-phone group). The collapse merges
   a low-churn structural group with a higher-churn declined group, which
   attenuates their measured association; stage 2 reports Cramer's V within
   internet users alongside the pooled value and the report states the caveat.
4. **Factors with explicit reference levels.** The reference level is the first
   level listed in the table above. It matters for interpreting logistic
   coefficients: every odds ratio is relative to that baseline.
5. **SeniorCitizen as a factor.** The source stores it as 0/1. It is converted to
   No/Yes so that it enters every model in the same way as the other binary
   variables.

## Checks performed

- No duplicate identifiers. 22 rows repeat an earlier row on the 20 content
  columns; they are kept and reported as a limitation.
- `Churn` takes exactly two values, with no blanks.
- `tenure` runs from 0 to 72 months with no impossible values.
- `MonthlyCharges` and `TotalCharges` are non-negative and within plausible
  bounds. `TotalCharges` has 11 zeros, all at tenure 0.
- `TotalCharges / (tenure * MonthlyCharges)` has median 1.000 and 5th to 95th
  percentile 0.924 to 1.075 for customers with tenure above zero. The ratio is
  not exactly 1 because charges change when services are added or removed, which
  is expected and not an error.
- After cleaning: 7,043 rows, 0 missing values, 19 predictors.

## Known limitations

- One cross-section, so the data show association, not cause. A customer who
  churns cannot be observed after leaving, and there is no time ordering.
- The sample comes from one provider and one period. Churn rates and the strength
  of each predictor need not transfer to another market.
- `TotalCharges` is close to `tenure * MonthlyCharges` by construction, so the
  three numeric variables overlap. This is checked with variance inflation
  factors before the logistic model is interpreted.
- The target is imbalanced (26.54% positive), so accuracy is reported alongside
  AUC, PR-AUC, sensitivity and specificity, never on its own.
