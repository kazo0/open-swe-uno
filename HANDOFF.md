# Handoff: Uno software factory on Open SWE

Working notes for picking this branch back up, as of 2026-12-05. Delete this file and `handoff/` before opening a pull request.

The next session runs on shelby itself. shelby-only details that don't belong in this public fork (addresses, access, the user's working rules) are in `~/openswe-notes.md` on shelby: read it first.

## Goal

Run Open SWE as an autonomous software factory for Uno Platform apps, plus a specialised profile for `unoplatform/studio.live`. It runs unattended on Steve's home Ubuntu server, shelby, with each thread's sandbox a Docker container there. QA runs on Skia desktop (`net10.0-desktop`) first, WebAssembly later.

## Where things are

- **Branch:** `feat/uno-factory-repo-skills` on the public fork `kazo0/open-swe-uno`, based on `pre-mda` at `cd0d164c9`: the last commit before the agent loop moved to Managed Deep Agents. Build on this line and plain `deepagents`, not on `main`.
- **Deployed copy:** `/opt/openswe/open-swe`, owned by the `openswe` service user. Never edit it: every update resets it to the branch. Work in the clone at `~/src/open-swe-uno`, commit, then update; no push needed.
- **Service:** `openswe.service` runs `langgraph dev` on port 2024 (in-memory runtime, so its cron scheduler runs automations). Logs: `journalctl -u openswe`. Thread state lives in `/opt/openswe/open-swe/.langgraph_api`; never `git clean` it.
- **Dashboard:** https://openswe.kazo0.duckdns.org, through a SWAG reverse proxy behind `.htpasswd`; then "sign in" is the passwordless dev login as the `gh` user. Port 2024 only accepts the proxy's address.
- **Updating:** `examples/docker-sandbox/update-host.sh` from the clone (as steve, not with sudo; `~/update-openswe.sh` just calls it). It deploys the clone's checked-out branch, committed but pushed or not, through a git bundle, since the service user can't read `~steve`; reruns `setup-host.sh` with the settings in `~/.config/openswe/host.env`; and restarts the server. It first lists agent runs in progress and asks before going on, because a restart kills them and they never resume.

## What's on the branch

- **Repository skills, commands and agents** (`176ab123a`, `83a974fb9`): a repo's `.agents/skills`, `.claude/skills`, `.claude/commands` and `.claude/agents`, loaded from the image's preloaded checkout.
- **Bundled skills** (`openswe/bundled_skills/`):
  - `uno-desktop-qa` (`9614a2cdc`) drives an app on Skia desktop through `uno-devserver app`.
  - `deep-pr-review` (`eb97b79a4`) is a factory copy of Steve's personal skill. It is read-only, reviews one PR, and always submits the review with event `COMMENT`, never approve or request changes, because it posts as Steve.
- **Uno Platform skills** (`c2dc23750`): `setup-host.sh` downloads the skills of the latest `unoplatform/studio` release into `/opt/openswe/uno-skills` and sets `EXTRA_SKILLS_DIR`. They're the lowest-priority skill source, so a repo's own copy wins.
- **Docker sandboxes** (`18468ebe1`, `c5c97bea2`): `SANDBOX_TYPE=docker`, one container per thread from an image built from studio.live's dev container (`examples/docker-sandbox/`). Only the NuGet cache (volume `openswe-nuget`) is shared. A firewall keeps sandboxes off the host and the LAN; a nightly job stops them all and deletes those created over 7 days ago. Docs: `docs/CUSTOMIZATION.md`, "Docker sandboxes on your own machine".
- **Host setup** (`setup-host.sh`): runs `langgraph dev` as the service user's `gh` login, builds the bundled dashboard (Node 24.20.0), generates `TOKEN_ENCRYPTION_KEY` and `DASHBOARD_JWT_SECRET`, makes the `gh` login the allowed user and admin, and can limit port 2024 to a reverse proxy (`OPENSWE_URL`, `OPENSWE_ALLOW_FROM`). Re-runnable on Ubuntu 26.04 (whose uutils `install` can't overwrite through `/dev/stdin`).
- **Models:**
  - `kimi:k3` (`25f62f020`): Kimi K3 on Steve's Kimi Code membership key (`KIMI_API_KEY`), through Kimi's Anthropic-compatible endpoint. This is what the factory runs on.
  - `google_genai:gemini-4-neon` (`8e1914d1c`): needs a paid-tier `GOOGLE_API_KEY`. Efforts low/medium/high: the installed `langchain-google-genai` doesn't accept Google's `xhigh`.
- **Azure DevOps** (`99786071b`): sandboxes get `AZURE_DEVOPS_EXT_PAT` through `DOCKER_SANDBOX_ENV`, as studio.live's dev container does. `az` and its `azure-devops` extension are already in the image.

## Decisions

