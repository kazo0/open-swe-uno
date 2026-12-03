import base64
from datetime import UTC, datetime, timedelta

from openswe.github.sandbox_access import SandboxGitHubAccess
from openswe.sandboxes.providers.docker import DockerSandbox


async def test_github_token_is_reminted_only_near_expiry() -> None:
    expiries = [timedelta(minutes=2), timedelta(hours=1)]
    minted: list[str] = []

    async def source() -> SandboxGitHubAccess:
        token = f"token-{len(minted)}"
        minted.append(token)
        expires_at = datetime.now(UTC) + expiries[min(len(minted) - 1, 1)]
        return SandboxGitHubAccess(token=token, expires_at=expires_at.isoformat())

    sandbox = DockerSandbox("openswe-test")
    sandbox.use_github(source)

    first = await sandbox._github_env()
    second = await sandbox._github_env()
    third = await sandbox._github_env()

    assert minted == ["token-0", "token-1"]
    assert first["GH_TOKEN"] == "token-0"
    assert second["GH_TOKEN"] == third["GH_TOKEN"] == "token-1"
    basic = base64.b64encode(b"x-access-token:token-1").decode()
    assert third["GIT_CONFIG_VALUE_0"] == f"Authorization: Basic {basic}"
