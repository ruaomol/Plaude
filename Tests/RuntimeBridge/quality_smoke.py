"""Real Office/Chromium fixtures for the independent quality runtime."""
import importlib.util
import json
from pathlib import Path
import sys

quality = Path(sys.argv[1])
out = Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True)
spec = importlib.util.spec_from_file_location("quality", quality)
q = importlib.util.module_from_spec(spec); spec.loader.exec_module(q)
from openpyxl import Workbook, load_workbook
from openpyxl.styles import Font, PatternFill
wb = Workbook(); ws = wb.active; ws.title = "Budget"
ws.append(["Item", "Amount"]); ws.append(["Design", 120]); ws.append(["Build", 240]); ws.append(["Total", "=SUM(B2:B3)"])
ws.freeze_panes = "A2"; ws.column_dimensions["A"].width = 24; ws.column_dimensions["B"].width = 18
for cell in ws[1]: cell.font = Font(bold=True, color="FFFFFF"); cell.fill = PatternFill("solid", fgColor="233A36")
wb.save(out / "budget.xlsx")
from docx import Document
doc = Document(); doc.add_heading("Production workflow review", 0); doc.add_paragraph("A readable document with a real table and a clear heading hierarchy.")
table = doc.add_table(rows=2, cols=2); table.cell(0, 0).text = "Check"; table.cell(0, 1).text = "Status"; table.cell(1, 0).text = "Read back"; table.cell(1, 1).text = "Passed"
doc.save(out / "report.docx")
from pptx import Presentation
from pptx.util import Inches
deck = Presentation(); deck.slide_width = Inches(13.333); deck.slide_height = Inches(7.5)
slide = deck.slides.add_slide(deck.slide_layouts[1]); slide.shapes.title.text = "Review, render, verify"; slide.placeholders[1].text = "Actual files\nActual renderers\nExplicit verification limits"
deck.save(out / "review.pptx")
from reportlab.pdfgen import canvas
c = canvas.Canvas(str(out / "brief.pdf")); c.drawString(72, 740, "Independent production workflow"); c.drawString(72, 710, "PDF page rendering and file read-back."); c.save()
(out / "page.html").write_text('<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>QA</title><style>body{margin:0;padding:6vw;font:18px Georgia;background:#f7f4ed;color:#243b36}main{max-width:800px}button{padding:12px 24px}</style><main><h1>Small details. Real outcomes.</h1><p>A responsive page with a working local interaction.</p><button onclick="this.textContent=\'Confirmed\'">Confirm</button></main></html>')
reports = [q.check(out / name, render=True, recalculate=name.endswith("xlsx")) for name in ["budget.xlsx", "report.docx", "review.pptx", "brief.pdf", "page.html"]]
assert all(r["status"] == "passed" and r["renders"] for r in reports), reports
computed = load_workbook(out / "budget.xlsx", data_only=True)
assert computed.active["B4"].value == 360
assert reports[0]["formulaCells"] == reports[0]["cachedFormulaCells"] == 1
broken = Workbook(); broken.active["A1"] = "=1/0"; broken.save(out / "broken.xlsx")
negative = q.check(out / "broken.xlsx", recalculate=True)
assert negative["status"] == "failed" and any("#DIV/0!" in x for x in negative["errors"])
(out / "broken.html").write_text('<html><body><div style="width:2000px">Overflow</div><script>throw Error("QA error")</script></body></html>')
negative_html = q.check(out / "broken.html", render=True)
assert negative_html["status"] == "failed" and any("horizontal overflow" in x for x in negative_html["errors"]) and any("QA error" in x for x in negative_html["errors"])
(out / "validation.json").write_text(json.dumps({"passed": True, "reports": reports, "detectedFormulaError": negative, "detectedBrowserErrors": negative_html}, indent=2))
print(json.dumps({"passed": True, "formats": len(reports), "renders": sum(len(x["renders"]) for x in reports), "calculatedSUM": 360, "negativeCases": 2}))