- **GitHub identity:** no GitHub App, no Slack app. The `openswe` user's `gh` login is Steve's own account; under `langgraph dev` it stands in wherever an App token is wanted (`openswe/github/app.py`). He chose this over a bot account knowing a sandbox can read the token, and that he can't approve the factory's PRs. Never put `GH_TOKEN` in `.env`.
- **Trigger:** a scheduled dashboard automation polls the project board every 15 minutes (below). No webhooks, so no tunnel.
- **Model:** Kimi K3 on the Kimi Code membership, to avoid API credits. Kimi says tampering with the client's User-Agent can suspend the membership: never spoof it. Whether unoplatform's code may go to Moonshot (Kimi) or Google is the company's call, not settled.
- **Azure DevOps:** a read-only PAT, not `az login`. An interactive login can't finish in a sandbox, and sharing `~/.azure` would hand every sandbox a refresh token for Steve's whole Microsoft identity.
- **One board item per tick:** automation runs carry no user, so `start_thread` (which needs `github_login` or `user_email`) isn't available to them; each run works on the item it claims. Ticks overlap, so items still run in parallel, one new one per tick. That pace also suits shelby: each sandbox gets 3 CPUs and 12 GB, so about two studio.live builds fit at once.
- **Uno licence:** sandboxes get `UNO_STUDIO_API_KEY` through `DOCKER_SANDBOX_ENV`. It must come from a factory account, never a personal one, and must never be baked into an image. shelby runs on Steve's personal key as a stopgap. The key spans several lines and contains `"`, so in `.env` it must be single-quoted.

## Board automation

Board: https://github.com/orgs/unoplatform/projects/159 (`steve-swe`, private, owner `unoplatform`). Status: "Todo", "In Progress", "Done". Items are issues and pull requests in unoplatform repos. The automation runs every 15 minutes on Kimi K3 (Kimi Code), with this prompt:

```
Check GitHub project 159 owned by unoplatform with `gh project item-list 159 --owner unoplatform --format json`.
Take the first item whose status is "Todo" and whose content is an issue or a pull request. If there is none, stop and do nothing else.
Claim it before anything else: set its Status to "In Progress" with `gh project item-edit`, so a later run doesn't pick it up again. Get the project id from `gh project view 159 --owner unoplatform --format json`, and the Status field and option ids from `gh project field-list 159 --owner unoplatform --format json`.
If it is an issue, implement it in its repository: read it and its comments, follow the repository's own agent instructions and skills, build, test, verify the app on Skia desktop with the uno-desktop-qa skill when the change is visible, and open a pull request that closes the issue. If you can't finish, comment on the issue with what's blocking and leave its Status at "In Progress", so it isn't retried every tick.
If it is a pull request, review it with the deep-pr-review skill and submit the review, then set its Status to "Done". If you can't finish, leave its Status at "In Progress" and don't comment on the pull request.
```

A run killed by a restart leaves its item "In Progress" forever: move it back to "Todo" by hand. The killed run's thread also stays "busy" in `/threads/search` even after its run is cancelled, so judge runs in progress by each thread's latest run (as `update-host.sh` does).

## State at handoff (2026-12-05, about 14:00 UTC)

- **In flight, the first real runs:**
  - issue [#4909](https://github.com/unoplatform/studio.live/issues/4909), claimed at 13:45 UTC (thread `b0058474`);
  - PR [#6592](https://github.com/unoplatform/studio.live/pull/6592), due at the 14:00 tick.

  Check how they ended in the dashboard or the journal. Neither path has completed end to end yet, so this is the first real test of: clone, build and QA in a sandbox; a push and PR as Steve; `deep-pr-review` on Kimi K3; and the review submitted through `post_review.py`.
- **Kimi K3 verified:** a tool call followed by a tool result, through Open SWE's own model code, worked on shelby.
- **Disk:** `/` is 232 GB with 128 GB free; the volume group has nothing left to add.
- **Pending on Steve:**
  - **Azure DevOps:** create the read-only PAT, add `DOCKER_SANDBOX_ENV="UNO_STUDIO_API_KEY,AZURE_DEVOPS_EXT_PAT"` and `AZURE_DEVOPS_EXT_PAT` to `.env`, then restart when no run is in progress.
  - **Gemini 4 Neon:** add a `GOOGLE_API_KEY` only if he wants it (paid tier, spending cap). Gemini isn't usable through a Google subscription.
  - **Factory Uno licence account,** and credentials for the private NuGet feed.
  - **Approval gate:** whether a human must approve before implementation starts. A "Ready" column could be that gate.

## Known limits and open items

- **Restarts kill runs:** a restart of `openswe` kills runs in progress, and they never resume. `systemctl stop` waits 90 seconds, then kills the server.
- **`az devops` defaults:** studio.live's `post-start.sh` doesn't run in our sandboxes, so `az devops` has no default organization or project; the agent must pass `--org https://dev.azure.com/uno-platform --project uno-private`.
- **Dashboard 403s:** pages that list repos or PR review state return 403/503, because they look for a GitHub App installation (`/user/installations`). Harmless for runs.
- **Harmless tracebacks:** each run logs "Deferring model setup failure" for the `openai:` routing models (no OpenAI key). Harmless while model routing is off.
- **Thread titles:** they run on K3 with a 256-token budget, so they may come out blank.
- **Org board risk:** anyone who can edit project 159 can make the factory act as Steve.
- **studio.live skills:** two have frontmatter that isn't valid YAML: `studio-live-playwright` (an unquoted `: ` in its description) and `studio-live-roadmap-readme`.
- **Not tested:** the dashboard build fails its prerender in a plain Docker container, but works on real hosts. `setup-host.sh` stops if `ui/.output/public/_shell.html` is missing.

## Test scripts (`handoff/`)

They were written for WSL on Steve's Windows machine (paths assume `X:\src\open-swe-pre-mda`), for testing before shelby existed:
- `handoff/docker-harness/`: sandbox basics, desktop QA, skill loading;
- `handoff/firewall/`: the sandbox firewall rules.

On shelby, test against the real service instead.
