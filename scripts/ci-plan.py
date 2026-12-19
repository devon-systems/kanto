"""Select cluster build targets whose outputs are missing from binary caches.

Each target evaluates to a content-addressed store path. If that output already
exists in Cachix or cache.nixos.org, an earlier build produced it and the build
job can skip. Lookup errors count as cache misses so an outage causes extra
builds rather than skipped ones.

When a pull request edits the workflow or this planner and every target is
cached, one representative target is still selected so the build job exercises
its setup.
"""

import argparse
import http.client
import json
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from http import HTTPStatus
from pathlib import Path, PurePosixPath
from typing import Literal

TargetKind = Literal["devshell", "nixos"]
PlanScope = Literal["all", "devshell", "nixos"]

# Keep devshell first so workflow-only edits exercise CI setup without pulling
# the full vermilion ROCm closure when all outputs are already cached.
TARGET_KINDS: tuple[TargetKind, ...] = ("devshell", "nixos")
PLAN_SCOPES: tuple[PlanScope, ...] = ("all", *TARGET_KINDS)

CACHES = (
    "https://alyraffauf.cachix.org",
    "https://cache.nixos.org",
)
ROCM_DRV_PATTERN = re.compile(
    r"/nix/store/[a-z0-9]+-(aotriton|rocm-merged|python3(?:\.[0-9]+)?-torch-[0-9]).*\.drv$"
)
LOOKUP_TIMEOUT_SECONDS = 10
LOOKUP_WORKERS = 16
# Cachix rejects urllib's default User-Agent.
USER_AGENT = "devon-systems-ci-plan"


@dataclass(frozen=True, slots=True)
class TargetDecision:
    kind: TargetKind
    name: str
    output_path: str
    should_build: bool
    reason: str


def _parse_target_map(label: str, raw: object) -> dict[str, str]:
    if not isinstance(raw, dict) or not all(
        isinstance(key, str) and isinstance(value, str) for key, value in raw.items()
    ):
        raise ValueError(f"Unexpected nix eval output for {label}: {raw!r}")
    return dict(sorted(raw.items()))


def evaluate_targets(scope: PlanScope) -> dict[TargetKind, dict[str, str]]:
    """Evaluate output paths for every target in the requested scope."""
    installable = ".#lib.ciTargets" if scope == "all" else f".#lib.ciTargets.{scope}"
    result = subprocess.run(
        [
            "nix",
            "eval",
            "--json",
            "--no-update-lock-file",
            installable,
        ],
        check=True,
        stdout=subprocess.PIPE,
        text=True,
    )
    raw = json.loads(result.stdout)
    if scope != "all":
        return {scope: _parse_target_map(scope, raw)}
    if not isinstance(raw, dict):
        raise TypeError(f"Unexpected nix eval output for all: {raw!r}")
    grouped: dict[TargetKind, dict[str, str]] = {}
    for kind in TARGET_KINDS:
        if kind not in raw:
            raise ValueError(f"Missing target group {kind!r} in ciTargets")
        grouped[kind] = _parse_target_map(kind, raw[kind])
    return grouped


def find_cache(output_path: str) -> str | None:
    """Return the cache hostname holding output_path, or None if missing.

    Lookup errors return None so cache outages never skip required builds.
    """
    digest = PurePosixPath(output_path).name.split("-", 1)[0]
    for cache in CACHES:
        request = urllib.request.Request(
            f"{cache}/{digest}.narinfo",
            headers={"User-Agent": USER_AGENT},
            method="HEAD",
        )
        try:
            with urllib.request.urlopen(request, timeout=LOOKUP_TIMEOUT_SECONDS):
                return urllib.parse.urlparse(cache).netloc
        except urllib.error.HTTPError as error:
            if error.code != HTTPStatus.NOT_FOUND:
                print(f"{cache}: HTTP {error.code} for {output_path}", file=sys.stderr)
        except (OSError, http.client.HTTPException) as error:
            print(f"{cache}: {error!r} for {output_path}", file=sys.stderr)
    return None


def workflow_files_changed(base: str, workflow: str) -> bool:
    """Return whether the workflow or this planner changed relative to base."""
    tracked = [workflow, "scripts/ci-plan.py"]
    changed = subprocess.run(
        ["git", "diff", "--name-only", "--no-renames", base, "HEAD", "--", *tracked],
        check=True,
        stdout=subprocess.PIPE,
        text=True,
    ).stdout.splitlines()
    return bool(changed)


def plan_targets(
    scope: PlanScope,
    *,
    base: str | None,
    workflow: str | None,
    force: bool,
) -> list[TargetDecision]:
    """Decide which targets need a build and why."""
    grouped = evaluate_targets(scope)
    entries = [
        (kind, name, output_path)
        for kind, targets in grouped.items()
        for name, output_path in targets.items()
    ]

    if force:
        return [
            TargetDecision(
                kind=kind,
                name=name,
                output_path=output_path,
                should_build=True,
                reason="forced",
            )
            for kind, name, output_path in entries
        ]

    output_paths = [output_path for _, _, output_path in entries]
    with ThreadPoolExecutor(LOOKUP_WORKERS) as pool:
        hits = list(pool.map(find_cache, output_paths))

    decisions = [
        TargetDecision(
            kind=kind,
            name=name,
            output_path=output_path,
            should_build=cache_host is None,
            reason="not cached" if cache_host is None else f"cached ({cache_host})",
        )
        for (kind, name, output_path), cache_host in zip(entries, hits, strict=True)
    ]

    if (
        decisions
        and all(not decision.should_build for decision in decisions)
        and base is not None
        and workflow is not None
        and workflow_files_changed(base, workflow)
    ):
        first = decisions[0]
        decisions[0] = TargetDecision(
            kind=first.kind,
            name=first.name,
            output_path=first.output_path,
            should_build=True,
            reason="workflow changed",
        )

    return decisions


