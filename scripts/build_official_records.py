"""Build the current catalog from official result tables and checked records."""

import argparse
import json
import re
import unicodedata
from collections import Counter, defaultdict
from datetime import datetime
from pathlib import Path

from pypdf import PdfReader


SWIM = {
    "LCM": ("长池（50 米池）", "8169e904-5648-448b-a32f-9edc581ddeff", "LCM"),
    "SCM": ("短池（25 米池）", "f3dbb0a4-c793-4635-8335-2122bb1214f9", "SCM"),
}
STROKES = {
    "Freestyle": "自由泳", "Backstroke": "仰泳", "Breaststroke": "蛙泳",
    "Butterfly": "蝶泳", "Medley": "个人混合泳",
}
SWIM_HEADER = re.compile(r"(LCM|SCM) (Women|Men) (\d+)m (\w+) \((\d+)-(\d+)\)")
SWIM_RESULT = re.compile(
    r"(\d+(?::\d{2})?\.\d{2})\s+([A-Z]{3})\s+(.+?)\s+(\d{1,2} [A-Za-z]{3} \d{4})"
)
WMA_FILES = {
    "om": "Outdoor-Men", "ow": "Outdoor-Women",
    "im": "Indoor-Men", "iw": "Indoor-Women",
}
WMA_DISTANCES = {60, 100, 200, 400, 800, 1500, 3000, 5000, 10000}
WMA_FIELDS = {
    "High Jump": "跳高", "Pole Vault": "撑杆跳高", "Long Jump": "跳远",
    "Triple Jump": "三级跳远", "Shot Put": "铅球", "Weight Throw": "掷重锤",
    "Discus": "铁饼", "Hammer": "链球",
}
WMA_RESULT = re.compile(
    r"([WM])\s*(\d{2,3})\s+(\d+(?::\d{2})?(?:\.\d+)?)\s+"
    r"(?:([+−-]?\d\.\d)\s+)?(.+?)\s+([A-Z]{3})\s+(\d{2,3})\s+"
    r"(\d{1,2}/\d{1,2}/(?:\d{4}|\d{2}))\s+(.+)"
)


def lines(path):
    for i, page in enumerate(PdfReader(path).pages, 1):
        text = page.extract_text(extraction_mode="layout")
        for line in unicodedata.normalize("NFKC", text).splitlines():
            if line.strip():
                yield i, line.strip()


def swim_records(path, expected_course):
    sections = {}
    for page, line in lines(path):
        heading = SWIM_HEADER.fullmatch(line)
        if heading:
            key = heading.groups()
            if key[0] != expected_course or key in sections:
                raise ValueError(f"Unexpected swimming heading: {line}")
            sections[key] = (page, [])
        result = SWIM_RESULT.fullmatch(line)
        if result:
            if not sections:
                raise ValueError(f"Swimming result before heading: {line}")
            sections[key][1].append(result.groups())
        elif re.match(r"\d+(?::\d{2})?\.\d{2}\s", line):
            raise ValueError(f"Unparsed swimming result: {line}")
    for (course, sex, distance, stroke, start, end), (page, results) in sections.items():
        if not results:
            continue
        times = {result[0] for result in results}
        if len(times) != 1:
            raise ValueError(f"Different times in one current record section: {results}")
        pool, file_id, code = SWIM[course]
        gender = "男子" if sex == "Men" else "女子"
        event = f"{distance} 米{STROKES[stroke]}"
        group = f"{start}–{end} 岁"
        holders = []
        for _, country, name, date in results:
            day = datetime.strptime(date, "%d %b %Y").date().isoformat()
            holders.append(f"{name}（{country}，{day}）")
        time = results[0][0]
        performance = f"{time.replace(':', ' 分 ')} 秒"
        yield {
            "id": f"official-swim-{course}-{sex}-{start}-{distance}-{stroke}",
            "title": f"{gender} {group} {event}世界纪录 · {pool}",
            "category": "人体运动 · 游泳",
            "tags": f"人体表现，游泳，大师组，{pool}，{gender}，{group}，{stroke}",
            "body": f"成绩 {performance}。纪录保持者为{'、'.join(holders)}。"
                    f"适用组别为{gender} {group}，比赛使用{pool}。"
                    "\n世界泳联个人大师组纪录表，2026-11-02 快照。",
            "source": f"世界泳联（World Aquatics），PDF 第 {page} 页。\n"
                      f"https://resources.fina.org/fina/document/2026/11/03/{file_id}/"
                      f"CurrentWorldRecords-Individual-{code}-1-.pdf#page={page}",
        }


