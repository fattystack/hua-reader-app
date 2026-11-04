#!/usr/bin/env python3
"""The write half of the Claude reviewer, which works the way CodeRabbit does.

Claude only reads the PR and returns JSON. This script turns that JSON into a walkthrough comment kept up to date, one
review with inline comments and committable suggestions (nitpicks and anything outside the diff folded into its body),
and resolves its own threads once they're fixed. It also answers chat comments and runs the `@claude` commands.

Everything Claude wrote is untrusted text. It only ever lands in Markdown bodies, with mentions defused, and paths,
lines and thread ids are checked against GitHub's own data before they're used.

Usage: review.py <command>, inputs in the environment. Commands: context, progress, post, failed (review job);
gate, chat-context, chat-post (chat job).
"""
import html
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO = os.environ.get("GITHUB_REPOSITORY", "")
BOTS = {"clover-reviewer", "github-actions"}
WALKTHROUGH = "<!-- claude-review:walkthrough -->"
STATUS_START, STATUS_END = "<!-- claude-review:status -->", "<!-- /claude-review:status -->"
BLOCKING = "<!-- claude-review:blocking -->"
# Marks a review whose blocking findings all live in threads; only after one may the next review be incremental. A blocker
# in the review body has no thread to carry it forward, so a review that only reads newer commits could forget it and merge.
THREADED = "<!-- claude-review:blockers-threaded -->"
PAUSED_LABEL = "review-paused"
REVIEWED = re.compile(r"Reviewed `([0-9a-f]{40})`")
# The workflows match review commands with GitHub's startsWith, which ignores case; this matches the same comments.
REVIEW_COMMANDS = ("@claude review", "@claude full review")
COMMAND = re.compile(r"\s*@claude\s+(resolve|pause|resume|help)\s*", re.I)
MENTIONED = re.compile(r"(?<![\w@])@claude(?![\w-])", re.I)

KIND = {"potential_issue": "⚠️ Potential issue", "refactor_suggestion": "🛠️ Refactor suggestion", "nitpick": "🧹 Nitpick"}
SEVERITY = {"critical": "🔴 Critical", "major": "🟠 Major", "minor": "🟡 Minor", "trivial": "🔵 Trivial"}
EFFORT = {1: "Trivial", 2: "Simple", 3: "Moderate", 4: "Complex", 5: "Critical"}
CHECK = {"pass": "✅ Passed", "warn": "⚠️ Warning", "fail": "❌ Failed"}
LANG = {".swift": "swift", ".sh": "bash", ".yml": "yaml", ".yaml": "yaml", ".py": "python", ".js": "javascript",
        ".mjs": "javascript", ".ts": "typescript", ".json": "json", ".md": "markdown", ".rs": "rust", ".h": "c"}

COMMANDS_HELP = """<details>
<summary>💬 Chat and commands</summary>

- Ask anything: mention `@claude` in a comment, or reply to one of Claude's review comments.
- `@claude review` reviews the commits pushed since the last review. `@claude full review` reviews the whole PR again.
- `@claude resolve` resolves all of Claude's review threads.
- `@claude pause` and `@claude resume` stop and restart automatic reviews on push (label `review-paused`).
- Label the PR `hold` to keep it open after approval.
- Review rules live in `.github/claude-review/guidelines.md`.

</details>"""


# GitHub

def gh(args, stdin=None):
    result = subprocess.run(["gh", *args], input=stdin, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"gh {' '.join(args[:4])}: {result.stderr.strip()}")
    return result.stdout


def api(path, method="GET", body=None):
    args = ["api", "-X", method, path]
    if body is not None:
        args += ["--input", "-"]
    out = gh(args, json.dumps(body) if body is not None else None)
    return json.loads(out) if out.strip() else None


def api_list(path):
    return [json.loads(line) for line in gh(["api", "--paginate", path, "--jq", ".[]"]).splitlines() if line.strip()]


def graphql(query, **variables):
    args = ["api", "graphql", "-f", f"query={query}"]
    for key, value in variables.items():
        args += ["-F" if isinstance(value, int) else "-f", f"{key}={value}"]
    return json.loads(gh(args))["data"]


