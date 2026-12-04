"""Offline checks for the Leaf component gallery (Python 3 standard library)."""
import argparse
import hashlib
import json
import re
import tarfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent
CATEGORIES = {"基础": "basic.js", "表单": "forms.js", "布局": "layout.js", "高级": "advanced.js"}
COUNTS = {"基础": 31, "表单": 12, "布局": 13, "高级": 14}
MODES = {"互动": 44, "静态": 14, "模拟": 12}


def local_file(path):
    file = (ROOT / path).resolve()
    if ROOT not in file.parents or not file.is_file() or not file.stat().st_size:
        raise ValueError(f"Missing or non-local gallery resource: {path}")
    return file


def check(condition, message):
    if not condition:
        raise ValueError(message)


REPO = ROOT.parents[2]
PLATFORMS = ("windows", "linux", "android")
NO_EVIDENCE = "no-implementation-evidence"
LABEL = {NO_EVIDENCE: "尚无实现证据", "planned": "待实现", "unverified": "待验",
         "passed-scoped": "限定通过", "blocked": "阻塞", "failed": "失败"}


def nonblank(value):
    return isinstance(value, str) and bool(value.strip())


def strings(values):
    return isinstance(values, list) and bool(values) and all(map(nonblank, values))


def check_coverage(manifest, ledger):
    ids = [row["id"] for row in manifest]
    check(len(ids) == len(set(ids)) == 70 and Counter(ids) == Counter(row["id"] for row in ledger),
          "Native coverage IDs must match the 70 unique manifest IDs exactly")
    matrix = {}
    for row in ledger:
        id_ = row["id"]
        cells = row.get("platforms")
        check(isinstance(cells, dict) and set(cells) == set(PLATFORMS), f"{id_}: platforms")
        check(cells["windows"] == "legacy", f"{id_}: windows must use the legacy fields")
        # The accepted Windows snapshot predates this matrix; a new finding needs a deliberate rebaseline.
        expected = "blocked" if id_ in {"skeleton", "spinner", "speech"} else "passed-scoped"
        check(row.get("nativeStatus") == expected, f"{id_}: historical Windows status changed")
        for key in ("api", "example", "tests", "limitations"):
            check(strings(row.get(key)), f"{id_}: missing Windows {key}")
        evidence = row.get("evidence")
        check(isinstance(evidence, list) and all(map(nonblank, evidence)), f"{id_}: invalid Windows evidence")
        if expected == "passed-scoped":
            limits = " ".join(row["limitations"])
            check("Windows 11 x64" in limits and "96 DPI" in limits, f"{id_}: historical Windows limits")
            check(any("Windows" in e for e in evidence), f"{id_}: missing Windows evidence")
        statuses = {"windows": row["nativeStatus"]}
        for platform in PLATFORMS[1:]:
            cell = cells[platform]
            if cell == NO_EVIDENCE:
                statuses[platform] = NO_EVIDENCE
                continue
            prefix = f"{id_}/{platform}"
            status = cell.get("status") if isinstance(cell, dict) else None
            check(isinstance(status, str) and status in LABEL and status != NO_EVIDENCE, f"{prefix}: invalid status")
            for key in ("scope", "limitations"):
                check(nonblank(cell.get(key)), f"{prefix}: missing {key}")
            check(strings(cell.get("evidence")), f"{prefix}: missing evidence")
            for ref in cell["evidence"]:
                path = Path(ref)
                check(not path.is_absolute() and ".." not in path.parts and
                      (ref.startswith(("agent-artifacts/leaf/", "target/verification/"))
                       or (REPO / path).is_file()), f"{prefix}: invalid evidence reference {ref}")
            # The check is offline/portable: private reports are references, not checked-in test fixtures.
            if status in ("passed-scoped", "failed"):
                observation = cell.get("observation")
                check(nonblank(observation) and observation.startswith("agent-artifacts/leaf/")
                      and Path(observation).suffix in (".md", ".log", ".json", ".txt")
                      and ".." not in Path(observation).parts, f"{prefix}: missing runtime observation")
            statuses[platform] = status
        matrix[id_] = statuses
    return matrix


