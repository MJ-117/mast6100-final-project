"""Build an editable DOCX version of report.tex using python-docx.

Display equations are rendered from LaTeX to PNG so they stay typeset; tables,
figures, lists and references are rebuilt as native Word objects.
"""
import re
import subprocess
import tempfile
from pathlib import Path

from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Inches, Pt, RGBColor
from PIL import Image

ROOT = Path(__file__).resolve().parent
TEX = ROOT / "report.tex"
OUT = ROOT / "report.docx"
ASSETS = ROOT / "docx_assets"

GREEK = {
    "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε",
    "eta": "η", "theta": "θ", "lambda": "λ", "mu": "μ", "nu": "ν", "pi": "π",
    "rho": "ρ", "sigma": "σ", "tau": "τ", "phi": "φ", "chi": "χ", "psi": "ψ",
    "omega": "ω", "Gamma": "Γ", "Delta": "Δ", "Sigma": "Σ", "Pi": "Π",
    "Theta": "Θ", "Lambda": "Λ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
}
SYMBOLS = {
    "times": "×", "cdot": "·", "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥",
    "neq": "≠", "approx": "≈", "sim": "∼", "pm": "±", "infty": "∞",
    "sum": "Σ", "prod": "Π", "in": "∈", "nabla": "∇", "partial": "∂",
    "top": "ᵀ", "ldots": "…", "dots": "…", "rightarrow": "→", "to": "→",
    "quad": " ", "qquad": "  ", ",": " ", ";": " ", ":": " ", "!": "",
}


def read_tex() -> str:
    lines = []
    for line in TEX.read_text().splitlines():
        if line.lstrip().startswith("%"):
            continue
        line = re.sub(r"(?<!\\)%.*$", "", line)
        lines.append(line)
    return "\n".join(lines)


def braced(s: str, start: int):
    """Return (content, index after the closing brace). start points at '{'."""
    depth = 0
    for i in range(start, len(s)):
        if s[i] == "{":
            depth += 1
        elif s[i] == "}":
            depth -= 1
            if depth == 0:
                return s[start + 1:i], i + 1
    return s[start + 1:], len(s)