def is_bot(user):
    """A REST user or GraphQL author that is this reviewer, by exact login and account type."""
    if not user:
        return False
    kind = user.get("type") or user.get("__typename")
    return kind == "Bot" and user["login"].removesuffix("[bot]") in BOTS


THREADS = """
query($owner: String!, $name: String!, $number: Int!, $after: String) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      reviewThreads(first: 100, after: $after) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id isResolved isOutdated path line
          comments(first: 30) { nodes { databaseId body author { login __typename } } }
        }
      }
    }
  }
}"""


def bot_threads(pr):
    """Review threads this reviewer started, resolved or not."""
    owner, name = REPO.split("/")
    threads, after = [], None
    while True:
        variables = {"owner": owner, "name": name, "number": int(pr)}
        if after:
            variables["after"] = after
        page = graphql(THREADS, **variables)["repository"]["pullRequest"]["reviewThreads"]
        for thread in page["nodes"]:
            comments = thread["comments"]["nodes"]
            if comments and is_bot(comments[0]["author"]):
                threads.append(thread)
        if not page["pageInfo"]["hasNextPage"]:
            return threads
        after = page["pageInfo"]["endCursor"]


def resolve_thread(thread_id):
    try:
        graphql("mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { thread { id } } }", id=thread_id)
        return True
    except RuntimeError as error:
        print(f"::warning::Could not resolve thread {thread_id}: {error}")
        return False


def bot_reviews(pr):
    return [r for r in api_list(f"repos/{REPO}/pulls/{pr}/reviews?per_page=100") if is_bot(r["user"])]


def find_walkthrough(pr):
    for comment in api_list(f"repos/{REPO}/issues/{pr}/comments?per_page=100"):
        if is_bot(comment["user"]) and comment["body"].startswith(WALKTHROUGH):
            return comment
    return None


def upsert_walkthrough(pr, status, content=None):
    old = find_walkthrough(pr)
    if content is None:
        content = old["body"].split(STATUS_END, 1)[-1].strip() if old else ""
        content = content or "_The walkthrough appears here when the first review finishes._"
    body = clip(f"{WALKTHROUGH}\n{STATUS_START}\n{status}\n{STATUS_END}\n\n{content}")
    if old:
        api(f"repos/{REPO}/issues/comments/{old['id']}", "PATCH", {"body": body})
    else:
        api(f"repos/{REPO}/issues/{pr}/comments", "POST", {"body": body})


# Text

def clip(text, limit=60000):
    return text if len(text) <= limit else text[:limit] + "\n\n_(cut: GitHub's comment size limit)_"


def defang(text):
    """Claude's prose with HTML comments disabled and bare @mentions put in code, so nobody gets pinged (Swift's
    `@MainActor` written without backticks would ping a user called MainActor). Fenced and inline code is left alone."""
    out, fenced = [], False
    for line in (text or "").replace("<!--", "&lt;!--").split("\n"):
        if re.match(r"\s*(```|~~~)", line):
            fenced = not fenced
        elif not fenced:
            parts = re.split(r"(`+[^`]*`+)", line)
            parts[::2] = [re.sub(r"(?<![\w`/.@-])@([A-Za-z0-9][\w-]*(?:/[\w.-]+)?)", r"`@\1`", p) for p in parts[::2]]
            line = "".join(parts)
        out.append(line)
    return "\n".join(out).strip()


def oneline(text):
    return " ".join((text or "").split())


def cell(text):
    return defang(oneline(text)).replace("|", "\\|")


def code(text):
    return "`" + oneline(text).replace("`", "'") + "`"


def fence(text, lang=""):
    ticks = "`" * max(3, max((len(run) for run in re.findall(r"`+", text)), default=0) + 1)
    return f"{ticks}{lang}\n{text.rstrip(chr(10))}\n{ticks}"


def details(summary, lines):
    return ["<details>", f"<summary>{summary}</summary>", "", *lines, "", "</details>", ""]


def lines_label(finding):
    start, end = finding.get("start_line"), finding["line"]
    return f"lines {start}-{end}" if start and start != end else f"line {end}"


def short(sha):
    return code(sha[:7])


# Diff