def write_github_outputs(path: Path, decisions: list[TargetDecision]) -> None:
    """Append boolean build flags to GITHUB_OUTPUT."""
    lines = [
        f"{decision.name}={'true' if decision.should_build else 'false'}\n"
        for decision in decisions
    ]
    with path.open("a", encoding="utf-8") as handle:
        handle.writelines(lines)


def write_summary(path: Path, decisions: list[TargetDecision]) -> None:
    """Append a Markdown table of build decisions to GITHUB_STEP_SUMMARY."""
    rows = [
        "| Kind | Target | Action | Reason | Store path |\n",
        "| --- | --- | --- | --- | --- |\n",
    ]
    for decision in decisions:
        action = "build" if decision.should_build else "skip"
        store_name = PurePosixPath(decision.output_path).name
        rows.append(
            f"| `{decision.kind}` | `{decision.name}` | {action} | {decision.reason} | `{store_name}` |\n"
        )
    with path.open("a", encoding="utf-8") as handle:
        handle.writelines(rows)


def find_uncached_rocm_outputs(host: str) -> list[str]:
    """Return any heavy ROCm outputs in host's closure missing from binary caches."""
    drv_path = subprocess.run(
        [
            "nix",
            "eval",
            "--raw",
            "--no-update-lock-file",
            f".#nixosConfigurations.{host}.config.system.build.toplevel.drvPath",
        ],
        check=True,
        stdout=subprocess.PIPE,
        text=True,
    ).stdout.strip()
    requisites = subprocess.run(
        ["nix-store", "--query", "--requisites", drv_path],
        check=True,
        stdout=subprocess.PIPE,
        text=True,
    ).stdout.splitlines()
    matched_drvs = sorted(path for path in requisites if ROCM_DRV_PATTERN.search(path))
    if not matched_drvs:
        return []
    derivations = json.loads(
        subprocess.run(
            ["nix", "derivation", "show", *matched_drvs],
            check=True,
            stdout=subprocess.PIPE,
            text=True,
        ).stdout
    )
    # Newer Nix nests derivations under {"derivations": {...}}; older returns a flat map.
    drv_map = derivations.get("derivations", derivations)
    output_paths = sorted(
        {
            output["path"]
            for drv in drv_map.values()
            if isinstance(drv, dict)
            for output in drv.get("outputs", {}).values()
            if isinstance(output, dict) and isinstance(output.get("path"), str)
        }
    )
    with ThreadPoolExecutor(LOOKUP_WORKERS) as pool:
        hits = list(pool.map(find_cache, output_paths))
    return [
        path
        for path, cache_host in zip(output_paths, hits, strict=True)
        if cache_host is None
    ]


def main() -> None:
    """Evaluate targets, check binary caches, and emit workflow outputs."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scope", choices=PLAN_SCOPES)
    parser.add_argument("--base", help="Base commit SHA for a pull request")
    parser.add_argument("--workflow", help="Workflow file path for CI-change detection")
    parser.add_argument(
        "--force",
        action="store_true",
        help="Build every target regardless of cache status",
    )
    parser.add_argument(
        "--require-cached-rocm",
        action="store_true",
        help="Fail early if vermilion is scheduled to build with uncached ROCm closures",
    )
    parser.add_argument(
        "--github-output",
        type=Path,
        help="Path to GITHUB_OUTPUT for per-target boolean flags",
    )
    parser.add_argument(
        "--summary",
        type=Path,
        help="Path to GITHUB_STEP_SUMMARY for a Markdown table",
    )
    arguments = parser.parse_args()

    decisions = plan_targets(
        arguments.scope,
        base=arguments.base or None,
        workflow=arguments.workflow or None,
        force=arguments.force,
    )
    if arguments.github_output is not None:
        write_github_outputs(arguments.github_output, decisions)
    if arguments.summary is not None:
        write_summary(arguments.summary, decisions)

    payload = {
        decision.name: {
            "kind": decision.kind,
            "build": decision.should_build,
            "reason": decision.reason,
            "outPath": decision.output_path,
        }
        for decision in decisions
    }
    print(json.dumps(payload, indent=2))

    if arguments.require_cached_rocm and any(
        decision.name == "vermilion" and decision.should_build for decision in decisions
    ):
        uncached = find_uncached_rocm_outputs("vermilion")
        if uncached:
            listed = ", ".join(PurePosixPath(path).name for path in uncached)
            print(
                "::error title=ROCm stack is not in the binary cache::"
                f"This nixpkgs pin would compile uncached ROCm outputs ({listed}) on the runner. "
                "Those outputs have to come from cache.nixos.org or alyraffauf.cachix.org. "
                "Hydra needs about 5.5 hours for aotriton on a big-parallel builder, and "
                "rocm-merged, torch, and comfyui do not start until it finishes.",
                file=sys.stderr,
            )
            sys.exit(1)


if __name__ == "__main__":
    main()
