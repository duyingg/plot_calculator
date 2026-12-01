"""Generate the offline human and animal records catalog from pinned inputs."""

import argparse
import csv
import io
import json
import re
import zipfile
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict
from decimal import Decimal
from pathlib import Path

AVONET = "Tobias 等，AVONET（2022），eBird 物种均值表，CC BY 4.0。\nhttps://doi.org/10.1111/ele.13898"
AMNIOTE = "Myhrvold 等，羊膜动物生活史数据库（2015）。\nhttps://esapubs.org/archive/ecol/E096/269/"
AMPHIBIO = "Oliveira 等，AmphiBIO v1（2017），CC BY 4.0。\nhttps://doi.org/10.6084/m9.figshare.4644424"

# field, name, unit, label for maximum, label for minimum (if useful)
BIRD_TRAITS = [
    ("Mass", "体重", "克", "最重", "最轻"),
    ("Beak.Length_Culmen", "喙峰长", "毫米", "最长", "最短"),
    ("Wing.Length", "翼弦长", "毫米", "最长", "最短"),
    ("Tail.Length", "尾长", "毫米", "最长", "最短"),
    ("Tarsus.Length", "跗跖长", "毫米", "最长", "最短"),
    ("Beak.Depth", "喙深", "毫米", "最大", "最小"),
    ("Beak.Width", "喙宽", "毫米", "最大", "最小"),
]
AMNIOTE_TRAITS = [
    ("adult_body_mass_g", "成年体重", "克", "最重", "最轻"),
    ("maximum_longevity_y", "已报告的最长寿命", "年", "最高", None),
    ("birth_or_hatching_weight_g", "出生或孵化体重", "克", "最重", "最轻"),
    ("litter_or_clutch_size_n", "每胎或每窝数量", "个", "最多", "最少"),
    ("female_maturity_d", "雌性性成熟年龄", "天", "最晚", "最早"),
    ("gestation_d", "妊娠期", "天", "最长", "最短"),
    ("weaning_d", "断奶年龄", "天", "最晚", "最早"),
    ("adult_svl_cm", "成体吻肛长", "厘米", "最长", "最短"),
    ("egg_mass_g", "卵重", "克", "最重", "最轻"),
    ("incubation_d", "孵化期", "天", "最长", "最短"),
]
AMPHIBIAN_TRAITS = [
    ("Body_size_mm", "体长", "毫米", "最长", "最短"),
    ("Body_mass_g", "体重", "克", "最重", "最轻"),
    ("Longevity_max_y", "已报告的最长寿命", "年", "最高", None),
    ("Litter_size_max_n", "已报告的单窝最大数量", "个", "最多", None),
    ("Offspring_size_max_mm", "已报告的最大后代体长", "毫米", "最长", None),
]


def csv_rows(path):
    with path.open(encoding="utf-8-sig", newline="") as handle:
        return list(csv.DictReader(handle))


def ioc_names(path):
    namespace = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
    with zipfile.ZipFile(path) as workbook:
        strings = [
            "".join(node.text or "" for node in item.iter(namespace + "t"))
            for item in ET.fromstring(workbook.read("xl/sharedStrings.xml"))
        ]
        with workbook.open("xl/worksheets/sheet1.xml") as sheet:
            for _, row in ET.iterparse(sheet, events=("end",)):
                if row.tag != namespace + "row":
                    continue
                names = {}
                for cell in row:
                    column = cell.attrib["r"].rstrip("0123456789")
                    if column in ("D", "G") and cell.attrib.get("t") == "s":
                        names[column] = strings[int(cell.findtext(namespace + "v"))].strip()
                if row.attrib["r"] == "1":
                    if names != {"D": "IOC_15.2", "G": "Chinese"}:
                        raise ValueError("Unexpected IOC name columns")
                elif set(names) == {"D", "G"}:
                    yield names["D"], names["G"]
                row.clear()


def trait_value(row, field):
    raw = row[field]
    if raw in ("NA", "", "-999"):
        return None
    value = Decimal(raw)
    return value if value.is_finite() and value > 0 else None