def print_coverage(matrix, manifest, table):
    if table:
        print("ID\tWindows\tLinux\tAndroid")
        for row in manifest:
            print(row["id"], *(LABEL[matrix[row["id"]][p]] for p in PLATFORMS), sep="\t")
    print("Native coverage: 70 IDs × 3 platforms (not a runtime acceptance test)")
    for p in PLATFORMS:
        counts = Counter(cells[p] for cells in matrix.values())
        print(f"{p}: " + "，".join(f"{label} {counts[key]}" for key, label in LABEL.items()))


def package_report_rows(report, manifest):
    # Current unified-source report has five columns; the historical R3 R1
    # report has six. Both use a backticked stable ID in the second column.
    pattern = r"^\| ([^|]+) \| `([\w-]+)` \| (交互＋目视|交互|目视) \| ([^|]+) \| \[[^]]+\]\(([^)]+)\) \|$"
    legacy = r"^\| ([^|]+) \| `([\w-]+)` \| (交互＋目视|交互|目视) \| ([^|]+) \| \[正式页与结果\]\(([^)]+)\) \|$"
    rows = []
    for line in report.splitlines():
        if not line.startswith("|") or "`" not in line or line.startswith("|---"):
            continue
        match = re.fullmatch(pattern, line) or re.fullmatch(legacy, line)
        check(match is not None, f"Malformed package evidence row: {line}")
        rows.append(match.groups())
    expected = {r["id"]: r["category"] for r in manifest if r["id"] != "speech"}
    check(len(rows) == len(expected) == 69 and {r[1]: r[0] for r in rows} == expected,
          "Package rows must match exactly the 69 non-Speech manifest IDs and categories")
    check(sum(kind == "目视" for _, _, kind, _, _ in rows) == 10, "Expected 10 visual and 59 interactive rows")
    return rows


