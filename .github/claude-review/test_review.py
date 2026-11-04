"""Run with: python3 -m unittest discover -s .github/claude-review"""
import unittest

import review

DIFF = """diff --git a/App/Reader/Foo.swift b/App/Reader/Foo.swift
index 1111111..2222222 100644
--- a/App/Reader/Foo.swift
+++ b/App/Reader/Foo.swift
@@ -10,4 +10,4 @@ struct Foo {
     let a = 1
-    let b = 2
+    let b = 3
+    let c = 4
--- this line was removed and starts with dashes
     let d = 5
@@ -40 +41,2 @@
-old
+new
+newer
diff --git a/gone.txt b/gone.txt
deleted file mode 100644
--- a/gone.txt
+++ /dev/null
@@ -1,2 +0,0 @@
-x
-y
diff --git a/logo.png b/logo.png
new file mode 100644
Binary files /dev/null and b/logo.png differ
"""


def finding(**overrides):
    base = {"path": "App/Reader/Foo.swift", "line": 12, "kind": "potential_issue", "severity": "major",
            "title": "Wrong value", "body": "`b` should stay 2.", "agent_prompt": "Set b back to 2."}
    return {**base, **overrides}


class DiffTests(unittest.TestCase):
    def setUp(self):
        self.files = review.commentable_lines(DIFF)

    def test_head_lines_per_hunk(self):
        self.assertEqual(self.files["App/Reader/Foo.swift"], [{10, 11, 12, 13}, {41, 42}])

    def test_deleted_and_binary_files_take_no_comments(self):
        self.assertNotIn("gone.txt", self.files)
        self.assertNotIn("logo.png", self.files)

    def test_anchor_must_sit_in_one_hunk(self):
        self.assertTrue(review.anchored(self.files, finding(line=12)))
        self.assertTrue(review.anchored(self.files, finding(start_line=10, line=13)))
        self.assertFalse(review.anchored(self.files, finding(start_line=12, line=41)))
        self.assertFalse(review.anchored(self.files, finding(line=30)))
        self.assertFalse(review.anchored(self.files, finding(path="Other.swift")))


class TextTests(unittest.TestCase):
    def test_defang_wraps_bare_mentions_only(self):
        text = "Mark it @MainActor, ask @someone, mail a@b.com, keep `@State` and\n```swift\n@Observable class A {}\n```"
        out = review.defang(text)
        self.assertIn("`@MainActor`", out)
        self.assertIn("`@someone`", out)
        self.assertIn("a@b.com", out)
        self.assertIn("`@State`", out)
        self.assertNotIn("``@State``", out)
        self.assertIn("\n@Observable class A {}\n", out)

    def test_defang_disables_html_comments(self):
        self.assertNotIn("<!--", review.defang(f"x {review.BLOCKING}"))

    def test_fence_outgrows_backticks_inside(self):
        self.assertTrue(review.fence("a ``` b", "swift").startswith("````swift\n"))
        self.assertTrue(review.fence("plain").startswith("```\n"))

    def test_cell_escapes_pipes_and_newlines(self):
        self.assertEqual(review.cell("a | b\nc"), "a \\| b c")


class RenderTests(unittest.TestCase):
    SHA = "a" * 40

    def test_inline_comment_layout(self):
        body = review.render_inline(finding(start_line=12, line=13, suggestion="    let b = 2\n    let c = 4"), self.SHA)
        self.assertTrue(body.startswith("_⚠️ Potential issue_ | _🟠 Major_"))
        self.assertIn("```suggestion\n    let b = 2\n    let c = 4\n```", body)
        self.assertIn("lines 12-13 as of `aaaaaaa`", body)
        self.assertIn("🤖 Prompt for AI agents", body)
        self.assertTrue(body.endswith(review.BLOCKING))

    def test_only_major_issues_block(self):
        self.assertTrue(review.blocking(finding(severity="critical")))
        self.assertFalse(review.blocking(finding(severity="minor")))
        self.assertFalse(review.blocking(finding(kind="refactor_suggestion", severity="major")))
        self.assertNotIn(review.BLOCKING, review.render_inline(finding(severity="minor"), self.SHA))

    def test_review_body_always_names_the_commit(self):
        huge = [finding(kind="nitpick", severity="trivial", body="x" * 5000, line=n) for n in range(1, 30)]
        body = review.render_review(self.SHA, [], [], huge, "", ["- Mode: full"])
        self.assertLessEqual(len(body), 60000)
        self.assertTrue(body.endswith(f"Reviewed `{self.SHA}`"))
        self.assertIn("🧹 Nitpick comments (29)", body)

    def test_only_a_review_without_threadless_blockers_allows_an_incremental_next(self):
        minor_outside = review.render_review(self.SHA, [], [finding(severity="minor")], [], "", [])
        major_outside = review.render_review(self.SHA, [], [finding()], [], "", [])
        self.assertIn(review.THREADED, minor_outside)
        self.assertNotIn(review.THREADED, major_outside)
        self.assertTrue(major_outside.endswith(f"Reviewed `{self.SHA}`"))

    def test_walkthrough(self):
        out = review.render_walkthrough({
            "summary": [{"category": "Bug fix", "text": "Pages no longer flicker."}],
            "walkthrough": "Fixes @MainActor isolation.",
            "changes": [{"cohort": "Reader", "files": ["App/Reader/Foo.swift"], "summary": "Keeps b | c"}],
            "sequence_diagram": "sequenceDiagram\n  A->>B: hi",
            "effort": {"score": 9, "minutes": 0},
            "related_prs": [{"number": 12, "reason": "Same view"}, {"number": "x", "reason": "bad"}],
            "checks": [{"name": "Tests", "status": "warn", "note": "None added"}],
        })
        self.assertIn("- **Bug fix**\n  - Pages no longer flicker.", out)
        self.assertIn("Fixes `@MainActor` isolation.", out)
        self.assertIn("| **Reader**<br>`App/Reader/Foo.swift` | Keeps b \\| c |", out)
        self.assertIn("```mermaid\nsequenceDiagram", out)
        self.assertIn("🎯 5 (Critical) | ⏱️ ~1 minutes", out)
        self.assertIn("- #12: Same view", out)
        self.assertNotIn("bad", out)
        self.assertIn("| Tests | ⚠️ Warning | None added |", out)


class GateTests(unittest.TestCase):
    def test_review_commands_match_the_workflow_prefixes(self):
        for body in ("@claude review", "@Claude Review please", "@claude full review"):
            self.assertTrue(body.lower().startswith(review.REVIEW_COMMANDS), body)
        self.assertFalse("ok @claude review".lower().startswith(review.REVIEW_COMMANDS))

    def test_commands_and_mentions(self):
        self.assertEqual(review.COMMAND.fullmatch(" @claude Resolve \n").group(1), "Resolve")
        self.assertIsNone(review.COMMAND.fullmatch("@claude resolve this please"))
        self.assertTrue(review.MENTIONED.search("hey @claude, why?"))
        self.assertFalse(review.MENTIONED.search("see @claude-bot or me@claude"))

    def test_is_bot_needs_the_exact_login_and_a_bot_account(self):
        self.assertTrue(review.is_bot({"login": "clover-reviewer[bot]", "type": "Bot"}))
        self.assertTrue(review.is_bot({"login": "github-actions", "__typename": "Bot"}))
        self.assertFalse(review.is_bot({"login": "clover-reviewer", "type": "User"}))
        self.assertFalse(review.is_bot({"login": "clover-reviewer2[bot]", "type": "Bot"}))
        self.assertFalse(review.is_bot(None))


if __name__ == "__main__":
    unittest.main()
