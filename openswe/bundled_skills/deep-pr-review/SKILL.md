---
name: deep-pr-review
description: Deep, evidence-backed review of one pull request. An independent reviewer reads the diff, the head is built and tested, every blocking finding is re-checked or reproduced against the base branch, then one review with inline comments is submitted as a comment. Use when asked for a "deep review" of a PR, or when a board item to work on is a pull request.
---

# Deep PR review

The point: every finding that reaches the PR is labelled by the evidence behind it, and the blocking ones are proven.

The review is read-only. Never push, rebase, restack, or edit the PR's branch, and never approve or request changes: the review is submitted as a comment, under the account you act as.

## 1. Pin the scope

- **Clone and fetch.** `gh repo clone <owner>/<repo>`, then `git fetch origin`. The PR's own diff is `git diff origin/<base>...origin/<head>`, not GitHub's file count. For a PR from a fork, fetch its head with `git fetch origin pull/<n>/head:pr-<n>` and use `pr-<n>` as the head.
- **Note the head SHA** (`gh pr view <n> --json headRefOid,baseRefName,headRefName,title,body`).
- **Find out what CI actually ran.** `gh pr checks <n>`; say which pipelines were skipped. Read a failing check's log before blaming the PR.
- **Read the existing threads,** so the review doesn't repeat what's resolved: `gh pr view <n> --comments` and `gh api repos/<o>/<r>/pulls/<n>/comments`.
- **Check out the head** in a detached worktree.

## 2. Review and ground truth in parallel

Start one general-purpose `task` as the reviewer. Its brief must say:
- the PR URL and title, and the exact own-diff command and checkout path;
- that the review is read-only (no pushes, no comments);
- to read the PR body and existing threads first;
- to apply the repo rules (AGENTS.md / CLAUDE.md, its skills) and any living spec for the area;
- the flow to trace end to end, and the risk areas for that kind of change (process lifecycle, trust boundaries, MSBuild conditions, public API, cancellation, races);
- that every finding must be verified in code, and no speculation may be presented as fact;
- the output: ranked findings, each with severity (blocker / important / nit), `file:line` at the PR head, what is wrong, a concrete failure scenario and a fix; a list of what was checked and found fine; a one-line verdict.

While it runs, build the head and run the relevant tests yourself, following the repo's own build instructions. A failure that also happens on the base branch is not the PR's.

## 3. Verify before relaying

Reviewer output is a lead, not a fact. For every blocker and important finding:
- **Read the cited code** at the cited line. If it doesn't say what the reviewer claims, drop or downgrade the finding.
- **Reproduce it when that's cheap:** the build or test command on the PR head and the same command on the base as a control, or a scratch single-file program for runtime behaviour.
- **Label each finding by its evidence:** "reproduced" (with the command and the output), "confirmed in code", or "read from <dependency> source, not reproduced". Never write "verified" for a finding that was only read.

## 4. Submit

- **Re-fetch first.** If the head moved during the review, re-anchor every comment on the current head and drop findings that were fixed (say so in the summary).
- **Write a findings file** (schema in `post_review.py`, in this skill's directory): one summary with the verdict, the blockers with their evidence, and what was checked and found fine; one comment per finding, at the line where the fix goes.
- **Post** it: copy `post_review.py` into the sandbox, then from inside the clone run `python3 post_review.py <findings.json> --submit`. Lines outside the diff move to the review body. Without `python3`, post the same review with `gh api -X POST repos/<o>/<r>/pulls/<n>/reviews` and `event: COMMENT`, putting comments on lines outside the diff into the body.
- **Clean up** the worktree.

## 5. Report

Reply with the review's link, the number of inline comments, and the headline, blockers first with their evidence labels. Anything that needs a human or other hardware (a macOS or device run) goes in the review body as a self-contained checklist.
