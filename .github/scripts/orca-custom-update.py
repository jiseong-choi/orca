"""Advance the custom branch to the latest stable Orca release."""
import argparse
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

UPSTREAM = "stablyai/orca"
BASE_FILE = "orca-custom/base.json"
WORKFLOWS = ".github/workflows"


def run(*args, env=None, stdin=None):
    return subprocess.check_output(args, env=env, input=stdin, text=True).strip()


def git(*args, **kwargs):
    return run("git", *args, **kwargs)


def version(tag):
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError(f"Unexpected Orca version: {tag}")
    return tuple(map(int, tag[1:].split(".")))


def merge(head, base, updated):
    # Keep workflow definitions fixed so the repository-scoped token can push.
    workflow_tree = git("rev-parse", f"{head}:{WORKFLOWS}")
    with tempfile.TemporaryDirectory() as tmp:
        env = {**os.environ, "GIT_INDEX_FILE": str(Path(tmp) / "index")}

        def normalize(revision):
            git("read-tree", revision, env=env)
            git("rm", "-rf", "--cached", "--ignore-unmatch", "--", WORKFLOWS, env=env)
            git("read-tree", f"--prefix={WORKFLOWS}/", workflow_tree, env=env)
            return git("commit-tree", git("write-tree", env=env), "-m", "Normalize upstream workflows")

        old_base = normalize(base["commit"])
        new_base = normalize(updated["commit"])
        try:
            tree = git("merge-tree", "--write-tree", f"--merge-base={old_base}", head, new_base)
        except subprocess.CalledProcessError as exc:
            raise RuntimeError(f"Upstream merge failed:\n{exc.output}") from exc
        git("read-tree", tree, env=env)
        blob = git("hash-object", "-w", "--stdin", stdin=json.dumps(updated, indent=2) + "\n")
        git("update-index", "--add", "--cacheinfo", f"100644,{blob},{BASE_FILE}", env=env)
        return git("write-tree", env=env)


def advance(head, base, release, upstream):
    tag = release["tag_name"]
    if version(tag) <= version(base["tag"]):
        return head, base["tag"]
    if release["draft"] or release["prerelease"]:
        raise ValueError(f"Expected a stable release: {tag}")
    name = f"Orca-{tag[1:]}-arm64-mac.zip"
    asset = next(asset for asset in release["assets"] if asset["name"] == name)
    match = re.fullmatch(r"sha256:([0-9a-f]{64})", asset["digest"] or "")
    if not match:
        raise ValueError(f"Missing SHA-256 digest for {name}")
    git("fetch", "--no-tags", "--depth=1", upstream, f"refs/tags/{tag}")
    revision = git("rev-parse", "FETCH_HEAD^{commit}")
    git("fetch", "--no-tags", "--depth=1", upstream, base["commit"])
    tree = merge(head, base, {"tag": tag, "commit": revision, "sha256": match[1]})
    if git("rev-parse", f"{tree}:{WORKFLOWS}") != git("rev-parse", f"{head}:{WORKFLOWS}"):
        raise RuntimeError("Custom workflow definitions changed")
    commit = git("commit-tree", tree, "-p", head, "-m", f"Update Orca Custom to {tag}")
    git("push", "origin", f"{commit}:refs/heads/custom")
    return commit, tag


def is_published(repository, tag, revision):
    result = subprocess.run(
        ["gh", "api", f"repos/{repository}/releases/tags/{tag}"],
        capture_output=True,
        text=True,
    )
    if result.returncode:
        if "(HTTP 404)" in result.stderr:
            return False
        raise RuntimeError(result.stderr.strip())
    release = json.loads(result.stdout)
    if release["draft"] or release["prerelease"] or release["target_commitish"] != revision:
        raise RuntimeError(f"Unexpected release metadata for {tag}")
    if not any(
        asset["name"] == "Orca-Custom-arm64.zip" and asset["state"] == "uploaded"
        for asset in release["assets"]
    ):
        raise RuntimeError(f"Missing Apple Silicon archive for {tag}")
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify-current", action="store_true")
    parser.add_argument("--use-current-base", action="store_true")
    args = parser.parse_args()
    git("fetch", "--no-tags", "--depth=1", "origin", "refs/heads/custom")
    head = git("rev-parse", "FETCH_HEAD")
    base = json.loads(git("show", f"{head}:{BASE_FILE}"))
    revision, tag = head, base["tag"]
    if not args.use_current_base:
        release = json.loads(run("gh", "api", f"repos/{UPSTREAM}/releases/latest"))
        print(f"Official release: {release['tag_name']}")
        revision, tag = advance(head, base, release, f"https://github.com/{UPSTREAM}.git")
    version(tag)
    published = is_published(os.environ["GITHUB_REPOSITORY"], f"custom-{tag}-{revision[:12]}", revision)
    print(f"Custom base: {tag}; already published: {published}")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print(f"revision={revision}", f"version={tag}", f"build={str(not published or args.verify_current).lower()}", sep="\n", file=output)


if __name__ == "__main__":
    main()
