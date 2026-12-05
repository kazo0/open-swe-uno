# Handoff: Uno software factory on Open SWE

Working notes for picking this branch back up. Delete this file and `handoff/` before opening a pull request.

## Goal

Run Open SWE as an autonomous software factory for Uno Platform apps, with an AI-native SDLC, plus a specialised profile for `unoplatform/studio.live`. QA runs on Skia desktop (`net10.0-desktop`) first, WebAssembly later. The factory will run unattended on a home Ubuntu server, "shelby", with each thread's sandbox a Docker container on that machine.

## Branch

`feat/uno-factory-repo-skills`, based on the local branch `pre-mda` at `cd0d164c9`: the last commit before the agent loop moved to Managed Deep Agents. Build on this line and plain `deepagents`, not on `main`.

| Commit | What |
|---|---|
| `176ab123a` feat(skills): load repository skills for the coding agent | Loads a repo's `.agents/skills` and `.claude/skills` |
| `83a974fb9` feat(skills): run a repository's Claude Code commands and agents | Loads `.claude/commands` and `.claude/agents` |
| `9614a2cdc` feat(skills): verify Uno apps on Skia desktop in the sandbox | Bundled `uno-desktop-qa` skill: Xvfb, `uno-devserver`, click, type, screenshot |
| `18468ebe1` feat(sandbox): run thread sandboxes as containers on the server's Docker | `SANDBOX_TYPE=docker` (`openswe/sandboxes/providers/docker.py`), plus `examples/docker-sandbox/Dockerfile` |
| `c5c97bea2` feat(sandbox): set up an Ubuntu machine to host docker sandboxes | `examples/docker-sandbox/setup-host.sh` and `build-image.sh` |

How the docker sandbox works is in `docs/CUSTOMIZATION.md`, under "Docker sandboxes on your own machine".

## Decisions made

- **Agent library:** plain `deepagents`, not Managed Deep Agents, on the `pre-mda` line.
- **What the factory builds:** Uno Platform apps in general, plus a studio.live profile. studio.live already has its own agent workflow (`start-issue` skill, `specs/`, a review panel), so plug into that rather than adding new machinery.
- **QA:** Skia desktop comes first.
- **Hosting:** shelby, running `langgraph dev` with no LangGraph licence, bound to loopback.
  - Hosted LangGraph Platform with LangSmith sandboxes was considered and set aside for now because of cost.
- **Sandbox image:** built from studio.live's own dev container, so the agent's environment matches the team's.
  - The toolchain stays in the image. Only the NuGet cache is shared between sandboxes.
  - A slim image of about 3–4 GB was offered as a later option.
- **Dropped from the dev container:** `--privileged`, KVM, the mount of the personal licence folder and the SSH key mount. Desktop QA doesn't need any of them.
- **GitHub identity (2026-12-04):** no GitHub App and no Slack app. The service user's own `gh` login, as Steve's personal account, is the factory's GitHub identity: under `langgraph dev`, wherever a GitHub App token is wanted, the `gh` CLI's token is used instead (`openswe/github/app.py`). Steve chose his own account over a separate bot account, knowing:
  - the agent can read that token in a sandbox, and it reaches every repo he can write to;
  - the factory's pull requests are authored by him, so he can't approve them himself.
- **Trigger:** polling Steve's personal GitHub project board, because GitHub sends no webhooks for a personal account's projects. A scheduled dashboard automation does it (see "Board automation" below).
- **Tunnel:** none. With no webhooks, nothing needs to reach shelby from outside. `setup-host.sh` still sets up ngrok when `NGROK_DOMAIN` is given.
- **Dashboard:** https://openswe.kazo0.duckdns.org, through the SWAG reverse proxy on peter (192.168.1.152), like Steve's other SWAG services: public, behind SWAG's `.htpasswd` login, with SWAG's fail2ban jails. The proxy's password is the only thing guarding it, because `/auth/dev-login` signs anyone who reaches it in as the `gh` login. shelby runs with `OPENSWE_URL=https://openswe.kazo0.duckdns.org OPENSWE_ALLOW_FROM=192.168.1.152`, so its port 2024 only accepts peter. To update shelby, run `~/update-openswe.sh` there: it fetches `setup-host.sh` from the branch's latest commit and re-runs it with those settings, then restarts the server. The SWAG config is `~/.config/appdata/swag/nginx/proxy-confs/openswe.subdomain.conf` on peter. `ALLOWED_GITHUB_USERS` must name the `gh` login: with it empty, nobody can sign in.
- **Uno licence:** sandboxes get `UNO_STUDIO_API_KEY` through `DOCKER_SANDBOX_ENV`.
  - It must come from a factory account, not a personal one, and must never be baked into an image.
  - For local tests, generate one with `../studio.live/scripts/generate-uno-studio-api-key.sh`.
  - The key spans several lines and contains `"`, so in `.env` it must be in single quotes. In double quotes, `docker compose` can't read `.env` and `openswe.service` fails to start.
  - shelby currently runs with Steve's personal key (2026-12-04), as a stopgap until a factory account exists.