def math_to_text(s: str) -> str:
    s = s.replace("\\operatorname{Var}", "Var")
    s = re.sub(r"\\(text|mathrm|mathit|mathbf|operatorname)\{([^{}]*)\}", r"\2", s)
    s = re.sub(r"\\frac\{([^{}]*)\}\{([^{}]*)\}", r"(\1)/(\2)", s)
    s = re.sub(r"\\frac(\w)(\w)", r"\1/\2", s)
    for name, sym in sorted(GREEK.items(), key=lambda kv: -len(kv[0])):
        s = s.replace("\\" + name, sym)
    for name, sym in sorted(SYMBOLS.items(), key=lambda kv: -len(kv[0])):
        s = s.replace("\\" + name, sym)
    s = re.sub(r"\\hat\{([^{}]*)\}", lambda m: m.group(1) + "\u0302", s)
    s = re.sub(r"\\hat\s+(\w)", lambda m: m.group(1) + "\u0302", s)
    s = re.sub(r"\\bar\{([^{}]*)\}", lambda m: m.group(1) + "\u0304", s)
    s = re.sub(r"\\bar\s+(\w)", lambda m: m.group(1) + "\u0304", s)
    s = re.sub(r"\\tilde\{([^{}]*)\}", lambda m: m.group(1) + "\u0303", s)
    sup = {"0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵",
           "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "n": "ⁿ", "i": "ⁱ"}
    sub = {"0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅",
           "6": "₆", "7": "₇", "8": "₈", "9": "₉", "i": "ᵢ", "j": "ⱼ", "k": "ₖ"}

    def sup_repl(m):
        body = m.group(1)
        return "".join(sup.get(c, c) for c in body) if all(c in sup for c in body) else "^" + body

    def sub_repl(m):
        body = m.group(1)
        return "".join(sub.get(c, c) for c in body) if all(c in sub for c in body) else "_" + body

    s = re.sub(r"\^\{([^{}]*)\}", sup_repl, s)
    s = re.sub(r"_\{([^{}]*)\}", sub_repl, s)
    s = re.sub(r"\^(\w)", lambda m: sup.get(m.group(1), "^" + m.group(1)), s)
    s = re.sub(r"_(\w)", lambda m: sub.get(m.group(1), "_" + m.group(1)), s)
    s = s.replace("\\|", "‖").replace("\\{", "{").replace("\\}", "}")
    s = s.replace("{", "").replace("}", "")
    s = re.sub(r"\\([a-zA-Z]+)", r"\1", s)
    s = s.replace("\\", "")
    return re.sub(r"\s+", " ", s).strip()


class Inline:
    """Convert a LaTeX fragment to a list of (text, bold, italic, mono)."""

    def __init__(self, label_map, cite_map):
        self.label_map = label_map
        self.cite_map = cite_map

    def convert(self, s: str):
        segs = []
        self._walk(s, segs, False, False, False)
        return self._merge(segs)

    @staticmethod
    def _merge(segs):
        out = []
        for text, b, i, m in segs:
            if not text:
                continue
            if out and out[-1][1:] == (b, i, m):
                out[-1] = (out[-1][0] + text, b, i, m)
            else:
                out.append((text, b, i, m))
        return out

    def _walk(self, s, segs, bold, italic, mono):
        i = 0
        pattern = re.compile(r"\\(textbf|emph|textit|texttt|underline)\{")
        while i < len(s):
            m = pattern.search(s, i)
            if not m:
                self._plain(s[i:], segs, bold, italic, mono)
                return
            self._plain(s[i:m.start()], segs, bold, italic, mono)
            content, end = braced(s, m.end() - 1)
            name = m.group(1)
            self._walk(content, segs, bold or name == "textbf",
                       italic or name in ("emph", "textit"), mono or name == "texttt")
            i = end

    def _plain(self, s, segs, bold, italic, mono):
        # Display and inline math
        while "$" in s:
            before, rest = s.split("$", 1)
            self._text(before, segs, bold, italic, mono)
            if "$" not in rest:
                s = "$" + rest
                break
            math, s = rest.split("$", 1)
            segs.append((math_to_text(math), bold, italic, mono))
        self._text(s, segs, bold, italic, mono)

    def _text(self, s, segs, bold, italic, mono):
        # \href{url}{text} with a possibly nested text argument
        parts = []
        pos = 0
        while True:
            j = s.find("\\href{", pos)
            if j < 0:
                parts.append(s[pos:])
                break
            parts.append(s[pos:j])
            url, k = braced(s, j + len("\\href"))
            text, k2 = braced(s, k)
            parts.append(text)
            pos = k2
        s = "".join(parts)
        s = re.sub(r"\\ref\{([^{}]*)\}", lambda m: self.label_map.get(m.group(1), "?"), s)
        s = re.sub(r"\\cite\{([^{}]*)\}",
                   lambda m: "[" + ", ".join(str(self.cite_map.get(k.strip(), "?"))
                                             for k in m.group(1).split(",")) + "]", s)
        s = re.sub(r"\\url\{([^{}]*)\}", r"\1", s)

        def href(m):
            return m.group(2)

        s = re.sub(r"\\href\{([^{}]*)\}\{([^{}]*)\}", href, s)
        s = re.sub(r"\\label\{[^{}]*\}", "", s)
        s = s.replace("\\%", "%").replace("\\&", "&").replace("\\_", "_")
        s = s.replace("\\#", "#").replace("\\$", "$")
        s = s.replace("\\'e", "é").replace("\\'a", "á").replace("\\'o", "ó")
        s = s.replace("``", "“").replace("''", "”")
        s = s.replace("~", " ").replace("\\ ", " ")
        s = re.sub(r"\\vspace\{[^{}]*\}", "", s)
        s = s.replace("\\large", "").replace("\\Large", "")
        s = re.sub(r"\\(newline|linebreak|noindent|centering|small|footnotesize)\b", "", s)
        s = s.replace("\\ldots", "…").replace("---", "-").replace("--", "-")
        s = re.sub(r"\\[a-zA-Z]+\*?", "", s)
        s = s.replace("{", "").replace("}", "").replace("\\", "")
        segs.append((s, bold, italic, mono))


def render_equation(body: str, name: str, align: bool) -> Path:
    ASSETS.mkdir(exist_ok=True)
    for junk in ASSETS.glob("*.png.png"):
        junk.unlink()
    png = ASSETS / f"{name}.png"
    if png.exists():
        return png
    if align:
        math = "\\begin{aligned}\n" + body + "\n\\end{aligned}"
    else:
        math = body
    tex = (
        "\\documentclass[11pt]{article}\n"
        "\\usepackage[paperwidth=25cm,paperheight=12cm,margin=2pt]{geometry}\n"
        "\\usepackage{amsmath,amssymb}\n"
        "\\usepackage{lmodern}\n"
        "\\pagestyle{empty}\n"
        "\\begin{document}\n"
        "\\[\n" + math + "\n\\]\n"
        "\\end{document}\n"
    )
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp / "eq.tex").write_text(tex)
        r = subprocess.run(["pdflatex", "-interaction=nonstopmode", "eq.tex"],
                           cwd=tmp, capture_output=True, text=True)
        if r.returncode != 0:
            print("equation failed:", name, r.stdout[-500:])
            return png
        subprocess.run(["pdftoppm", "-png", "-r", "400", "-singlefile",
                        "eq.pdf", str(png.with_suffix(""))], cwd=tmp, check=True)
    img = Image.open(png).convert("RGB")
    gray = img.convert("L")
    bbox = gray.point(lambda v: 0 if v > 245 else 255).getbbox()
    if bbox:
        pad = 12
        box = (max(0, bbox[0] - pad), max(0, bbox[1] - pad),
               min(img.width, bbox[2] + pad), min(img.height, bbox[3] + pad))
        img.crop(box).save(png)
    return png


