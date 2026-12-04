import asyncio, subprocess
from openswe.sandboxes.providers.docker import create_docker_sandbox

async def step(sb, label, cmd, timeout=300):
    r = await sb.aexecute(cmd, timeout=timeout)
    print(f"--- {label}: exit={r.exit_code}\n{r.output.strip()[-1500:]}", flush=True)
    return r

async def main():
    sb = await create_docker_sandbox()
    print("container", sb.id, flush=True)
    try:
        subprocess.run(["docker", "cp", "/qaapp", f"{sb.id}:/workspace/QaApp"], check=True)
        await step(sb, "prep", "cd /workspace/QaApp && find . -name bin -o -name obj | xargs rm -rf; ls; echo key=${UNO_STUDIO_API_KEY:+set}")
        await step(sb, "display", "pgrep -x Xvfb >/dev/null || { nohup Xvfb :99 -screen 0 1280x1024x24 -nolisten tcp >/tmp/xvfb.log 2>&1 & sleep 2; DISPLAY=:99 nohup fluxbox >/tmp/fluxbox.log 2>&1 & }; sleep 1; pgrep -a Xvfb; pgrep -a fluxbox")
        env = "export DISPLAY=:99 UNO_HOTDESIGN_LAUNCH=false; cd /workspace/QaApp; "
        await step(sb, "devserver", env + "uno-devserver start > /tmp/devserver.log 2>&1; echo started=$?", timeout=600)
        await step(sb, "app start", env + 'uno-devserver app start --projectPath "$(realpath QaApp/QaApp.csproj)" --targetFramework net10.0-desktop', timeout=600)
        await step(sb, "wait", env + "uno-devserver app wait --ready --timeoutSeconds 900", timeout=960)
        await step(sb, "before", env + "uno-devserver app find --automationId Status")
        await step(sb, "invoke", env + "uno-devserver app invoke --name ClickMe")
        await step(sb, "assert", env + 'uno-devserver app find --text "Clicked" ; echo find=$?')
        await step(sb, "type", env + 'uno-devserver app type --automationId Entry --text "hi" --intervalInMs 20; uno-devserver app find --text hi; echo find=$?')
        await step(sb, "screenshot", env + "mkdir -p /tmp/qa && uno-devserver app screenshot --fileType png --out /tmp/qa/after.png; ls -l /tmp/qa")
        [png] = await sb.adownload_files(["/tmp/qa/after.png"])
        if png.content:
            open("/out/container-after.png", "wb").write(png.content)
            print("saved screenshot", len(png.content), "bytes")
        await step(sb, "close", env + "uno-devserver app close; uno-devserver stop; echo done")
    finally:
        subprocess.run(["docker", "rm", "-f", sb.id], capture_output=True)

asyncio.run(main())