## Tested in WSL Docker (29.2.1)

- **Sandbox basics:** commands, file upload and download, file edits, the timeout (exit 124), and only the listed environment variables reaching the container.
- **Container recovery:** a stopped container restarts on its next command; a deleted one raises `SandboxGoneError`.
- **GitHub, read-only:** `git` and `gh` worked against the private studio.live repo with a personal token.
- **Skills:** 100 from `.claude/skills` and 1 from `.agents/skills` loaded from the preloaded checkout.
- **Desktop QA:** the full flow passed in a container the provider created: start, click, type, screenshot, close.
- **Image build:** `build-image.sh` builds from scratch with plain `docker build` (21.5 GB, .NET SDK 11.0.100).
  - No token is left in the image's history or files.
  - The NuGet cache volume is writable.
  - Desktop QA passed on this image.
- **Firewall rules from `setup-host.sh`:**
  - A sandbox reaches DNS and HTTPS on the internet.
  - It can't reach the host, the LAN, the resolver, other Docker networks or other sandboxes.
  - The script's own check fails without the rules and passes with them.
- **Lint:** shellcheck is clean on both scripts. The related Python tests, ruff and ty also pass.

## Not tested yet

- **`setup-host.sh` as a whole:** it has never run, because it needs root on Ubuntu. That covers:
  - growing the disk;
  - the systemd services, including `langgraph dev` running unattended;
  - ngrok.
- **A full Open SWE run with `SANDBOX_TYPE=docker`:** a webhook leading to the agent cloning, building, running QA and pushing has never happened.
- **The real GitHub path:** pushing and opening pull requests as the `gh` login. Only reads with a personal token were tested.
- **The board automation:** never run. Scheduled jobs do run under `langgraph dev` (the in-memory runtime starts LangGraph's cron scheduler), but no automation has fired on one yet.
- **The dashboard build:** it builds and writes `ui/.output/public/_shell.html` (the file the server needs before it serves the dashboard) on Windows and on plain Ubuntu 24.04 in WSL. In an `ubuntu:24.04` Docker container the prerender fails with `ECONNREFUSED 127.0.0.1:3000` and the build still exits 0, so `setup-host.sh` stops if that file is missing.

## Next steps

1. **Run the setup on shelby.** `sudo` there asks for a password, so the user has to run this:
   ```
   export GH_TOKEN=$(gh auth token)
   sudo --preserve-env=GH_TOKEN OPENSWE_REPO=https://github.com/kazo0/open-swe-uno \
     OPENSWE_REF=feat/uno-factory-repo-skills bash setup-host.sh
   ```
2. **Fill in `/opt/openswe/open-swe/.env`** (docs/DEVELOPMENT.md, step 5): a model key and `UNO_STUDIO_API_KEY` from the factory account. Leave every GitHub App and Slack setting empty. The script already sets `ALLOWED_GITHUB_USERS`.
3. **Log the service user in to GitHub:** `sudo -u openswe -H gh auth login -s project`. The `project` scope lets it read and move board items.
4. **Start it:** `sudo systemctl start openswe`, then open the dashboard through the SSH tunnel.
5. **Create the board automation** in the dashboard (below), then try it on a test Uno app before studio.live.
6. **Fix two studio.live skills whose frontmatter isn't valid YAML:** `studio-live-playwright` (an unquoted `: ` in its description) and `studio-live-roadmap-readme`.

## Waiting on the user

- **Uno licence:** which factory account to use.
- **NuGet:** credentials for the private NuGet feed.
- **Approval gate:** whether the factory needs a human to approve before it starts implementing (from the SDLC plan). The board can be that gate: nothing starts until a card is moved to "Ready".

## Known limits

- **GitHub token:** in a docker sandbox the agent can read it, and it covers every repo the App is installed on unless the thread is narrowed. Install the App only on repos the factory may touch.
- **Nightly cleanup** (04:00):
  - It stops every sandbox, which kills any command still running.
  - It deletes sandboxes created more than 7 days ago, even if they were used recently, losing their uncommitted work.
- **`langgraph dev`:**
  - Thread state lives in `.langgraph_api` in the working folder; never `git clean` it.
  - Runs in progress during a restart are lost.
  - If any GitHub App setting is missing, it uses the `gh` CLI's login. That's now how the factory authenticates. Never set `GH_TOKEN` in `.env`; log the service user in with `gh` instead.
- **Board automation:** an automation run carries no user, so its agent can't use `start_thread` (that tool needs `github_login` or `user_email` in the run's config). Each run therefore implements the issue it claims itself. Every automation run gets a fresh thread, so that's still one thread per issue. Every tick costs a model call, even when the board has nothing ready.