def entries(rows, traits, source, prefix, category, labels, families, min_coverage):
    grouped = defaultdict(dict)
    for family, scientific, common, row in rows:
        if scientific == "Homo sapiens" or not re.fullmatch(r"[A-Za-z]+idae", family):
            continue
        if scientific in grouped[family]:
            raise ValueError(f"Repeated species: {family} / {scientific}")
        grouped[family][scientific] = (common, row)
    for family, species in sorted(grouped.items()):
        scope = families.get(family, f"{family} 科")
        for field, trait, unit, high, low in traits:
            values = {}
            for name, (_, row) in species.items():
                value = trait_value(row, field)
                if value is not None:
                    values[name] = value
            coverage = len(values)
            if coverage < 5 or coverage < min_coverage * len(species):
                continue
            bottom, top = min(values.values()), max(values.values())
            if bottom == top:
                continue
            for side, adjective, extreme in (("max", high, top), ("min", low, bottom)):
                if adjective is None:
                    continue
                winners = sorted(name for name, value in values.items() if value == extreme)
                if len(winners) > 2:
                    continue
                common = [labels.get(name) or species[name][0] for name in winners]
                display = [f"{label}（{name}）" if label else name for label, name in zip(common, winners)]
                tie = "并列" if len(winners) > 1 else ""
                reading = f"{extreme.normalize():,f}"
                yield {
                    "id": f"{prefix}-{family}-{field}-{side}",
                    "title": f"{scope}中{trait}{adjective}：{'、'.join(label or name for label, name in zip(common, winners))}",
                    "category": category,
                    "tags": f"{category}，{trait}，{scope}，{family}，{'，'.join(winners)}",
                    "body": (
                        f"{'、'.join(display)}为 {reading} {unit}，在本数据集{scope}"
                        f"有可比{trait}数据的 {coverage} 个物种中{tie}{adjective}。"
                        f"本数据集列有该科 {len(species)} 个物种。"
                        "\n按物种统计，分类与测量口径以来源为准。"
                    ),
                    "source": source,
                    "family": family,
                    "trait": field,
                    "direction": side,
                    "value": str(extreme),
                    "species": winners,
                    "coverage": coverage,
                    "listed": len(species),
                }


def avonet_rows(path):
    rows = csv_rows(path)
    if len(rows) != 10661:
        raise ValueError("Expected 10,661 AVONET eBird species")
    for row in rows:
        # Remove modeled or extrapolated values from the comparisons.
        for field, *_ in BIRD_TRAITS:
            if field == "Mass":
                if row["Mass.Source"] not in {"Dunning", "Updated_literature", "Updated_live.sample"}:
                    row[field] = ""
            elif row["Inference"] != "NO" or int(row["Total.individuals"]) == 0:
                row[field] = ""
        yield row["Family2"], row["Species2"], "", row


def amniote_rows(rows, group):
    for row in rows:
        if row["class"] != group or row["subspecies"] != "-999":
            continue
        name = f"{row['genus']} {row['species']}"
        common = row["common_name"].strip()
        yield row["family"], name, "" if common == "-999" else common, row


def amphibian_rows(path):
    with zipfile.ZipFile(path) as archive, archive.open("AmphiBIO_v1.csv") as binary:
        rows = list(csv.DictReader(io.TextIOWrapper(binary, encoding="cp1252")))
    if len(rows) != 6776:
        raise ValueError("Expected 6,776 AmphiBIO species")
    for row in rows:
        yield row["Family"], row["Species"], "", row


def balance_traits(records, limit):
    by_trait = defaultdict(list)
    for record in records:
        by_trait[record["trait"]].append(record)
    for rows in by_trait.values():
        rows.sort(key=lambda record: (-record["coverage"], record["id"]))
    return [rows[index] for index in range(max(map(len, by_trait.values())))
            for rows in by_trait.values() if index < len(rows)][:limit]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("avonet", "amniote", "amphibio", "bird_names"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    app = Path(__file__).resolve().parents[1]
    curated = json.loads((app / "scripts/biology_records_curated.json").read_bytes())
    featured = ["bio-record-wadlow", "bio-record-blue-whale", "bio-record-calment",
                "bio-record-greenland", "bio-record-skin", "bio-record-falcon"]
    priority = {record_id: i for i, record_id in enumerate(featured)}
    curated.sort(key=lambda row: priority.get(row["id"], len(priority)))
    names = json.loads((app / "scripts/biology_taxon_names.json").read_bytes())
    bird_names = dict(ioc_names(args.bird_names))
    amniotes = csv_rows(args.amniote)
    if len(amniotes) != 21322:
        raise ValueError("Expected 21,322 amniote species")
    birds = entries(avonet_rows(args.avonet), BIRD_TRAITS, AVONET, "bio-bird",
                    "鸟类极值", bird_names, names["families"], 0.7)
    mammals = entries(amniote_rows(amniotes, "Mammalia"), AMNIOTE_TRAITS, AMNIOTE,
                      "bio-mammal", "哺乳动物极值", names["species"], names["families"], 0.35)
    reptiles = entries(amniote_rows(amniotes, "Reptilia"), AMNIOTE_TRAITS, AMNIOTE,
                       "bio-reptile", "爬行动物极值", names["species"], names["families"], 0.35)
    amphibians = entries(amphibian_rows(args.amphibio), AMPHIBIAN_TRAITS, AMPHIBIO,
                         "bio-amphibian", "两栖动物极值", names["species"], names["families"], 0.35)
    catalog = curated + balance_traits(birds, 450) + balance_traits(mammals, 450)
    catalog += list(reptiles) + list(amphibians)
    if len(catalog) < 1000 or any(len({row[key] for row in catalog}) != len(catalog)
                                  for key in ("id", "title")):
        duplicates = [key for key, count in Counter(row["title"] for row in catalog).items() if count > 1]
        raise ValueError(f"Insufficient or duplicate catalog records: {len(catalog)}, {duplicates}")
    output = app / "assets/world_records_biology_legacy.json"
    output.write_text(json.dumps(catalog, ensure_ascii=False, separators=(",", ":")) + "\n",
                      encoding="utf-8")
    print(len(catalog), Counter(row["category"] for row in catalog))


if __name__ == "__main__":
    main()