HUNK = re.compile(r"^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def commentable_lines(diff):
    """Maps each file in a unified diff to its hunks, each the set of head-side lines GitHub takes a comment on."""
    files, path, hunk, old_left, new_left, line_no = {}, None, None, 0, 0, 0
    for raw in diff.splitlines():
        tag = raw[:1]
        if (old_left > 0 or new_left > 0) and tag in ("+", "-", " ", "", "\\"):
            if tag == "\\":
                continue
            if tag in ("+", " ", ""):
                hunk.add(line_no)
                line_no += 1
                new_left -= 1
            if tag in ("-", " ", ""):
                old_left -= 1
            continue
        old_left = new_left = 0
        if raw.startswith("diff --git "):
            path = None
        elif raw.startswith("+++ "):
            target = raw[4:].strip().strip('"')
            path = None if target == "/dev/null" else target.removeprefix("b/")
            if path is not None:
                files.setdefault(path, [])
        elif path is not None and (match := HUNK.match(raw)):
            old_left = int(match.group(1) or 1)
            line_no, new_left = int(match.group(2)), int(match.group(3) or 1)
            hunk = set()
            files[path].append(hunk)
    return files


def anchored(files, finding):
    start, end = finding.get("start_line"), finding["line"]
    return any(end in hunk and (not start or start in hunk) for hunk in files.get(finding["path"], []))


def pr_diff(pr, base, sha):
    try:
        return gh(["pr", "diff", str(pr), "-R", REPO, "--color", "never"])
    except RuntimeError:
        # GitHub won't serve a diff past 20,000 lines; the checkout has the history to make the same one.
        return git("-c", "diff.noprefix=false", "diff", "--no-color", "--no-ext-diff", "-U3",
                   "--src-prefix=a/", "--dst-prefix=b/", f"{base}...{sha}")


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout


# Rendering

def blocking(finding):
    return finding["kind"] == "potential_issue" and finding["severity"] in ("critical", "major")


def agent_prompt(finding):
    return fence(f"In `{finding['path']}` around {lines_label(finding)}: {oneline(finding['agent_prompt'])}")


def render_inline(finding, sha):
    out = [f"_{KIND[finding['kind']]}_ | _{SEVERITY[finding['severity']]}_", "",
           f"**{cell(finding['title'])}**", "", defang(finding["body"]), ""]
    if finding.get("suggestion"):
        out += details("📝 Committable suggestion", [
            "> [!IMPORTANT]",
            f"> This replaces {lines_label(finding)} as of {short(sha)}. Check it before committing.",
            "", fence(finding["suggestion"], "suggestion")])
    out += details("🤖 Prompt for AI agents", [agent_prompt(finding)])
    if blocking(finding):
        out.append(BLOCKING)
    return clip("\n".join(out).strip())


def render_folded(findings):
    """Findings grouped by file inside the review body, as CodeRabbit does with nitpicks and out-of-diff comments."""
    by_path = {}
    for finding in findings:
        by_path.setdefault(finding["path"], []).append(finding)
    out = ["<blockquote>", ""]
    for path, items in by_path.items():
        body = []
        for finding in items:
            lines = lines_label(finding).removeprefix("lines ").removeprefix("line ")
            body += [f"`{lines}`: _{SEVERITY[finding['severity']]}_ **{cell(finding['title'])}**", "",
                     defang(finding["body"]), ""]
            if finding.get("suggestion"):
                body += [fence(finding["suggestion"], LANG.get(Path(path).suffix, "")), ""]
            body += details("🤖 Prompt for AI agents", [agent_prompt(finding)])
        out += details(f"{html.escape(path)} ({len(items)})", ["<blockquote>", "", *body, "</blockquote>"])
    return out + ["</blockquote>"]


def render_walkthrough(review):
    out = []
    groups = {}
    for item in review.get("summary") or []:
        groups.setdefault(item["category"], []).append(item["text"])
    if groups:
        out += ["## Summary by Claude", ""]
        for category, texts in groups.items():
            out.append(f"- **{category}**")
            out += [f"  - {cell(text)}" for text in texts]
        out.append("")
    out += ["## Walkthrough", "", defang(review["walkthrough"]), ""]
    if review["changes"]:
        out += ["## Changes", "", "| Cohort / File(s) | Summary |", "| --- | --- |"]
        for change in review["changes"]:
            files = "<br>".join(code(f).replace("|", "\\|") for f in change["files"])
            out.append(f"| **{cell(change['cohort'])}**<br>{files} | {cell(change['summary'])} |")
        out.append("")
    diagram = (review.get("sequence_diagram") or "").replace("`", "'").strip()
    if diagram:
        out += ["## Sequence diagram", "", fence(diagram, "mermaid"), ""]
    score = min(5, max(1, int(review["effort"]["score"])))
    minutes = max(1, int(review["effort"]["minutes"]))
    out += ["## Estimated code review effort", "", f"🎯 {score} ({EFFORT[score]}) | ⏱️ ~{minutes} minutes", ""]
    related = [r for r in review.get("related_prs") or [] if isinstance(r.get("number"), int) and r["number"] > 0]
    if related:
        out += ["## Possibly related PRs", ""] + [f"- #{r['number']}: {cell(r['reason'])}" for r in related] + [""]
    if review["checks"]:
        out += ["## Pre-merge checks", "", "| Check | Status | Note |", "| --- | --- | --- |"]
        out += [f"| {cell(c['name'])} | {CHECK[c['status']]} | {cell(c['note'])} |" for c in review["checks"]]
        out.append("")
    return "\n".join(out + [COMMANDS_HELP])


def render_review(sha, inline, folded_outside, nitpicks, prior, meta):
    out = [f"**Actionable comments posted: {len(inline)}**", ""]
    if prior:
        out += [prior, ""]
    if folded_outside:
        out += details(f"⚠️ Outside diff range comments ({len(folded_outside)})", render_folded(folded_outside))
    if nitpicks:
        out += details(f"🧹 Nitpick comments ({len(nitpicks)})", render_folded(nitpicks))
    out += details("📜 Review details", meta)
    if not any(blocking(f) for f in folded_outside):
        out.append(THREADED)
    out.append(f"Reviewed `{sha}`")
    body = "\n".join(out)
    if len(body) > 60000:
        # The commit line must survive: the merge gate reads it.
        body = clip(body, 59000 - len(sha)) + f"\n\nReviewed `{sha}`"
    return body


# Commands: review job

def env(name):
    value = os.environ.get(name, "")
    if not value:
        sys.exit(f"{name} is not set")
    return value


def output(**values):
    with open(env("GITHUB_OUTPUT"), "a") as out:
        for key, value in values.items():
            out.write(f"{key}={value}\n")


def run_url():
    return f"{os.environ.get('GITHUB_SERVER_URL', 'https://github.com')}/{REPO}/actions/runs/{os.environ.get('GITHUB_RUN_ID', '')}"


def run_linters(changed, base, sha):
    """Runs whichever of CodeRabbit's usual linters the runner has, on the changed files only."""
    sections, ran = [], []

    def run(name, args):
        if not shutil.which(args[0]):
            return
        ran.append(name)
        try:
            result = subprocess.run(args, capture_output=True, text=True, timeout=300)
            text = (result.stdout + result.stderr).strip()
        except (OSError, subprocess.TimeoutExpired) as error:
            text = f"(did not finish: {error})"
        if text:
            sections.append(f"## {name}\n{clip(text, 20000)}")

    def changed_files(*suffixes, under=""):
        return [f"./{f}" for f in changed if f.endswith(suffixes) and f.startswith(under)]

    if files := changed_files(".sh"):
        run("shellcheck", ["shellcheck", "-f", "gcc", "--", *files])
    if files := changed_files(".yml", ".yaml", under=".github/workflows/"):
        run("actionlint", ["actionlint", "-no-color", *files])
    if files := changed_files(".swift"):
        run("swiftlint", ["swiftlint", "lint", "--quiet", *files])
    run("gitleaks", ["gitleaks", "git", "--no-banner", "--redact", "-v", "--exit-code", "0",
                     f"--log-opts={base}..{sha}", "."])
    return "\n\n".join(sections), ran


def cmd_context():
    """Writes what Claude needs beyond the PR itself, so it can review without running git: the mode, the base's
    review rules, its open threads, the last review, the commits, the diff since that review, and lint output."""
    pr, sha, base = env("PR"), env("SHA"), env("BASE")
    out = Path(env("CONTEXT_DIR"))
    out.mkdir(parents=True, exist_ok=True)
    reviews = [r for r in bot_reviews(pr) if REVIEWED.search(r["body"] or "")]
    since, previous = "", reviews[-1]["body"] if reviews else ""
    if os.environ.get("MODE") != "full" and reviews and THREADED in previous:
        last = REVIEWED.search(previous).group(1)
        is_ancestor = subprocess.run(["git", "merge-base", "--is-ancestor", last, sha], capture_output=True)
        if last != sha and is_ancestor.returncode == 0:
            since = last
    threads = [{
        "id": t["id"], "path": t["path"], "line": t["line"], "outdated": t["isOutdated"],
        "blocking": BLOCKING in t["comments"]["nodes"][0]["body"],
        "comments": [{"author": (c["author"] or {}).get("login"), "body": clip(c["body"], 4000)}
                     for c in t["comments"]["nodes"]],
    } for t in bot_threads(pr) if not t["isResolved"]]
    changed = git("diff", "--name-only", "--diff-filter=d", f"{base}...{sha}").split("\n")
    changed = [f for f in changed if f]
    lint, linters = run_linters(changed, base, sha)
    since_files = git("diff", "--name-only", since, sha).split() if since else []
    meta = {"pr": int(pr), "head": sha, "base": base, "mode": "incremental" if since else "full", "since": since,
            "files_in_pr": len(changed), "files_since": len(since_files), "linters": linters}
    try:
        guidelines = git("show", f"{base}:.github/claude-review/guidelines.md")
    except subprocess.CalledProcessError:
        guidelines = "The base branch has no review guidelines yet."
    (out / "meta.json").write_text(json.dumps(meta, indent=2))
    (out / "guidelines.md").write_text(guidelines)
    (out / "threads.json").write_text(json.dumps(threads, indent=2))
    (out / "previous-review.md").write_text(previous)
    (out / "commits.txt").write_text(git("log", "--no-color", "--format=%H %an%n%B", f"{base}..{sha}"))
    (out / "incremental.diff").write_text(git("diff", "--no-color", "--no-ext-diff", since, sha) if since else "")
    if not linters:
        lint = "No linters are installed on the runner."
    (out / "lint.txt").write_text(lint or "The linters reported nothing.")
    print(json.dumps(meta))


def cmd_progress():
    upsert_walkthrough(env("PR"), f"> [!NOTE]\n> ⏳ Reviewing {short(env('SHA'))}… [Run]({run_url()})")


def cmd_failed():
    upsert_walkthrough(env("PR"), f"> [!CAUTION]\n> The review of {short(env('SHA'))} failed. "
                                  f"[Run log]({run_url()}). Comment `@claude review` to try again.")


def cmd_post():
    pr, sha, base = env("PR"), env("SHA"), env("BASE")
    review = json.loads(env("REVIEW_JSON"))
    meta = json.loads((Path(env("CONTEXT_DIR")) / "meta.json").read_text())
    files = commentable_lines(pr_diff(pr, base, sha))

    findings = [f for f in review["findings"] if f["kind"] in KIND and f["severity"] in SEVERITY and f["line"] > 0]
    for finding in findings:
        if finding.get("start_line") and finding["start_line"] >= finding["line"]:
            finding.pop("start_line")
    nitpicks = [f for f in findings if f["kind"] == "nitpick"]
    actionable = [f for f in findings if f["kind"] != "nitpick"]
    inline = [f for f in actionable if anchored(files, f)]
    outside = [f for f in actionable if not anchored(files, f)]

    # Prior threads: only ids GitHub lists as this reviewer's open threads count.
    open_threads = {t["id"]: t for t in bot_threads(pr) if not t["isResolved"]}
    verdicts = {p["id"]: p for p in review.get("prior_threads") or [] if p["id"] in open_threads}
    closing = {i: p for i, p in verdicts.items() if p["status"] in ("fixed", "dismissed")}
    still_open = [t for i, t in open_threads.items() if i not in closing]
    still_blocking = [t for t in still_open if BLOCKING in t["comments"]["nodes"][0]["body"]]
    prior = ""
    if open_threads:
        prior = (f"✅ {len(closing)} earlier comment(s) addressed and resolved · {len(still_open)} still open"
                 f" ({len(still_blocking)} blocking)")

    new_blocking = [f for f in findings if blocking(f)]
    event = "REQUEST_CHANGES" if new_blocking or still_blocking else "APPROVE"

    span = f"{short(meta['since'])}..{short(sha)}" if meta["since"] else f"{short(base)}..{short(sha)}"
    meta_lines = [
        f"- Mode: {meta['mode']}, commits {span}",
        f"- Files in this PR: {meta['files_in_pr']}" + (f", changed since the last review: {meta['files_since']}"
                                                         if meta["since"] else ""),
        f"- Linters: {', '.join(meta['linters']) or 'none installed on the runner'}",
        f"- Model: {code(os.environ.get('MODEL', 'claude'))}",
    ]
    skipped = review.get("skipped_files") or []
    if skipped:
        meta_lines.append(f"- Skipped: {', '.join(code(f) for f in skipped[:30])}")

    def payload():
        return {
            "commit_id": sha, "event": event,
            "body": render_review(sha, inline, outside, nitpicks, prior, meta_lines),
            "comments": [{
                "path": f["path"], "line": f["line"], "side": "RIGHT", "body": render_inline(f, sha),
                **({"start_line": f["start_line"], "start_side": "RIGHT"} if f.get("start_line") else {}),
            } for f in inline],
        }

    try:
        api(f"repos/{REPO}/pulls/{pr}/reviews", "POST", payload())
    except RuntimeError as error:
        if "422" not in str(error) or not inline:
            raise
        print(f"::warning::GitHub refused an inline comment, so they all go in the review body: {error}")
        outside, inline = outside + inline, []
        api(f"repos/{REPO}/pulls/{pr}/reviews", "POST", payload())

    for thread_id, verdict in closing.items():
        root = open_threads[thread_id]["comments"]["nodes"][0]
        note = (f"✅ Addressed in {short(sha)}." if verdict["status"] == "fixed"
                else f"💬 Resolved: {cell(verdict.get('note') or 'the reply answers it.')}")
        try:
            api(f"repos/{REPO}/pulls/comments/{root['databaseId']}", "PATCH", {"body": f"{root['body']}\n\n---\n{note}"})
        except RuntimeError as error:
            print(f"::warning::Could not mark comment {root['databaseId']}: {error}")
        resolve_thread(thread_id)

    if event == "APPROVE":
        status = f"> [!TIP]\n> ✅ Approved {short(sha)} · {len(inline) + len(outside)} comment(s), {len(nitpicks)} nitpick(s)"
    else:
        status = (f"> [!WARNING]\n> ❌ Changes requested on {short(sha)} · "
                  f"{len(new_blocking) + len(still_blocking)} blocking issue(s)")
    upsert_walkthrough(pr, f"{status} · [Run]({run_url()})", render_walkthrough(review))
    print(f"Posted {event} on {sha}: {len(inline)} inline, {len(outside)} outside the diff, {len(nitpicks)} nitpicks,"
          f" {len(closing)} threads resolved.")


# Commands: chat job

def load_event():
    return json.loads(Path(env("GITHUB_EVENT_PATH")).read_text())


def event_pr(event):
    return (event.get("pull_request") or event["issue"])["number"]


def in_review_thread():
    return os.environ.get("GITHUB_EVENT_NAME") == "pull_request_review_comment"


def thread_root_id(comment):
    return comment.get("in_reply_to_id") or comment["id"]


def reply(event, text):
    pr, comment = event_pr(event), event["comment"]
    body = clip(text)
    if in_review_thread():
        api(f"repos/{REPO}/pulls/{pr}/comments/{thread_root_id(comment)}/replies", "POST", {"body": body})
    else:
        quoted = defang(oneline(comment["body"])[:200])
        api(f"repos/{REPO}/issues/{pr}/comments", "POST", {"body": f"> {quoted}\n\n{body}"})


def cmd_gate():
    event = load_event()
    head = gate(event)
    output(action="chat" if head else "none", pr=event_pr(event), head=head or "")


def gate(event):
    """Decides what a comment asks for. Commands run here; for a question it returns the head commit to answer on."""
    comment, pr = event["comment"], event_pr(event)
    body = comment["body"] or ""
    if body.lower().startswith(REVIEW_COMMANDS):
        return print("A review command: the Claude review workflow handles it.")
    info = api(f"repos/{REPO}/pulls/{pr}")
    if (info["head"]["repo"] or {}).get("full_name") != REPO:
        return print("Fork PR: not answered.")
    root_by_bot = False
    if in_review_thread() and comment.get("in_reply_to_id"):
        try:
            root_by_bot = is_bot(api(f"repos/{REPO}/pulls/comments/{comment['in_reply_to_id']}")["user"])
        except RuntimeError as error:
            print(f"The thread's first comment is gone: {error}")
    if not (MENTIONED.search(body) or root_by_bot):
        return print("Not addressed to Claude.")

    kind = "pulls" if in_review_thread() else "issues"
    try:
        api(f"repos/{REPO}/{kind}/comments/{comment['id']}/reactions", "POST", {"content": "eyes"})
    except RuntimeError as error:
        print(f"::warning::Could not react: {error}")

    command = COMMAND.fullmatch(body)
    if not command:
        return info["head"]["sha"]
    name = command.group(1).lower()
    if name == "resolve":
        resolved = sum(resolve_thread(t["id"]) for t in bot_threads(pr) if not t["isResolved"])
        reply(event, f"Resolved {resolved} review thread(s).")
    elif name == "pause":
        api(f"repos/{REPO}/issues/{pr}/labels", "POST", {"labels": [PAUSED_LABEL]})
        reply(event, "Paused automatic reviews on this PR. `@claude review` still reviews on request, and "
                     "`@claude resume` turns them back on. Nothing merges until a review approves the head commit.")
    elif name == "resume":
        try:
            api(f"repos/{REPO}/issues/{pr}/labels/{PAUSED_LABEL}", "DELETE")
        except RuntimeError as error:
            if "404" not in str(error):
                raise
        reply(event, "Resumed automatic reviews. The next push is reviewed; `@claude review` reviews now.")
    else:
        reply(event, COMMANDS_HELP)


def cmd_chat_context():
    event = load_event()
    comment, pr = event["comment"], event_pr(event)
    context = {"pr": pr, "asked_by": comment["user"]["login"], "comment": comment["body"],
               "where": "review thread" if in_review_thread() else "PR conversation"}
    if in_review_thread():
        root = thread_root_id(comment)
        thread = [c for c in api_list(f"repos/{REPO}/pulls/{pr}/comments?per_page=100")
                  if c["id"] == root or c.get("in_reply_to_id") == root]
        context["thread"] = {
            "path": comment["path"], "line": comment.get("line") or comment.get("original_line"),
            "diff_hunk": comment.get("diff_hunk"),
            "comments": [{"author": c["user"]["login"], "body": clip(c["body"], 6000)} for c in thread],
        }
    else:
        recent = api_list(f"repos/{REPO}/issues/{pr}/comments?per_page=100")[-20:]
        context["conversation"] = [{"author": c["user"]["login"], "body": clip(c["body"], 3000)}
                                   for c in recent if not c["body"].startswith(WALKTHROUGH)]
    out = Path(env("CONTEXT_DIR"))
    out.mkdir(parents=True, exist_ok=True)
    (out / "chat.json").write_text(json.dumps(context, indent=2))


def cmd_chat_post():
    event = load_event()
    answer = json.loads(env("CHAT_JSON"))
    reply(event, defang(answer["reply"]))
    if answer.get("resolve_thread") and in_review_thread():
        root = thread_root_id(event["comment"])
        for thread in bot_threads(event_pr(event)):
            if not thread["isResolved"] and thread["comments"]["nodes"][0]["databaseId"] == root:
                resolve_thread(thread["id"])


COMMANDS = {"context": cmd_context, "progress": cmd_progress, "post": cmd_post, "failed": cmd_failed,
            "gate": cmd_gate, "chat-context": cmd_chat_context, "chat-post": cmd_chat_post}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in COMMANDS:
        sys.exit(f"usage: review.py {{{','.join(COMMANDS)}}}")
    COMMANDS[sys.argv[1]]()
