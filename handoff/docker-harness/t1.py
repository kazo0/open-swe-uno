import asyncio, os, subprocess
from openswe.github.sandbox_access import SandboxGitHubAccess
from openswe.sandboxes.providers.docker import create_docker_sandbox
from openswe.sandboxes.providers.registry import SandboxGoneError

def show(label, r):
    print(f"--- {label}: exit={r.exit_code}\n{r.output.strip()}")

async def main():
    sb = await create_docker_sandbox()
    print("container", sb.id)
    try:
        show("env", await sb.aexecute('id -un; pwd; echo passed=$FOO_PASSED; echo secret=${FOO_SECRET:-unset}; '
                                       'for t in python3 dotnet git gh timeout Xvfb uno-devserver rg; do printf "%s " $t; command -v $t || echo MISSING; done; ls -l /usr/bin/git.distrib'))
        print(await sb.aupload_files([("/tmp/qa/deep/a.txt", b"hello\n"), ("/proc/nope/x", b"x")]))
        print(await sb.adownload_files(["/tmp/qa/deep/a.txt", "/tmp/missing.txt", "/tmp"]))
        print("write", await sb.awrite("/tmp/edit/b.txt", "alpha beta\n"))
        print("edit", await sb.aedit("/tmp/edit/b.txt", "beta", "gamma"))
        print("read", await sb.aread("/tmp/edit/b.txt"))
        print("grep", await sb.agrep("gamma", "/tmp/edit"))
        show("timeout", await sb.aexecute("sleep 20; echo never", timeout=2))
        show("anon private", await sb.aexecute("git ls-remote https://github.com/unoplatform/studio.live HEAD 2>&1 | tail -1", timeout=30))
        token = os.environ.get("GH_TEST_TOKEN")
        if token:
            async def source():
                return SandboxGitHubAccess(token=token, expires_at="2099-01-01T00:00:00Z")
            sb.use_github(source)
            show("auth git", await sb.aexecute("git ls-remote https://github.com/unoplatform/studio.live HEAD", timeout=60))
            show("auth gh", await sb.aexecute("gh api repos/unoplatform/studio.live --jq .private", timeout=60))
            show("token on disk?", await sb.aexecute("grep -rl x-access-token ~ /etc 2>/dev/null | head -3; git config --global --list | grep -i extraheader || echo none-in-gitconfig"))
        subprocess.run(["docker", "stop", "-t", "1", sb.id], check=True, capture_output=True)
        again = await create_docker_sandbox(sb.id)
        show("after restart", await again.aexecute("cat /tmp/qa/deep/a.txt"))
    finally:
        subprocess.run(["docker", "rm", "-f", sb.id], capture_output=True)
    try:
        await create_docker_sandbox(sb.id)
        print("GONE NOT RAISED")
    except SandboxGoneError as e:
        print("gone:", e)

asyncio.run(main())
