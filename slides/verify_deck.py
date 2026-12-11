"""Check the assembled deck's geometry, pictures, alt text and notes."""
from pathlib import Path
from zipfile import ZipFile

from pptx import Presentation
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
DECK = ROOT / "slides" / "MAST6100_Churn_Presentation.pptx"

prs = Presentation(DECK)
print("slide size", prs.slide_width, prs.slide_height)
print("slides", len(prs.slides))
assert len(prs.slides) == 5
assert abs(prs.slide_width - 12192000) < 1000
assert abs(prs.slide_height - 6858000) < 1000

for i, slide in enumerate(prs.slides, 1):
    pics = [s for s in slide.shapes if s.shape_type == 13]
    assert len(pics) == 1, (i, len(pics))
    pic = pics[0]
    assert (pic.left, pic.top, pic.width, pic.height) == (0, 0, prs.slide_width, prs.slide_height)
    descr = pic._element.nvPicPr.cNvPr.get("descr")
    notes = slide.notes_slide.notes_text_frame.text if slide.has_notes_slide else ""
    print(i, "picture ok", "alt:", bool(descr), "notes chars:", len(notes))
    assert descr and notes

with ZipFile(DECK) as z:
    media = [n for n in z.namelist() if n.startswith("ppt/media/")]
    print("media files", len(media), media)
    assert len(media) == 5
    for name in media:
        with z.open(name) as fh:
            im = Image.open(fh)
            print(name, im.size, im.mode)
            assert im.size == (5120, 2880)
    pres = z.read("ppt/presentation.xml").decode("utf-8")
    print("sldSz:", pres[pres.find("<p:sldSz"):pres.find("<p:sldSz") + 120])
    assert "screen16x9" in pres or "cx=\"12192000\"" in pres

print("deck ok")
