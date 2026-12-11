# Submission note

**Module:** MAST6100 Machine Learning and Deep Learning
**Author:** MJ-117
**Deadline:** 11 December 2026

## What to upload to Moodle

1. `report/report.pdf`: the final report, 10 pages, with `report/report.docx` as an editable copy of the same text.
2. `slides/MAST6100_Churn_Presentation.pptx`: the five-slide presentation.
3. The ZIP of code and supporting materials supplied alongside this note.

## Repository

<https://github.com/MJ-117/mast6100-final-project>

The repository contains the same code, data, figures and outputs as the ZIP.
It must be public, or the marker invited as a read-only collaborator, before
the Moodle submission is made.

## How to run

From the project root:

```r
source("run_all.R")
```

The run takes about four to six minutes and writes a timestamped log to
`output/`. R 4.5 or later is required, with the packages listed in the README.
The data file is included, so no download is needed.

## Contents of the ZIP

- `R/`: the pipeline stages, including the from-scratch network and its gradient check.
- `data/`: the source CSV and the data dictionary.
- `figures/`: all figures used in the report and slides.
- `output/`: result tables, model objects and the latest run log.
- `report/`: the LaTeX source, the compiled PDF and the editable DOCX.
- `slides/`: the PPTX deck, its HTML source and the rendered slides.
- `docs/`: the analysis plan written before the work.
- `README.md`: layout, run instructions, results summary and caveats.