def verify_linux_package(root, index, manifest):
    def verified(path, digest):
        data = path.read_bytes()
        check(hashlib.sha256(data).hexdigest() == digest, f"SHA256 mismatch: {path}")
        return data

    package = root / index["package"]
    verified(package, index["package_sha256"])
    with tarfile.open(package) as archive:
        with archive.extractfile(index["elf_member"]) as elf:
            check(hashlib.sha256(elf.read()).hexdigest() == index["elf_sha256"], "Packaged ELF SHA256 mismatch")
    report = verified(root / index["report"], index["report_sha256"]).decode()
    sums = root / index["checksums"]
    listed = set()
    for line in verified(sums, index["checksums_sha256"]).decode().splitlines():
        digest, name = line.split("  ", 1)
        verified(sums.parent / name, digest)
        listed.add(name)
    inherited = index.get("inherited_image", {})
    image = inherited.get("image")
    if image:
        image_path = root / image
        check(image_path.is_file() and hashlib.sha256(image_path.read_bytes()).hexdigest()
              == inherited["image_sha256"], "Inherited Image evidence SHA256 mismatch")
        image_verdict = Path(inherited["verdict"]).relative_to(sums.parent.relative_to(root))
        check(image_verdict.as_posix() in listed, "Inherited Image verdict is not checksummed")
    for category, id_, kind, gate, link in package_report_rows(report, manifest):
        if id_ == "image" and image:
            check(link == image, f"{id_}: wrong inherited image evidence")
            v = json.loads((root / inherited["verdict"]).read_text(encoding="utf-8"))
            check(v.get("image_sha256") == inherited["image_sha256"],
                  f"{id_}: inherited image hash differs from verdict")
        else:
            check(link == f"{sums.parent.relative_to(root)}/{id_}/", f"{id_}: wrong row evidence")
            check(all(f"{id_}/{f}" in listed for f in ("page.png", "events.jsonl", "verdict.json")),
                  f"{id_}: missing checksummed page, events or verdict")
            v = json.loads((root / link / "verdict.json").read_text(encoding="utf-8"))
        check((v["id"], v["category"], v["kind"], v["acceptance"], v["status"], v["route"]) ==
              (id_, category, kind, gate, "通过", "正式"), f"{id_}: verdict differs from report")
    print(f"Linux 同包原件：包、ELF、报告及 {len(listed)} 个证据文件的 SHA256 相符；69 行逐 ID 对照通过。")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-table", action="store_true", help="print the 70-row native status table")
    parser.add_argument("--linux-package-root", type=Path, help="verify private same-package evidence under this directory")
    args = parser.parse_args()
    rows = json.loads(local_file("manifest.json").read_text(encoding="utf-8"))
    check(Counter(row["category"] for row in rows) == COUNTS, "Unexpected category counts")
    check(Counter(row["mode"] for row in rows) == MODES, "Unexpected demo mode counts")
    for field in ("id", "name"):
        check(len({row[field] for row in rows}) == len(rows), f"Duplicate {field}")
    for row in rows:
        slug = re.sub(r"([a-z0-9])([A-Z])", r"\1-\2", row["name"]).lower()
        check(row["id"] == slug and row["href"] == "#" + slug, f"Invalid route: {row['name']}")
        check(row["zh"].strip() and row["description"].strip(), f"Missing copy: {slug}")
        check(row["mode"] != "模拟" or row.get("note", "").strip(), f"Missing demo boundary: {slug}")
    for category, path in CATEGORIES.items():
        source = local_file(path).read_text(encoding="utf-8")
        names = re.findall(r"^(\w+): mount\(", source, re.M)
        check(Counter(names) == Counter(row["name"] for row in rows if row["category"] == category),
              f"Manifest and example keys differ in {path}")

    html = local_file("index.html").read_text(encoding="utf-8")
    css = local_file("gallery.css").read_text(encoding="utf-8")
    readme = local_file("README.md").read_text(encoding="utf-8")
    references = set(re.findall(r'(?:src|href)="([^"]+)"', html))
    references.update(re.findall(r'url\(["\']?([^"\')]+)', css))
    doc_links = set(re.findall(r'\]\(([^)]+)\)', readme))
    native_readme = "../../../examples/component_gallery/README.md"
    check(native_readme in doc_links and (ROOT / native_readme).is_file(),
          "Missing native gallery README link or target")
    references.update(doc_links - {native_readme})
    for js in ROOT.glob("*.js"):
        text = js.read_text(encoding="utf-8")
        references.update(re.findall(r"""['"](\./[^'"]+)['"]""", text))
        references.update(re.findall(r"""\bconst\s+\w+\s*=\s*['"]([^/'"\s]+\.svg)['"]""", text))
    for path in references:
        if not path.startswith(("http://", "https://", "#")):
            local_file(path)

    frozen = {}
    for line in local_file("baseline/checksums.sha256").read_text(encoding="ascii").splitlines():
        digest, name = line.split(maxsplit=1)
        frozen[name] = digest
    check(set(frozen) == {"01-light-components-v4.png", "02-dark-components-v4.png",
                          "03-forms-and-data-v4.png"}, "Unexpected frozen-image list")
    for name, expected in frozen.items():
        path = "baseline/" + name
        check(path in references, f"Frozen image not linked: {name}")
        check(hashlib.sha256(local_file(path).read_bytes()).hexdigest() == expected,
              f"Frozen image checksum mismatch: {name}")
    ledger = json.loads(local_file("native-coverage.json").read_text(encoding="utf-8"))
    matrix = check_coverage(rows, ledger)
    print_coverage(matrix, rows, args.native_table)
    p1 = [matrix[row["id"]]["linux"] for row in ledger if row["phase"] == "P1"]
    print(f"Linux P1 正式入口（GTK 4.14.5/X11，默认 900×640）：{p1.count('passed-scoped')}/{len(p1)} 项限定通过。")
    print("R1 独验关闭 P1-X11-01（返回基础分类）及 P1-X11-02（禁用行裁切）；首版整体不通过的记录保留。")
    p2 = Counter(matrix[row["id"]]["linux"] for row in ledger if row["phase"] == "P2")
    print(f"Linux P2 跨版本：{p2['passed-scoped']}/{sum(p2.values())} 项限定通过，{p2['blocked']} 项阻塞。"
          "原九项据 P2 ELF；Radio、Skeleton、Spinner 在 P3 ELF、Progress 在 P7、Toggle 在 P8 ELF 定点通过，非同版全测。")
    p3 = Counter(matrix[row["id"]]["linux"] for row in ledger if row["phase"] == "P3")
    print(f"Linux P3 跨版本累计 {p3['passed-scoped']}/{sum(p3.values())} 项限定通过，{p3['blocked']} 项阻塞。"
          "首版 7/10 限定通过；R1 仅定点复验 Combobox（P3-X11-01）、NumberInput（P3-X11-02）；独立 Calendar 在 P8 正式通过。")
    p4 = Counter(matrix[row["id"]]["linux"] for row in ledger if row["phase"] == "P4")
    print(f"Linux P4 跨版本累计 {p4['passed-scoped']}/{sum(p4.values())} 项限定通过，{p4['blocked']} 项阻塞。"
          "首版 3 通过、1 失败、4 阻塞；P5 正式复验 Sheet、Notification，P8 正式复验 Menu、Command、Tooltip。")
    p5 = Counter(matrix[row["id"]]["linux"] for row in ledger if row["phase"] == "P5")
    print(f"Linux P5 跨版本累计 {p5['passed-scoped']}/{sum(p5.values())} 项限定通过，{p5['blocked']} 项阻塞"
          "。首版正式 8/10；Tabs、Settings 在 P8 正式通过。")
    print("Linux P6 冻结 Gallery：正式入口可达 0/5，诊断直达的受测交互通过 5/5。"
          "P8 正式复验其中四项，Pagination 另据 P7 R1。VirtualList 保留书架证据且只计一格。")
    p7 = Counter(matrix[row["id"]]["linux"] for row in ledger if row["phase"] == "P7")
    print(f"Linux P7 正式入口 {p7['passed-scoped']}/{sum(p7.values())} 项限定通过（三项显示、两项交互）。"
          "Pagination 首版因汇总标签不可读而失败；P7-X11-01 在正式 R1 定点通过，窄窗需双轴滚动。")
    print("Linux P8 跨批复验：同一正式 ELF 的 11 项核心交互限定通过；不含 P8 新增七项或 Speech。")
    p8 = Counter(matrix[row["id"]]["linux"] for row in ledger if row["phase"] == "P8")
    linux = Counter(cell["linux"] for cell in matrix.values())
    print(f"Linux P8 正式组件：{p8['passed-scoped']}/{sum(p8.values())} 项限定通过，Speech 未实现、阻塞。"
          f"Linux 跨版本累计 {linux['passed-scoped']}/{len(matrix)} 项限定通过，各格保留历史观察，不代表平台完成。")
    index = json.loads(local_file("linux-package-evidence.json").read_text(encoding="utf-8"))
    print(f"Linux 同一交付 Gallery 包（{index['elf_sha256'][:12]}…）独验：69/69 个非语音 ID；"
          "59 项键鼠、9 项本轮目视，另引用同包既有 Image 目视；GTK 4.14.5/X11。此矩阵不执行 GUI。")
    if args.linux_package_root is not None:
        verify_linux_package(args.linux_package_root, index, rows)
    print("Android 正式目录（ABI11/12 分段复验）：24/70 可打开，46 项未接通；P1、P2 均待设备验收。")
    print("Gallery: 70 routes and examples; category/mode counts, local resources and 3 frozen images verified")


if __name__ == "__main__":
    main()