def wma_records(path, table):
    indoor = table.startswith("i")
    surface = "室内" if indoor else "室外"
    sex = "M" if table.endswith("m") else "W"
    gender = "男子" if sex == "M" else "女子"
    extracted = list(lines(path))
    revision = next(re.split(r"\s{2,}Page ", text)[0] for _, text in extracted
                    if re.search(r"\s{2,}Page 1 of \d+$", text))
    event = None
    records = defaultdict(list)
    for page, line in extracted:
        if line.startswith("WMA ") or re.search(r"\s{2,}Page \d+ of \d+$", line):
            continue
        result = WMA_RESULT.fullmatch(line)
        if not result:
            if not re.match(r"[WM]\s*\d", line):
                distance = re.fullmatch(r"(\d+)\s*m(?:\s+Wind)?", line)
                if distance and int(distance[1]) in WMA_DISTANCES:
                    event = (f"{distance[1]} 米跑", "秒", f"{distance[1]}m")
                elif line in ("1 mile", "1mile", "One Mile"):
                    event = ("一英里跑", "秒", "mile")
                elif line in WMA_FIELDS:
                    event = (WMA_FIELDS[line], "米", line)
                elif line in ("Pentathlon", "Heptathlon", "Decathlon"):
                    event = ({"Pentathlon": "五项全能", "Heptathlon": "七项全能",
                              "Decathlon": "十项全能"}[line], "分", line)
                else:
                    event = None
            continue
        if event is None:
            continue
        actual_sex, start, mark, wind, athlete, country, age, day, venue = result.groups()
        start, age = int(start), int(age)
        if actual_sex != sex or not start <= age <= start + 4:
            continue
        suffix = f"，风速 {wind} 米/秒" if wind else ""
        holder = f"{athlete}（{country}，{age} 岁）在 {venue} 创下，日期原表记为 {day}{suffix}。"
        records[(start, event)].append((page, mark, holder))

    for (start, event), results in records.items():
        # A single title may show several co-holders; ambiguous marks are excluded.
        if len({mark for _, mark, _ in results}) != 1:
            continue
        page, mark, _ = results[0]
        label, unit, event_code = event
        mark_display = mark.replace(":", " 分 ") if unit == "秒" else mark
        group = f"{start}–{start + 4} 岁"
        yield {
            "id": f"official-wma-{table}-{start}-{event_code.replace(' ', '-').lower()}",
            "title": f"{gender} {group} {label}世界纪录 · {surface}",
            "category": "人体运动 · 田径",
            "tags": f"人体表现，田径，大师组，{surface}，{gender}，{group}，{label}",
            "body": (
                f"成绩 {mark_display} {unit}。"
                + "".join(dict.fromkeys(holder for _, _, holder in results))
                + f"\n世界大师田径协会{surface}纪录表，{revision} 版。"
            ),
            "source": f"世界大师田径协会（WMA），PDF 第 {page} 页。\n"
                      f"https://world-masters-athletics.org/wp-content/uploads/2025/12/"
                      f"{WMA_FILES[table]}-2026.pdf#page={page}",
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input_dir", type=Path)
    parser.add_argument("--wma", nargs="+", choices=WMA_FILES, required=True)
    args = parser.parse_args()
    app = Path(__file__).resolve().parents[1]
    curated = json.loads((app / "scripts/official_records_curated.json").read_bytes())
    records = curated + list(swim_records(args.input_dir / "swim-l.pdf", "LCM"))
    records += list(swim_records(args.input_dir / "swim-s.pdf", "SCM"))
    for table in args.wma:
        records += list(wma_records(args.input_dir / f"wma-{table}.pdf", table))
    counts = Counter(record["category"] for record in records)
    if len(records) < 1000 or any(len({row[key] for row in records}) != len(records)
                                  for key in ("id", "title")):
        raise ValueError(f"Insufficient or duplicate official records: {len(records)}, {counts}")
    output = app / "assets/world_records.json"
    output.write_text(json.dumps(records, ensure_ascii=False, separators=(",", ":")) + "\n",
                      encoding="utf-8")
    print(len(records), counts)


if __name__ == "__main__":
    main()