## Board automation

The board is `steve-swe`, a private project in the unoplatform organization: https://github.com/orgs/unoplatform/projects/159 (project 159, owner `unoplatform`). Its items are issues and pull requests in unoplatform repositories. The factory implements an issue and opens a pull request for it, as Steve; it reviews a pull request with the bundled `deep-pr-review` skill and submits the review as a comment, as Steve. Its Status options are "Todo", "In Progress" and "Done", so anything put in "Todo" gets picked up. GitHub's built-in project workflows move an item to "Done" when its issue closes, which the pull request does when it merges.

Create it in the dashboard under Automations: a schedule trigger every 15 minutes. Prompt:

```
Check GitHub project 159 owned by unoplatform with `gh project item-list 159 --owner unoplatform --format json`.
Take the first item whose status is "Todo" and whose content is an issue or a pull request. If there is none, stop and do nothing else.
Claim it before anything else: set its Status to "In Progress" with `gh project item-edit`, so a later run doesn't pick it up again. Get the project id from `gh project view 159 --owner unoplatform --format json`, and the Status field and option ids from `gh project field-list 159 --owner unoplatform --format json`.
If it is an issue, implement it in its repository: read it and its comments, follow the repository's own agent instructions and skills, build, test, verify the app on Skia desktop with the uno-desktop-qa skill when the change is visible, and open a pull request that closes the issue. If you can't finish, comment on the issue with what's blocking and leave its Status at "In Progress", so it isn't retried every tick.
If it is a pull request, review it with the deep-pr-review skill and submit the review, then set its Status to "Done". If you can't finish, leave its Status at "In Progress" and don't comment on the pull request.
```

"In Progress" therefore covers both work under way and a pull request waiting for review. A "Ready" column (an approval gate separate from "Todo") or an "In Review" column would split those, if wanted.

## shelby

The machine's details are in the agent's local memory, not here. In short, as of 2026-12-03:

- **System:** Ubuntu 26.04.1, 6 cores, 30 GiB of memory.
- **Disk:** `/` is a 100 GB volume with 33 GB free. Its disk group probably has about 135 GB unallocated, which the setup script offers to add.
- **Not installed:** Docker.
- **Access:** sudo needs a password.

## Test scripts (`handoff/`)

They run in WSL. Paths assume this worktree is at `X:\src\open-swe-pre-mda`, which is `/mnt/x/...` in WSL.

**`handoff/docker-harness/`:**
- `setup.sh`: run it once. It builds a Python 3.14 environment in the Docker volume `openswe-test-venv`.
- `run.sh <script.py> [docker args]`: runs a script against the repo, read-only, using the host's Docker.
- `t1.sh`: sandbox basics and the GitHub checks. It needs the studio.live dev container image, so update the image name in it.
- `t2.sh` and `t2b.sh`: desktop QA in a container the provider created.
  - They need the scratch app at `~/spike/QaApp` in WSL.
  - They generate a licence key from the local Uno licence.
  - `t2b.sh` uses the freshly built image and the NuGet cache volume.
- `t3.sh`: loads the skills and checks recovery after a stop and a delete.

**`handoff/firewall/`:** pass the path to `setup-host.sh` to both.
- `fwtest.sh <setup-host.sh> full`: applies the firewall rules, probes from a container, then removes them.
- `checktest.sh <setup-host.sh>`: runs the setup script's own check with and without the rules.

**Left in WSL:**
- the images `openswe-studiolive`, `openswe-studiolive-test` and `openswe-studiolive-test-base`;
- the `uv` Python image and the `openswe-test-venv` volume;
- `~/spike`;
- a global `Uno.DevServer` tool;
- `/tmp/openswe-build`.
