"""Offline regression tests for the native ledger; run next to check.py."""
import json
import subprocess
import sys
import unittest

import check


class NativeCoverage(unittest.TestCase):
    def setUp(self):
        self.manifest = json.loads(check.local_file("manifest.json").read_text(encoding="utf-8"))
        self.rows = json.loads(check.local_file("native-coverage.json").read_text(encoding="utf-8"))
        self.by_id = {r["id"]: r for r in self.rows}

    def rejects(self, message):
        with self.assertRaisesRegex(ValueError, message):
            check.check_coverage(self.manifest, self.rows)

    def test_matrix_command(self):
        output = subprocess.check_output([sys.executable, str(check.ROOT / "check.py"), "--native-table"],
                                         text=True)
        self.assertIn("ID\tWindows\tLinux\tAndroid", output)
        lines = [s.split("\t") for s in output.splitlines() if "\t" in s][1:]
        self.assertEqual([r[0] for r in lines], [r["id"] for r in self.manifest])
        self.assertIn(["input", "限定通过", "限定通过", "待验"], lines)
        self.assertIn(["checkbox", "限定通过", "限定通过", "待验"], lines)
        self.assertIn("P1-X11-01", output)
        self.assertIn("P1-X11-02", output)
        self.assertIn("10/10 项限定通过", output)
        self.assertIn("跨版本", output)
        self.assertIn("69/69 个非语音 ID；59 项键鼠、9 项本轮目视", output)
        self.assertIn("P3 跨版本累计 10/10 项限定通过", output)

    def assert_report_retained(self, cell, name):
        self.assertTrue(any(ref.endswith("/" + name) for ref in [cell["observation"], *cell["evidence"]]))

    def test_same_package_report_is_exactly_manifest_minus_speech(self):
        rows = [r for r in self.manifest if r["id"] != "speech"]
        lines = [f"| {r['category']} | `{r['id']}` | {'目视' if i < 10 else '交互'} | 判据 | "
                 f"[正式页与结果](gallery-package-regression-evidence/{r['id']}/) |" for i, r in enumerate(rows)]
        def parse(lines):
            return check.package_report_rows("\n".join(lines), self.manifest)
        self.assertEqual(len(parse(lines)), 69)
        for invalid in (lines[:-1], lines[:-1] + [lines[0]],
                        [lines[0].replace(rows[0]["id"], "speech"), *lines[1:]],
                        [lines[0].replace("目视", "交互＋目视"), *lines[1:]]):
            with self.assertRaises(ValueError):
                parse(invalid)

    def test_linux_p1_observations_preserve_bookshelf_history(self):
        p1 = [r["platforms"]["linux"] for r in self.rows if r["phase"] == "P1"]
        self.assertEqual(len(p1), 10)
        for cell in p1:
            self.assertIsInstance(cell, dict)
            self.assertTrue(cell["observation"].endswith("/gallery-p1-linux-r1-independent.md"))
            self.assertTrue(any(ref.endswith("/gallery-p1-linux-independent.md") for ref in cell["evidence"]))
            self.assertIn("4d243b30831ef3a3e921e7d52cfa36ddc0bb554a2ad7392d94dc0287d81edfcb", cell["scope"])
        self.assertCountEqual([c["status"] for c in p1], ["passed-scoped"] * 10)
        for id_ in ("input", "label"):
            self.assertTrue(any(ref.endswith("/bookshelf-independent.md")
                                for ref in self.by_id[id_]["platforms"]["linux"]["evidence"]))
        self.assert_report_retained(self.by_id["virtual-list"]["platforms"]["linux"], "bookshelf-independent.md")

    def test_linux_p2_public_route_is_not_diagnostic_start(self):
        official = {"alert", "attachment", "badge", "image", "kbd", "tag", "textarea",
                    "description-list", "group-box"}
        now_reachable = {"radio", "skeleton", "spinner", "progress", "toggle"}
        cells = {r["id"]: r["platforms"]["linux"] for r in self.rows if r["phase"] == "P2"}
        self.assertEqual(set(cells), official | now_reachable)
        for id_, cell in cells.items():
            self.assertEqual(cell["status"], "passed-scoped")
            self.assertIn("6cda97cf", cell["scope"])
            if id_ in official:
                self.assertTrue(cell["observation"].endswith("/gallery-p2-linux-independent.md"))
            else:
                if id_ == "progress":
                    self.assertTrue(any(ref.endswith("/gallery-p3-linux-independent.md") for ref in cell["evidence"]))
                    self.assertTrue(cell["observation"].endswith("/gallery-p7-linux-independent.md"))
                else:
                    self.assert_report_retained(cell, "gallery-p3-linux-independent.md")
                self.assertTrue(any(ref.endswith("/gallery-p2-linux-independent.md") for ref in cell["evidence"]))
                self.assertIn("66b3fbb4", cell["scope"])
                self.assertIn("P2-X11-NAV", cell["limitations"])

    def test_linux_p3_scoped_public_results(self):
        passed = {"select", "date-picker", "time-field", "otp-input", "color-picker", "rating", "slider"}
        retested = {"combobox": "P3-X11-01", "number-input": "P3-X11-02"}
        cells = {r["id"]: r["platforms"]["linux"] for r in self.rows if r["phase"] == "P3"}
        self.assertEqual(set(cells), passed | set(retested) | {"calendar"})
        for id_, cell in cells.items():
            self.assertIsInstance(cell, dict)
            self.assertEqual(cell["status"], "passed-scoped")
            self.assertIn("66b3fbb48b3d84075beb5693d05cd8b0d6f5db5751c00622b60f6c13af47328f", cell["scope"])
            if id_ in retested:
                self.assertTrue(cell["observation"].endswith("/gallery-p3-linux-r1-independent.md"))
                self.assertIn("50f93e36a5eb9e0aaf64f14f87722775939bad659314ff3c551c3d95e9c59304", cell["scope"])
                self.assertTrue(any(ref.endswith("/gallery-p3-linux-independent.md") for ref in cell["evidence"]))
                self.assertIn(retested[id_], cell["limitations"])
            else:
                self.assert_report_retained(cell, "gallery-p3-linux-independent.md")
        self.assertIn("Diff", cells["calendar"]["limitations"])

    def test_linux_p4_public_and_diagnostic_results(self):
        passed = {"dropdown-button", "dialog", "popover"}
        stops = {"menu": "Diff", "command": "Diff", "sheet": "Resizable", "tooltip": "TextView"}
        cells = {r["id"]: r["platforms"]["linux"] for r in self.rows if r["phase"] == "P4"}
        self.assertEqual(set(cells), passed | set(stops) | {"notification"})
        for id_, cell in cells.items():
            with self.subTest(id=id_):
                self.assertIsInstance(cell, dict)
                retested = id_ in {"sheet", "notification", "tooltip"}
                self.assertEqual(cell["status"], "passed-scoped")
                if retested:
                    self.assert_report_retained(cell, "gallery-p5-linux-independent.md")
                    self.assertTrue(any(ref.endswith("/gallery-p4-linux-independent.md") for ref in cell["evidence"]))
                    self.assertIn("101039f8", cell["scope"])
                    self.assertEqual("7efa28d8" in cell["scope"], id_ == "tooltip")
                else:
                    self.assert_report_retained(cell, "gallery-p4-linux-independent.md")
                self.assertIn("ea2b9f57bf83780569fc9164b114196a4408083b6ce1c7a595d670d00814ee81", cell["scope"])
                diagnostic = "44817476a93f3f2d6bd280ae7b6d1d9c84f1df7d8645b5f8c88b84dd71bd7005"
                self.assertEqual(diagnostic in cell["scope"], id_ in stops)
                if id_ in stops:
                    self.assertIn(stops[id_], cell["scope"])
                if id_ == "tooltip":
                    self.assertIn("P4-X11-02", cell["limitations"])
                if id_ == "notification":
                    self.assertIn("P4-X11-01", cell["limitations"])

    def test_linux_p5_public_routes_not_selected_starts(self):
        passed = {"accordion", "collapsible", "stepper", "resizable", "scrollable",
                  "sidebar", "status-bar", "toolbar"}
        blocked = {"tabs", "settings"}
        cells = {r["id"]: r["platforms"]["linux"] for r in self.rows if r["phase"] == "P5"}
        self.assertEqual(set(cells), passed | blocked)
        for id_, cell in cells.items():
            with self.subTest(id=id_):
                self.assertIsInstance(cell, dict)
                self.assertEqual(cell["status"], "passed-scoped")
                self.assert_report_retained(cell, "gallery-p5-linux-independent.md")
                self.assertIn("101039f85e0438d612b93dc3fc7560f2aca19b278858491651d1dad9dd5bd7c6", cell["scope"])
                self.assertEqual("7efa28d8fca56100acb5b3cb12e265d25ec219d94546e859f537d2825408649a"
                                 in cell["scope"], id_ in blocked)
                if id_ in blocked:
                    self.assertIn("Diff", cell["scope"])
        self.assertIn("四项", cells["toolbar"]["scope"])
        self.assertIn("12 项压力夹具", cells["toolbar"]["limitations"])
        self.assertIn("examples/bookshelf/main.nim", cells["scrollable"]["evidence"])

    def test_linux_p6_blocked_gallery_does_not_replace_bookshelf(self):
        cells = {r["id"]: r["platforms"]["linux"] for r in self.rows if r["phase"] == "P6"}
        self.assertEqual(set(cells), {"list", "pagination", "data-table", "tree", "virtual-list"})
        for id_, cell in cells.items():
            with self.subTest(id=id_):
                self.assertIsInstance(cell, dict)
                bookshelf = id_ == "virtual-list"
                self.assertEqual(cell["status"], "passed-scoped")
                report = "gallery-p6-linux-independent.md"
                current = {"virtual-list": "bookshelf-independent.md", "pagination": "gallery-p7-linux-r1-independent.md"}
                self.assert_report_retained(cell, current.get(id_, report))
                self.assertTrue(any(ref.endswith("/" + report) for ref in cell["evidence"] + [cell["observation"]]))
                self.assertIn("0be717d1892ec57edf233dcb474d0e474b2126722056879fd7ab9e5f36337c35", cell["scope"])
                self.assertIn("07ebc9877e6a0271dd499ac786bb605167e5de5dbd98aacd4326a6c47a1d0d88", cell["scope"])
                for stop in (("Message", "Questionnaire") if id_ == "pagination" else ("Diff",)):
                    self.assertIn(stop, cell["scope"])
                if bookshelf:
                    for fact in ("4→2→4", "10,000", "9–11", "record-10000"):
                        self.assertIn(fact, cell["scope"])
                    self.assertIn("滚动位置", cell["limitations"])

    def test_linux_p7_formal_results_and_retests(self):
        display = {"bubble", "marker", "message"}
        interactive = {"message-scroller", "questionnaire"}
        self.assertEqual({r["id"] for r in self.rows if r["phase"] == "P7"}, display | interactive)
        for id_ in display | interactive | {"progress", "pagination"}:
            with self.subTest(id=id_):
                cell = self.by_id[id_]["platforms"]["linux"]
                self.assertIsInstance(cell, dict)
                self.assertEqual(cell["status"], "passed-scoped")
                if id_ == "pagination":
                    self.assertTrue(cell["observation"].endswith("/gallery-p7-linux-r1-independent.md"))
                    self.assertTrue(any(ref.endswith("/gallery-p7-linux-independent.md") for ref in cell["evidence"]))
                    self.assertIn("bc4304e10db069309d119e4a7f819b121ad7be542e81330d833c4975079f4f8e", cell["scope"])
                    self.assertIn("双轴滚动", cell["limitations"])
                else:
                    self.assertTrue(cell["observation"].endswith("/gallery-p7-linux-independent.md"))
                self.assertIn("5cc41591f12ab004ec0f2460838186519242928092410734ccd7ebbb8e88d1b6", cell["scope"])
                if id_ in display:
                    self.assertIn("仅显示", cell["limitations"])
                if id_ == "pagination":
                    self.assertIn("P7-X11-01", cell["limitations"])
                    self.assertIn("13 px", cell["limitations"])
                if id_ == "progress":
                    self.assertIn("tick ID 归零", cell["scope"])

    def test_linux_p8_unlocked_formal_observations(self):
        report = "/gallery-p8-linux-unlocked-independent.md"
        cells = {r["id"]: r["platforms"]["linux"] for r in self.rows
                 if isinstance(r["platforms"]["linux"], dict)
                 and r["platforms"]["linux"].get("observation", "").endswith(report)}
        self.assertEqual(set(cells), {"calendar", "toggle", "tooltip", "command", "menu",
                                      "settings", "tabs", "list", "data-table", "tree", "virtual-list"})
        for cell in cells.values():
            self.assertEqual(cell["status"], "passed-scoped")
            self.assertIn("24d770b77e6aca959c9a77ccaf0e8c7d4350277c410fcc6b657bb201fb7b4c19", cell["scope"])
        tail = cells["virtual-list"]
        for fact in ("593ae7d5", "record-10000", "9992", "339694", "339780", "GtkScrolledWindow"):
            self.assertIn(fact, tail["scope"])
        self.assert_report_retained(tail, "bookshelf-independent.md")
        self.assert_report_retained(tail, "gallery-p6-linux-independent.md")

    def test_linux_p8_new_pages_and_speech_boundary(self):
        cells = {r["id"]: r["platforms"]["linux"] for r in self.rows if r["phase"] == "P8"}
        self.assertEqual(set(cells), {"diff", "text-view", "editor", "carousel", "chart", "dock", "grid-layout", "speech"})
        for id_, cell in cells.items():
            with self.subTest(id=id_):
                self.assertIsInstance(cell, dict)
                self.assertEqual(cell["status"], "blocked" if id_ == "speech" else "passed-scoped")
                self.assertTrue(cell["observation"].endswith("/gallery-p8-linux-independent.md"))
                self.assertIn("24d770b77e6aca959c9a77ccaf0e8c7d4350277c410fcc6b657bb201fb7b4c19", cell["scope"])
        self.assertIn("滚动", cells["chart"]["limitations"])
        self.assertIn("夹具", cells["dock"]["limitations"])
        self.assertIn("OTP", cells["speech"]["scope"])
        self.assertIn("backend does not support Desktop SAPI Speech", cells["speech"]["scope"])
        self.assertIn("tests/linux/test_gtk_reading.nim", cells["text-view"]["evidence"])

    def test_android_p1_and_notes_editor_need_device_evidence(self):
        for row in self.rows:
            if row["phase"] == "P1" or row["id"] == "textarea":
                cell = row["platforms"]["android"]
                self.assertIsInstance(cell, dict)
                self.assertEqual(cell["status"], "unverified")
                self.assertTrue(any(ref.endswith("/android-gallery-ime-independent.md") for ref in cell["evidence"]))
                self.assertIn("待设备验收", cell["limitations"])

    def test_android_catalog_evidence_is_not_device_acceptance(self):
        sampled = {"textarea", "radio", "toggle", "attachment", "alert", "group-box",
                   "progress", "skeleton", "spinner"}
        reached = 0
        for row in self.rows:
            cell = row["platforms"]["android"]
            refs = cell["evidence"] if isinstance(cell, dict) else []
            has_report = any(ref.endswith("/android-catalog-p2/independent.md") for ref in refs)
            self.assertEqual(has_report, row["phase"] in {"P1", "P2"}, row["id"])
            if has_report:
                reached += 1
                self.assertEqual(cell["status"], "unverified")
                self.assertIn("页内返回", cell["scope"])
                self.assertEqual("Back begin/confirm" in cell["scope"], row["id"] in sampled)
                self.assertIn("待设备验收", cell["limitations"])
        self.assertEqual(reached, 24)

    def test_duplicate_or_missing_id(self):
        self.rows[-1] = self.rows[0]
        self.rejects("ID")

    def test_missing_row(self):
        self.rows.pop()
        self.rejects("ID")

    def test_missing_platform(self):
        del self.rows[0]["platforms"]["android"]
        self.rejects("platforms")

    def test_no_parallel_windows_status(self):
        self.rows[0]["platforms"]["windows"] = {"status": "blocked"}
        self.rejects("windows")

    def test_windows_status_swap_with_same_counts(self):
        self.by_id["skeleton"]["nativeStatus"] = "passed-scoped"
        self.by_id["input"]["nativeStatus"] = "blocked"
        self.rejects("historical")

    def test_windows_pass_without_evidence(self):
        self.by_id["input"]["evidence"] = [" "]
        self.rejects("evidence")

    def test_non_windows_pass_requires_observation(self):
        item = self.by_id["input"]["platforms"]["linux"]
        del item["observation"]
        self.rejects("observation")

    def test_source_is_not_an_observation(self):
        self.by_id["input"]["platforms"]["linux"]["observation"] = "examples/bookshelf/main.nim"
        self.rejects("observation")

    def test_pass_requires_limits(self):
        self.by_id["input"]["platforms"]["linux"]["limitations"] = ""
        self.rejects("limitations")

    def test_missing_source_reference(self):
        self.by_id["input"]["platforms"]["linux"]["evidence"] = ["missing/source.nim"]
        self.rejects("reference")

    def test_wrong_id_with_same_row_count(self):
        self.rows[0]["id"] = "not-in-manifest"
        self.rejects("ID")

    def test_empty_platform_record(self):
        self.rows[0]["platforms"]["android"] = {}
        self.rejects("status")


if __name__ == "__main__":
    unittest.main()
