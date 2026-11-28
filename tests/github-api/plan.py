#!/usr/bin/env python3
"""Plan the org root with the real provider and a loopback GitHub API."""

import json
import os
import shutil
import subprocess
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread


ROOT = Path(__file__).resolve().parents[2] / "terraform" / "org"
ORG = "example-org"
REPO = "acme-api"
REPO_ID = 43821
ORG_PATH = f"/api/v3/orgs/{ORG}"
REPO_PATH = f"/api/v3/repos/{ORG}/{REPO}"
TOKEN = "fixture-token"


class GitHubStub(BaseHTTPRequestHandler):
    def log_request(self, code="-", size="-"):
        self.server.requests.append((self.command, self.path))

    def do_GET(self):
        if self.path not in (ORG_PATH, REPO_PATH) or self.headers.get("Authorization") != f"Bearer {TOKEN}":
            self.send_error(400, "Unexpected GitHub API request")
            return

        status = 200 if self.path == ORG_PATH else self.server.repo_status
        if self.path == ORG_PATH:
            reply = {"login": ORG, "id": 93420, "type": "Organization"}
        elif status == 200:
            reply = {
                "id": REPO_ID,
                "name": REPO,
                "full_name": f"{ORG}/{REPO}",
                "private": True,
                "visibility": "private",
            }
        else:
            reply = {"message": {403: "Resource not accessible by integration", 404: "Not Found"}[status]}
        body = json.dumps(reply).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def run(*args, cwd, env, check=True):
    result = subprocess.run(args, cwd=cwd, env=env, capture_output=True, text=True, timeout=120)
    if check and result.returncode != 0:
        raise SystemExit(result.stdout + result.stderr)
    return result


def check_plan(server, directory, env, status, expected_error=None):
    server.repo_status = status
    server.requests = []
    plan_file = directory / "org.tfplan"
    plan_file.unlink(missing_ok=True)
    result = run(
        "terraform", "plan", "-input=false", "-no-color", f"-out={plan_file.name}",
        f"-var=organization={ORG}", "-var=data_dir=fixture",
        cwd=directory, env=env, check=False,
    )
    if set(server.requests) != {("GET", ORG_PATH), ("GET", REPO_PATH)}:
        raise SystemExit(f"HTTP {status}: unexpected requests {server.requests}\n{result.stdout}{result.stderr}")

    if expected_error:
        if result.returncode != 1 or expected_error not in result.stderr:
            raise SystemExit(
                f"HTTP {status}: expected {expected_error!r}, exit {result.returncode}\n"
                f"{result.stdout}{result.stderr}"
            )
        print(f"HTTP {status}: org plan refuses an unreadable repository")
        return

    if result.returncode != 0:
        raise SystemExit(result.stdout + result.stderr)
    plan = run("terraform", "show", "-json", plan_file.name, cwd=directory, env=env)
    resources = json.loads(plan.stdout)["planned_values"]["root_module"]["resources"]
    permissions = next(
        item["values"] for item in resources
        if item["address"] == "github_actions_organization_permissions.this[0]"
    )
    if permissions["enabled_repositories_config"] != [{"repository_ids": [REPO_ID]}]:
        raise SystemExit(f"HTTP {status}: expected selected repository ID {REPO_ID}, got {permissions}")
    print(f"HTTP {status}: org plan uses the repository ID returned by GitHub")


def main():
    with TemporaryDirectory(prefix="github-api-plan-") as temp:
        directory = Path(temp)
        # Copy source files from the root without local backend, overrides, state or credentials.
        tracked = run("git", "ls-files", "-z", "--", "*.tf", cwd=ROOT, env=os.environ)
        for name in tracked.stdout.split("\0"):
            if name and Path(name).parent == Path("."):
                shutil.copy2(ROOT / name, directory)
        shutil.copy2(ROOT / ".terraform.lock.hcl", directory)
        shutil.copytree(ROOT / "tests" / "fixtures" / "roles-and-actions", directory / "fixture")

        # Registry installation can use the caller's provider mirror/cache. Plans use an empty CLI config
        # and omit inherited GitHub credentials, Terraform arguments and variables.
        env = {key: value for key, value in os.environ.items() if not key.startswith(("GITHUB_", "TF_", "GH_"))}
        env["CHECKPOINT_DISABLE"] = "1"
        init_env = env | {
            key: os.environ[key] for key in ("TF_CLI_CONFIG_FILE", "TF_PLUGIN_CACHE_DIR") if key in os.environ
        }
        run("terraform", "init", "-backend=false", "-input=false", "-no-color", "-lockfile=readonly",
            cwd=directory, env=init_env)
        cli_config = directory / "terraform.rc"
        cli_config.touch()
        env["TF_CLI_CONFIG_FILE"] = str(cli_config)

        with HTTPServer(("127.0.0.1", 0), GitHubStub) as server:
            env["GITHUB_BASE_URL"] = f"http://127.0.0.1:{server.server_port}/api/v3/"
            env["GITHUB_TOKEN"] = TOKEN
            thread = Thread(target=server.serve_forever)
            thread.start()
            try:
                check_plan(server, directory, env, 200)
                check_plan(server, directory, env, 403, "Resource not accessible by integration")
                check_plan(server, directory, env, 404, "Null value found in list")
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    main()
