"""Rebuilds Sources/Data/seed.personal.json from GENERAL TRACKER.xlsx (needs openpyxl).
Usage: python3 Scripts/generate_seed.py "<path to GENERAL TRACKER.xlsx>"
The result is personal and ignored by Git. Never write it to seed.json: that is the public sample data.
The app only reads it on first launch, instead of seed.json."""
import json, re, sys
from collections import OrderedDict
from pathlib import Path
import openpyxl

ALIASES = {"NSTP-01": "NSTPLT1"}  # Grade Summary name -> Schedule / Course List name
ACTIVE = "Y1 T2"
wb = openpyxl.load_workbook(sys.argv[1], data_only=True)
txt = lambda v: "" if v is None else str(v).strip()
mins = lambda t: t.hour * 60 + t.minute
DAYS = {d: i for i, d in enumerate(
    ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"], 1)}

terms = OrderedDict()
for t, code, units, gpa, grade, status in wb["Grade Summary"].iter_rows(min_row=2, max_col=6, values_only=True):
    if not code:
        continue
    code = txt(code)
    c = {"code": ALIASES.get(code, code), "aliases": code if code in ALIASES else "",
         "units": float(units), "inGPA": gpa == "Yes",
         "grade": None if grade is None else (f"{grade:.1f}" if isinstance(grade, (int, float)) else txt(grade)),
         "status": txt(status) or None,
         "instructor": "", "section": "", "rooms": "", "email": "", "consultationTime": "",
         "syllabusURL": "", "zoomURL": "", "syllabusNote": "", "components": [], "cutoffs": [], "slots": []}
    terms.setdefault(txt(t), []).append(c)
active = {c["code"]: c for c in terms[ACTIVE]}

for name, room, contact, prof, section, consult, syl, zoom in wb["Course List"].iter_rows(min_row=2, max_col=8, values_only=True):
    if not name:
        continue
    active[txt(name)].update(rooms=txt(room), email=txt(contact), instructor=txt(prof), section=txt(section),
                             consultationTime=txt(consult), syllabusURL=txt(syl), zoomURL=txt(zoom))

cs = wb["Course Summary"]
for r in range(2, cs.max_row + 1):
    name, comp, weight, expected = (cs.cell(r, i).value for i in range(1, 5))
    if name and comp:
        active[txt(name)]["components"].append({"name": txt(comp), "weight": weight, "expectedItems": expected})
        if cs.cell(r, 3).comment:
            active[txt(name)]["syllabusNote"] = txt(cs.cell(r, 3).comment.text)

cv = wb["CourseView"]
for col in range(2, 10):
    c = active[txt(cv.cell(28, col).value)]
    c["cutoffs"] = [{"grade": float(cv.cell(r, 1).value), "minimum": float(cv.cell(r, col).value)} for r in range(29, 37)]

for name, day, start, end, kind, room, prof, notes in wb["Schedule"].iter_rows(min_row=13, max_col=8, values_only=True):
    if not name:
        continue
    active[txt(name)]["slots"].append({"weekday": DAYS[day], "start": mins(start), "end": mins(end),
        "mode": txt(kind), "room": "" if txt(kind) == "Online" else txt(room), "professor": txt(prof),
        "notes": "" if re.match(r"Section ", txt(notes)) else txt(notes)})

out = {"activeTerm": ACTIVE, "terms": [{"code": k, "courses": v} for k, v in terms.items()]}
n = sum(map(len, terms.values())); u = sum(c["units"] for v in terms.values() for c in v if c["inGPA"])
assert (n, u) == (75, 169), (n, u)
Path(__file__).resolve().parent.parent.joinpath("Sources/Data/seed.personal.json").write_text(json.dumps(out, indent=1))
print(n, "courses,", u, "academic units,", sum(len(c["slots"]) for c in terms[ACTIVE]), "class slots")