def add_runs(par, segs, size=None, color=None):
    for text, bold, italic, mono in segs:
        run = par.add_run(text)
        run.bold = bold
        run.italic = italic
        run.font.name = "Consolas" if mono else "Times New Roman"
        run._element.rPr.rFonts.set(qn("w:eastAsia"), "Times New Roman")
        if size:
            run.font.size = Pt(size)
        if color:
            run.font.color.rgb = color


def add_caption(doc, kind, number, text, inline, above=False):
    par = doc.add_paragraph()
    par.alignment = WD_ALIGN_PARAGRAPH.LEFT
    par.paragraph_format.space_before = Pt(6 if above else 2)
    par.paragraph_format.space_after = Pt(4 if above else 8)
    run = par.add_run(f"{kind} {number}. ")
    run.bold = True
    run.font.size = Pt(9)
    add_runs(par, inline.convert(text), size=9)
    return par


def add_table(doc, block, number, inline):
    cap = re.search(r"\\caption\{", block)
    caption = ""
    if cap:
        caption, _ = braced(block, cap.end() - 1)
    tab_start = block.find("\\begin{tabular}")
    spec_start = block.find("{", tab_start + len("\\begin{tabular}")) if tab_start >= 0 else -1
    spec, after = braced(block, spec_start) if spec_start >= 0 else ("", 0)
    body = block[after:block.find("\\end{tabular}")]
    rows = []
    for raw in re.split(r"\\\\", body):
        raw = re.sub(r"\\(toprule|midrule|bottomrule|hline|cmidrule)(\([^)]*\))?", "", raw)
        raw = raw.strip()
        if not raw:
            continue
        cells = [c.strip() for c in raw.split("&")]
        rows.append(cells)
    if not rows:
        return
    ncols = max(len(r) for r in rows)
    add_caption(doc, "Table", number, caption, inline, above=True)
    table = doc.add_table(rows=len(rows), cols=ncols)
    table.style = "Table Grid"
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    table.autofit = False
    if ncols == 3:
        widths = [1.25, 3.20, 2.00]
    elif ncols == 4:
        widths = [1.85, 1.55, 1.55, 1.50]
    else:
        widths = [1.55] + [0.98] * (ncols - 1)
    for row in table.rows:
        for idx, width in enumerate(widths[:ncols]):
            row.cells[idx].width = Inches(width)
        trPr = row._tr.get_or_add_trPr()
        cant = OxmlElement("w:cantSplit")
        trPr.append(cant)
    # Repeat the header row when the table breaks across pages.
    header_tr = table.rows[0]._tr
    header_pr = header_tr.get_or_add_trPr()
    header_pr.append(OxmlElement("w:tblHeader"))
    for r, cells in enumerate(rows):
        for c in range(ncols):
            cell = table.cell(r, c)
            cell.text = ""
            par = cell.paragraphs[0]
            par.paragraph_format.space_after = Pt(1)
            par.paragraph_format.space_before = Pt(1)
            text = cells[c] if c < len(cells) else ""
            bold_cell = "\\textbf{" in text
            add_runs(par, [(math_to_text(text.replace("\\textbf{", "").replace("}", "").replace("$", "")),
                            bold_cell or r == 0, False, False)], size=8.5)
    doc.add_paragraph().paragraph_format.space_after = Pt(2)


