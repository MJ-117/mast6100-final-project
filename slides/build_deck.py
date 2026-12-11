"""Assemble the five rendered slides into the submission deck."""
from pathlib import Path

from PIL import Image, ImageCms
from pptx import Presentation
from pptx.util import Inches
from pptx.dml.color import RGBColor

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "slides" / "render"
OUT = ROOT / "slides" / "MAST6100_Churn_Presentation.pptx"

NOTES = [
    "Title. The project asks whether flexible classifiers beat a well-specified logistic "
    "regression on churn, at a threshold a retention team would use. Data: 7,043 IBM Telco "
    "customers, 19 predictors, 26.5% churn.",
    "Motivation. Acquiring a replacement customer costs more than retaining one, so the model "
    "has to rank risk well enough to justify a targeted offer. Churn is concentrated: "
    "month-to-month and fibre plus electronic-check customers are the high-risk groups.",
    "Data. The audit found 11 structural blanks at tenure zero and 22 duplicate rows "
    "(20 profiles), 7 across the split. Contract and tenure dominate; gender adds nothing. "
    "Caveat: the service-level collapse attenuates some add-on associations.",
    "Methods. Five families under one protocol: stratified 70/30, five-fold CV, thresholds "
    "fixed on out-of-fold predictions, one test evaluation. The neural network is written "
    "from scratch and every gradient is checked against a finite difference.",
    "Results. The logistic model has the best AUC and the best calibration. The forest ranks "
    "well but needs Platt scaling (slope 0.729 to 1.028). At 50 per offer and 500 per lost "
    "customer, cost per 1,000 is 37,796 for the calibrated forest against 39,026 for the "
    "logistic model, a 3% gap with no interval. Limits: one provider, duplicate profiles, "
    "and no interval on the cost gap.",
]

ALT = [
    "Title slide: churn prediction with five model families, 7,043 customers and 26.5 percent churn.",
    "Churn is concentrated: 42.7 percent month-to-month, 11.3 percent one year, 2.8 percent two year.",
    "Data profile: 7,043 customers, 19 predictors, 0.16 percent missing, 70/30 split; contract churn bars.",
    "Methods: five model families under one validation protocol.",
    "Test results table, cost comparison and three takeaways.",
]


def to_srgb(path: Path, dest: Path) -> None:
    img = Image.open(path)
    icc = img.info.get("icc_profile")
    if icc:
        try:
            src_profile = ImageCms.ImageCmsProfile(__import__("io").BytesIO(icc))
            srgb = ImageCms.createProfile("sRGB")
            img = ImageCms.profileToProfile(img, src_profile, srgb, outputMode="RGB")
        except Exception:
            img = img.convert("RGB")
    else:
        img = img.convert("RGB")
    img.save(dest, format="PNG", optimize=True)


def main() -> None:
    tmp = ROOT / "slides" / "render_srgb"
    tmp.mkdir(exist_ok=True)
    images = []
    for i in range(1, 6):
        dest = tmp / f"slide{i}.png"
        to_srgb(SRC / f"slide{i}.png", dest)
        images.append(dest)

    prs = Presentation()
    prs.slide_width = Inches(13.333)
    prs.slide_height = Inches(7.5)
    sld_sz = prs.part._element.find(
        "{http://schemas.openxmlformats.org/presentationml/2006/main}sldSz"
    )
    if sld_sz is not None:
        sld_sz.set("type", "screen16x9")
    blank = prs.slide_layouts[6]
    for i, image in enumerate(images, 1):
        slide = prs.slides.add_slide(blank)
        pic = slide.shapes.add_picture(
            str(image), 0, 0, width=prs.slide_width, height=prs.slide_height
        )
        pic._element.nvPicPr.cNvPr.set("descr", ALT[i - 1])
        slide.notes_slide.notes_text_frame.text = NOTES[i - 1]

    prs.core_properties.title = "Churn prediction: five model families under one protocol"
    prs.core_properties.author = "MJ-117"
    prs.core_properties.subject = "MAST6100 final project"
    prs.save(OUT)
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes, {len(prs.slides)} slides)")


if __name__ == "__main__":
    main()
