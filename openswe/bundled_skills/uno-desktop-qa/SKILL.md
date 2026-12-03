---
name: uno-desktop-qa
description: Launch an Uno Platform app on Skia desktop (net10.0-desktop) in the sandbox and drive it through `uno-devserver app` to verify a change - screenshot, visual tree, find, assert, invoke, type, click. Use after changing an Uno app's UI or behavior, or when a repository skill calls `uno_app_*` App MCP tools.
---

# Uno desktop QA

You have no App MCP tools. `uno-devserver app <verb>` calls the same tools from the shell, so use it wherever a repository skill names `mcp__uno-app__uno_app_*` (for example `uno_app_start` is `app start`). Run `uno-devserver app tools` to list the verbs this App MCP version offers.

When you verify your own change, run the QA steps in a general-purpose `task` given only the acceptance criteria and the project path, so the check does not grade its own work.

## 1. Display and environment

The sandbox has no screen. Start a virtual one once per sandbox:

```bash
pgrep -x Xvfb >/dev/null || { nohup Xvfb :99 -screen 0 1280x1024x24 -nolisten tcp >/tmp/xvfb.log 2>&1 & sleep 2; DISPLAY=:99 nohup fluxbox >/tmp/fluxbox.log 2>&1 & }
export DISPLAY=:99 UNO_HOTDESIGN_LAUNCH=false
```

`UNO_HOTDESIGN_LAUNCH=false` keeps Hot Design from opening over the app about 15 seconds after launch, which would cover every later screenshot. Do not build with `UnoDisableHotDesign` instead: templates call `UseStudio()`, so the build breaks and the app never connects.

App tools need an Uno Platform license, from `UNO_STUDIO_API_KEY` or `~/.local/share/Uno Platform/licenses.bin`. Without one, every `app` verb exits 2 with `Tool 'uno_app_...' is not available on the DevServer`; stop and report that the workspace has no Uno license.

## 2. Launch

```bash
uno-devserver start > /tmp/devserver.log 2>&1
uno-devserver app start --projectPath "$(realpath path/to/App.csproj)" --targetFramework net10.0-desktop
uno-devserver app wait --ready --timeoutSeconds 600
```

- `--projectPath` must be absolute.
- Start the DevServer first. A DevServer that `app` starts inherits its stdout, so a later pipe hangs.
- Launch only through `app start`. An app started with `dotnet run` or its executable never connects.
- `app start` returns before the build finishes. If `wait` times out, run `app diag`; do not call `app start` again, because each call builds and launches another app.

## 3. Inspect and act

```bash
uno-devserver app tree                                    # ^ref, #Name, "text" per element; --detail full adds pixel bounds
uno-devserver app find --automationId Status              # the match line carries the element's text; exits 1 on no match
uno-devserver app assert --automationId Status --count 1  # exits 1 on mismatch
uno-devserver app find --text "Saved" --textContains true # textContains is a flag on --text, not a value
uno-devserver app invoke --name SaveButton                # default automation action, e.g. click a Button
uno-devserver app type --automationId Entry --text "hi" --intervalInMs 20
uno-devserver app click --x 451 --y 358 --button left     # center of the @@x,y,w,h bounds from --detail full
uno-devserver app screenshot --fileType png --out /tmp/qa/after.png
```

`type` needs `--intervalInMs` and `click` needs `--button`; without them the tool fails with only `An error occurred invoking ...`. That message means a missing or mistyped parameter: check `uno-devserver app tools --json` for the tool's required parameters. Prefer `invoke` by automation id or name over a coordinate `click`.

Then read the PNG with `read_file` and look at it. Keep screenshots out of the repository.

**Exit codes are not proof.** `screenshot`, `invoke`, `tree`, and `info` exit 0 even when no app is connected (`No connected app instance`) or the action failed (`invoke` prints `Failed: ...`, for example on a TextBox, which has no Invoke action). Prove the outcome with `wait`, `find`, or `assert`, which exit 1 on failure, and with what the tree and screenshot show.
## 4. Clean up

```bash
uno-devserver app close
uno-devserver stop
```

## Image prerequisites

For a workspace setup script, untested on a minimal image:

- the .NET 10 SDK and `dotnet tool install -g Uno.DevServer`, with `~/.dotnet/tools` on `PATH`;
- `xvfb fluxbox` for the display;
- the Skia desktop packages from Uno's Linux setup docs: `mesa-utils libgl1 dbus libfontconfig1 libxrandr2 libxi-dev` (`libgl1-mesa-glx` on releases before Ubuntu 24.04).

Xvfb is a process, so it starts in each sandbox (step 1), not in the image. The license is a secret: provide it per sandbox, never in the image.