def add_figure(doc, block, number, inline):
    cap = re.search(r"\\caption\{", block[block.rfind("\\caption"):])
    overall = ""
    if cap:
        pos = block.rfind("\\caption") + cap.start() + len("\\caption")
        overall, _ = braced(block, pos)
    graphics = re.findall(r"\\includegraphics(?:\[[^\]]*\])?\{([^{}]*)\}", block)
    subcaps = re.findall(r"\\caption\{([^{}]*)\}", block)
    subcaps = [c for c in subcaps if c != overall]
    if not graphics:
        return
    if len(graphics) == 1:
        img = (ROOT / graphics[0]).resolve()
        width = 6.1 if "fig06" not in graphics[0] else 5.6
        if img.exists():
            doc.add_picture(str(img), width=Inches(width))
            doc.paragraphs[-1].alignment = WD_ALIGN_PARAGRAPH.CENTER
    else:
        table = doc.add_table(rows=1, cols=len(graphics))
        table.alignment = WD_TABLE_ALIGNMENT.CENTER
        for idx, path in enumerate(graphics):
            img = (ROOT / path).resolve()
            cell = table.cell(0, idx)
            par = cell.paragraphs[0]
            par.alignment = WD_ALIGN_PARAGRAPH.CENTER
            if img.exists():
                par.add_run().add_picture(str(img), width=Inches(2.85))
            if idx < len(subcaps):
                sub = cell.add_paragraph()
                sub.alignment = WD_ALIGN_PARAGRAPH.CENTER
                add_runs(sub, inline.convert(subcaps[idx]), size=8)
    add_caption(doc, "Figure", number, overall, inline)


def add_list(doc, items, numbered, inline):
    style = "List Number" if numbered else "List Bullet"
    for item in items:
        par = doc.add_paragraph(style=style)
        par.paragraph_format.space_after = Pt(2)
        add_runs(par, inline.convert(item))


