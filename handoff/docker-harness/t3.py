import asyncio, subprocess
from deepagents.middleware.skills import _alist_skills_with_errors
from openswe.sandboxes.paths import repo_skill_sources
from openswe.sandboxes.providers.docker import create_docker_sandbox
from openswe.sandboxes.providers.registry import SandboxGoneError

async def main():
    sb = await create_docker_sandbox()
    try:
        for src in repo_skill_sources("studio.live"):
            skills, error = await _alist_skills_with_errors(sb, src)
            print(src, "skills:", len(skills), "error:", error)
        subprocess.run(["docker", "stop", "-t", "1", sb.id], check=True, capture_output=True)
        r = await sb.aexecute("echo alive-after-stop")
        print("cached object after stop:", r.exit_code, r.output.strip())
        r = await sb.aexecute("sleep 30 & echo bg-returned", timeout=3)
        print("background child:", r.exit_code, r.output.strip())
    finally:
        subprocess.run(["docker", "rm", "-f", sb.id], capture_output=True)
    try:
        await sb.aexecute("true")
        print("GONE NOT RAISED")
    except SandboxGoneError as e:
        print("cached object after rm:", e)

asyncio.run(main())
