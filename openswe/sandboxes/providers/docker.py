"""One container per thread on the server's own Docker Engine.

Commands run with ``docker exec``. The container gets only the server variables
named in ``DOCKER_SANDBOX_ENV``; its GitHub token rides each command's
environment instead of the container's disk, so it can be refreshed mid-run.
"""

import asyncio
import base64
import os
import shlex
import uuid
from collections.abc import Awaitable, Callable
from datetime import UTC, datetime

from deepagents.backends.protocol import (
    ExecuteResponse,
    FileDownloadResponse,
    FileOperationError,
    FileUploadResponse,
)
from deepagents.backends.sandbox import BaseSandbox

from openswe.config import ENV
from openswe.github.proxy import PROXY_TOKEN_FALLBACK_TTL, PROXY_TOKEN_REFRESH_WINDOW
from openswe.github.sandbox_access import SandboxGitHubAccess
from openswe.sandboxes.providers.registry import SandboxGoneError

SANDBOX_LABEL = "openswe.sandbox"
DEFAULT_EXECUTE_TIMEOUT_SECONDS = 300
_FILE_TIMEOUT_SECONDS = 120
_CLIENT_GRACE_SECONDS = 30
_IMAGE_PULL_TIMEOUT_SECONDS = 1800
_SYNC_UNSUPPORTED = "DockerSandbox is async-only; use the a-prefixed method instead."

GitHubAccessSource = Callable[[], Awaitable[SandboxGitHubAccess]]


async def _docker(
    *args: str,
    stdin: bytes | None = None,
    env: dict[str, str] | None = None,
    timeout: float = _FILE_TIMEOUT_SECONDS,
) -> tuple[int, bytes]:
    """Run the docker CLI; returns its exit code and combined output."""
    process = await asyncio.create_subprocess_exec(
        "docker",
        *args,
        stdin=asyncio.subprocess.PIPE if stdin is not None else asyncio.subprocess.DEVNULL,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.STDOUT,
        # Values reach the container only through `--env NAME`, never argv, so
        # they stay out of the host's process list.
        env={**os.environ, **env} if env else None,
    )
    try:
        output, _ = await asyncio.wait_for(process.communicate(stdin), timeout)
    except TimeoutError:
        process.kill()
        await process.wait()
        raise
    # ponytail: output is buffered whole; stream with a cap if a command's output outgrows memory.
    return process.returncode or 0, output


async def _start(container: str) -> None:
    exit_code, output = await _docker("container", "start", container)
    if exit_code != 0:
        raise RuntimeError(output.decode(errors="replace").strip())


def _file_error(output: bytes) -> FileOperationError:
    text = output.decode(errors="replace")
    if "No such file" in text:
        return "file_not_found"
    if "Permission denied" in text:
        return "permission_denied"
    if "Is a directory" in text:
        return "is_directory"
    return "invalid_path"