def build():
    text = read_tex()
    body = text.split("\\begin{document}", 1)[1].split("\\end{document}", 1)[0]

    # Labels and citations are numbered before parsing so forward references work.
    label_map = {}
    sec_no = 0
    sub_no = 0
    for line in body.splitlines():
        st = line.strip()
        if st.startswith("\\section{"):
            sec_no += 1
            sub_no = 0
        elif st.startswith("\\subsection{"):
            sub_no += 1
        m = re.search(r"\\label\{([^{}]*)\}", st)
        if m and m.group(1).startswith("sec:"):
            label_map[m.group(1)] = f"{sec_no}.{sub_no}" if sub_no else str(sec_no)
    for kind, env in (("Table", "table"), ("Figure", "figure")):
        for n, block in enumerate(re.findall(r"\\begin\{" + env + r"\}.*?\\end\{" + env + r"\}",
                                             body, flags=re.S), 1):
            for lab in re.findall(r"\\label\{([^{}]*)\}", block):
                label_map[lab] = str(n)
    cite_map = {k: n for n, k in enumerate(
        re.findall(r"\\bibitem\{([^{}]*)\}", body), 1)}
    inline = Inline(label_map, cite_map)

    doc = Document()
    sec = doc.sections[0]
    sec.page_width = Cm(21.0)
    sec.page_height = Cm(29.7)
    sec.left_margin = sec.right_margin = Cm(2.3)
    sec.top_margin = sec.bottom_margin = Cm(2.3)

    style = doc.styles["Normal"]
    style.font.name = "Times New Roman"
    style.font.size = Pt(11)
    style.element.rPr.rFonts.set(qn("w:eastAsia"), "Times New Roman")
    style.paragraph_format.line_spacing = 1.05
    style.paragraph_format.space_after = Pt(3)
    for name, size in (("Heading 1", 14), ("Heading 2", 12)):
        st = doc.styles[name]
        st.font.name = "Times New Roman"
        st.font.size = Pt(size)
        st.font.bold = True
        st.font.color.rgb = RGBColor(0x0B, 0x25, 0x45)
        st.paragraph_format.space_before = Pt(12 if name == "Heading 1" else 8)
        st.paragraph_format.space_after = Pt(4)
        st.paragraph_format.keep_with_next = True

    # Title block
    title_m = re.search(r"\\title\{", text)
    if title_m:
        title, _ = braced(text, title_m.end() - 1)
        parts = [p.strip() for p in re.split(r"\\\\\[[^\]]*\]|\\\\", title) if p.strip()]
        for idx, part in enumerate(parts):
            par = doc.add_paragraph()
            par.alignment = WD_ALIGN_PARAGRAPH.CENTER
            par.paragraph_format.space_after = Pt(2)
            add_runs(par, inline.convert(part), size=18 if idx == 0 else 11.5)
            if idx == 0:
                for r in par.runs:
                    r.bold = True
    author_m = re.search(r"\\author\{", text)
    if author_m:
        author, _ = braced(text, author_m.end() - 1)
        for part in [p.strip() for p in author.split("\\\\") if p.strip()]:
            par = doc.add_paragraph()
            par.alignment = WD_ALIGN_PARAGRAPH.CENTER
            par.paragraph_format.space_after = Pt(0)
            add_runs(par, inline.convert(part), size=10.5)
    date_m = re.search(r"\\date\{", text)
    if date_m:
        date, _ = braced(text, date_m.end() - 1)
        par = doc.add_paragraph()
        par.alignment = WD_ALIGN_PARAGRAPH.CENTER
        add_runs(par, inline.convert(date), size=10.5)

    lines = body.splitlines()
    i = 0
    para = []
    table_no = 0
    figure_no = 0
    eq_no = 0

    def flush():
        if not para:
            return
        joined = " ".join(x.strip() for x in para).strip()
        para.clear()
        if not joined:
            return
        p = doc.add_paragraph()
        p.alignment = WD_ALIGN_PARAGRAPH.JUSTIFY
        p.paragraph_format.first_line_indent = Cm(0)
        add_runs(p, inline.convert(joined))

    while i < len(lines):
        line = lines[i].strip()
        if not line:
            flush()
            i += 1
            continue
        if line.startswith("\\section{"):
            flush()
            name, _ = braced(line, line.find("{"))
            level = 1
            if name == "Reproducibility":
                doc.add_page_break()
                name = "Appendix: Reproducibility"
            doc.add_heading(name, level=level)
            i += 1
            continue
        if line.startswith("\\subsection{"):
            flush()
            name, _ = braced(line, line.find("{"))
            doc.add_heading(name, level=2)
            i += 1
            continue
        if line.startswith("\\begin{abstract}"):
            flush()
            block = []
            i += 1
            while not lines[i].strip().startswith("\\end{abstract}"):
                block.append(lines[i])
                i += 1
            doc.add_heading("Abstract", level=2)
            p = doc.add_paragraph()
            p.alignment = WD_ALIGN_PARAGRAPH.JUSTIFY
            add_runs(p, inline.convert(" ".join(x.strip() for x in block)))
            i += 1
            continue
        if line.startswith("\\begin{quote}"):
            flush()
            block = []
            i += 1
            while not lines[i].strip().startswith("\\end{quote}"):
                block.append(lines[i])
                i += 1
            p = doc.add_paragraph()
            p.paragraph_format.left_indent = Cm(1.0)
            p.paragraph_format.right_indent = Cm(0.6)
            p.paragraph_format.space_before = Pt(4)
            p.paragraph_format.space_after = Pt(6)
            add_runs(p, [(t, b, True, m) for t, b, _, m in inline.convert(" ".join(block))])
            i += 1
            continue
        if line.startswith("\\begin{enumerate}") or line.startswith("\\begin{itemize}"):
            flush()
            numbered = "enumerate" in line
            env = "enumerate" if numbered else "itemize"
            i += 1
            items, current = [], []
            while not lines[i].strip().startswith("\\end{" + env + "}"):
                if lines[i].strip().startswith("\\item"):
                    if current:
                        items.append(" ".join(current))
                    current = [lines[i].strip()[5:].strip()]
                else:
                    current.append(lines[i].strip())
                i += 1
            if current:
                items.append(" ".join(current))
            add_list(doc, items, numbered, inline)
            i += 1
            continue
        if line.startswith("\\begin{table}"):
            flush()
            block = []
            i += 1
            while not lines[i].strip().startswith("\\end{table}"):
                block.append(lines[i])
                i += 1
            table_no += 1
            add_table(doc, " ".join(block), table_no, inline)
            i += 1
            continue
        if line.startswith("\\begin{figure}"):
            flush()
            block = []
            i += 1
            while not lines[i].strip().startswith("\\end{figure}"):
                block.append(lines[i])
                i += 1
            figure_no += 1
            add_figure(doc, " ".join(block), figure_no, inline)
            i += 1
            continue
        if line.startswith("\\begin{equation}") or line.startswith("\\begin{align}"):
            flush()
            align = "align" in line
            env = "align" if align else "equation"
            block = []
            i += 1
            while not lines[i].strip().startswith("\\end{" + env + "}"):
                block.append(lines[i])
                i += 1
            png = render_equation(" ".join(block), f"eq{eq_no + 1}", align)
            eq_no += 1
            if png.exists():
                p = doc.add_paragraph()
                p.alignment = WD_ALIGN_PARAGRAPH.CENTER
                p.paragraph_format.space_before = Pt(4)
                p.paragraph_format.space_after = Pt(6)
                p.add_run().add_picture(str(png), width=Inches(min(6.0, Image.open(png).width / 400)))
            i += 1
            continue
        if line.startswith("\\begin{thebibliography}"):
            flush()
            block = []
            i += 1
            while not lines[i].strip().startswith("\\end{thebibliography}"):
                block.append(lines[i])
                i += 1
            doc.add_heading("References", level=1)
            entries = re.split(r"\\bibitem\{[^{}]*\}", " ".join(block))[1:]
            for n, entry in enumerate(entries, 1):
                p = doc.add_paragraph()
                p.paragraph_format.left_indent = Cm(0.8)
                p.paragraph_format.first_line_indent = Cm(-0.8)
                p.paragraph_format.space_after = Pt(2)
                p.add_run(f"[{n}] ").bold = True
                add_runs(p, inline.convert(entry.strip()), size=9.5)
            i += 1
            continue
        if line.startswith("\\begin{center}"):
            flush()
            block = []
            i += 1
            while not lines[i].strip().startswith("\\end{center}"):
                block.append(lines[i])
                i += 1
            p = doc.add_paragraph()
            p.alignment = WD_ALIGN_PARAGRAPH.CENTER
            add_runs(p, [(t, False, False, True) for t, _, _, _ in inline.convert(" ".join(block))])
            i += 1
            continue
        if line.startswith("\\appendix") or line.startswith("\\maketitle"):
            i += 1
            continue
        if line.startswith("\\vspace") or line.startswith("\\pagebreak"):
            flush()
            i += 1
            continue
        para.append(line)
        i += 1
    flush()

    # Page numbers
    footer = sec.footer.paragraphs[0]
    footer.alignment = WD_ALIGN_PARAGRAPH.CENTER
    run = footer.add_run()
    fld = OxmlElement("w:fldSimple")
    fld.set(qn("w:instr"), "PAGE")
    run._r.addnext(fld)

    doc.save(OUT)
    print("wrote", OUT, OUT.stat().st_size)


def equation_no(assets: Path) -> int:
    return len(list(assets.glob("eq*.png"))) + 1


if __name__ == "__main__":
    build()
