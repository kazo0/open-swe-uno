"""Post one GitHub review per PR from a findings file, with every comment re-anchored on the PR's diff.

Usage: python post_review.py <findings.json> [--submit]

findings.json: [{"pr": 3317, "repo": "owner/name", "base": "origin/<base-branch>", "head": "origin/<head-branch>",
                 "summary": "markdown", "comments": [{"path": "src/x.cs", "line": 42, "body": "markdown"}]}]

Run from inside a clone of the repo, after `git fetch origin`. A comment whose line is not in the PR's diff moves to the
review body under "Outside the diff" instead of failing the whole review. Without --submit the review is left PENDING:
only you see it, until you submit it on GitHub.
"""
import json, re, subprocess, sys

def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, encoding="utf-8", check=True).stdout

def diff_lines(base, head, path):
    """New-side line numbers GitHub can anchor a comment on: added and context lines of base...head."""
    lines, current = set(), None
    for line in git("diff", "-U3", f"{base}...{head}", "--", path).splitlines():
        if hunk := re.match(r"@@ -\d+(?:,\d+)? \+(\d+)", line):
            current = int(hunk.group(1))
        elif current is not None and not line.startswith(("-", "\\")):
            lines.add(current)
            current += 1
    return lines

def main():
    findings = json.load(open(sys.argv[1], encoding="utf-8"))
    submit = "--submit" in sys.argv
    for pr in findings:
        inline, outside = [], []
        for c in pr["comments"]:
            if c["line"] in diff_lines(pr["base"], pr["head"], c["path"]):
                inline.append({"path": c["path"], "line": c["line"], "side": "RIGHT", "body": c["body"]})
            else:
                outside.append(f"**`{c['path']}:{c['line']}`** {c['body']}")
        body = pr["summary"] + ("\n\n### Outside the diff\n\n" + "\n\n".join(outside) if outside else "")
        review = {"commit_id": git("rev-parse", pr["head"]).strip(), "body": body, "comments": inline}
        if submit:
            review["event"] = "COMMENT"
        result = subprocess.run(
            ["gh", "api", "-X", "POST", f"repos/{pr['repo']}/pulls/{pr['pr']}/reviews", "--input", "-", "--jq", ".html_url"],
            input=json.dumps(review), capture_output=True, text=True, encoding="utf-8")
        state = "submitted" if submit else "PENDING"
        print(f"#{pr['pr']} {state} inline={len(inline)} outside={len(outside)} {result.stdout.strip() or result.stderr.strip()}")

if __name__ == "__main__":
    main()