class DockerSandbox(BaseSandbox):
    def __init__(self, container: str) -> None:
        self._container = container
        self._github: GitHubAccessSource | None = None
        self._access: SandboxGitHubAccess | None = None
        self._minted_at = datetime.min.replace(tzinfo=UTC)
        self._mint_lock = asyncio.Lock()

    @property
    def id(self) -> str:
        return self._container

    def use_github(self, source: GitHubAccessSource) -> None:
        """Mint this run's GitHub token from ``source``, again whenever it nears expiry."""
        self._github = source
        self._access = None

    async def _github_env(self) -> dict[str, str]:
        if self._github is None:
            return {}
        async with self._mint_lock:
            if self._access is None or self._token_expiring():
                self._access = await self._github()
                self._minted_at = datetime.now(UTC)
            token = self._access.token
        if not token:
            return {}
        basic = base64.b64encode(f"x-access-token:{token}".encode()).decode()
        # An extra header, not a credential helper: images such as studio.live's
        # dev container wrap git with `-c credential.helper=`, which clears helpers.
        return {
            "GH_TOKEN": token,
            "GIT_CONFIG_COUNT": "1",
            "GIT_CONFIG_KEY_0": "http.https://github.com/.extraheader",
            "GIT_CONFIG_VALUE_0": f"Authorization: Basic {basic}",
        }

    def _token_expiring(self) -> bool:
        now = datetime.now(UTC)
        expires_at = self._access.expires_at if self._access else None
        if expires_at:
            expiry = datetime.fromisoformat(expires_at)
            if expiry.tzinfo is None:
                expiry = expiry.replace(tzinfo=UTC)
            return expiry - now <= PROXY_TOKEN_REFRESH_WINDOW
        return now - self._minted_at >= PROXY_TOKEN_FALLBACK_TTL

    async def _exec(
        self,
        *args: str,
        stdin: bytes | None = None,
        env: dict[str, str] | None = None,
        timeout: float = _FILE_TIMEOUT_SECONDS,
    ) -> tuple[int, bytes]:
        """``docker exec`` here, first restarting a container stopped under a live thread."""
        options = [f"--env={name}" for name in env or {}]
        if stdin is not None:
            options.append("--interactive")
        for attempt in range(2):
            exit_code, output = await _docker(
                "exec", *options, self._container, *args, stdin=stdin, env=env, timeout=timeout
            )
            if exit_code != 1 or not output.startswith(b"Error response from daemon"):
                break
            if b"No such container" in output:
                raise SandboxGoneError(f"Docker sandbox {self._container} no longer exists")
            if b"is not running" not in output or attempt:
                break
            await _start(self._container)
        return exit_code, output

    def execute(self, command: str, *, timeout: int | None = None) -> ExecuteResponse:
        raise NotImplementedError(_SYNC_UNSUPPORTED)

    async def aexecute(self, command: str, *, timeout: int | None = None) -> ExecuteResponse:
        seconds = timeout or DEFAULT_EXECUTE_TIMEOUT_SECONDS
        env = await self._github_env()
        # `timeout` inside the container: killing the docker client would leave
        # the command running there.
        try:
            exit_code, output = await self._exec(
                "timeout",
                "--kill-after=10",
                str(seconds),
                "bash",
                "-c",
                command,
                env=env,
                timeout=seconds + _CLIENT_GRACE_SECONDS,
            )
        except TimeoutError:
            exit_code, output = 124, b""
        text = output.decode(errors="replace")
        if exit_code == 124:
            text += f"\n[command timed out after {seconds}s]"
        return ExecuteResponse(output=text, exit_code=exit_code, truncated=False)

    def upload_files(self, files: list[tuple[str, bytes]]) -> list[FileUploadResponse]:
        raise NotImplementedError(_SYNC_UNSUPPORTED)

    async def aupload_files(self, files: list[tuple[str, bytes]]) -> list[FileUploadResponse]:
        responses = []
        for path, content in files:
            exit_code, output = await self._exec(
                "sh",
                "-c",
                'mkdir -p "$(dirname "$1")" && cat > "$1"',
                "sh",
                path,
                stdin=content,
            )
            error = None if exit_code == 0 else _file_error(output)
            responses.append(FileUploadResponse(path=path, error=error))
        return responses

    def download_files(self, paths: list[str]) -> list[FileDownloadResponse]:
        raise NotImplementedError(_SYNC_UNSUPPORTED)

    async def adownload_files(self, paths: list[str]) -> list[FileDownloadResponse]:
        responses = []
        for path in paths:
            exit_code, output = await self._exec("cat", "--", path)
            if exit_code == 0:
                responses.append(FileDownloadResponse(path=path, content=output, error=None))
            else:
                responses.append(
                    FileDownloadResponse(path=path, content=None, error=_file_error(output))
                )
        return responses


async def create_docker_sandbox(sandbox_id: str | None = None) -> DockerSandbox:
    """Start a container for a new thread, or reattach to (and restart) a thread's own."""
    if sandbox_id:
        exit_code, output = await _docker(
            "container", "inspect", "--format", "{{.State.Running}}", sandbox_id
        )
        if exit_code != 0:
            if b"No such" in output:
                raise SandboxGoneError(f"Docker sandbox {sandbox_id} no longer exists")
            raise RuntimeError(output.decode(errors="replace").strip())
        if output.strip() != b"true":
            await _start(sandbox_id)
        return DockerSandbox(sandbox_id)

    image = ENV.DOCKER_SANDBOX_IMAGE.optional()
    if not image:
        raise ValueError("DOCKER_SANDBOX_IMAGE environment variable is required")
    name = f"openswe-{uuid.uuid4().hex[:12]}"
    passed = ENV.DOCKER_SANDBOX_ENV.get_list()
    exit_code, output = await _docker(
        "run",
        "--detach",
        "--init",
        f"--name={name}",
        f"--label={SANDBOX_LABEL}=1",
        *(f"--env={variable}" for variable in passed),
        *shlex.split(ENV.DOCKER_SANDBOX_RUN_ARGS.get()),
        "--entrypoint=sleep",
        image,
        "infinity",
        timeout=_IMAGE_PULL_TIMEOUT_SECONDS,
    )
    if exit_code != 0:
        raise RuntimeError(output.decode(errors="replace").strip())
    return DockerSandbox(name)
