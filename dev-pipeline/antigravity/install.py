#!/usr/bin/env python3
"""Install the shared dev-pipeline workflow for Antigravity App, CLI and IDE."""

import argparse
from contextlib import ExitStack
from pathlib import Path
from shutil import copy2
from tempfile import TemporaryDirectory


OWNER_HEADER = b"---\n# Managed by my-ai-functions/dev-pipeline\n"


def install(config):
    source = Path(__file__).resolve().parents[1]
    policy = (source / "hooks/constitution.md").read_text(encoding="utf-8").encode("utf-8")
    skill = (source / "skills/dev-pipeline/SKILL.md").read_text(encoding="utf-8").encode("utf-8")
    if not skill.startswith(OWNER_HEADER):
        raise ValueError("The shared skill is missing its installer ownership marker.")

    # Stage both files before activating the policy. The skill must exist first.
    files = [
        (config / "skills/dev-pipeline/SKILL.md", skill),
        (config / "rules/dev-pipeline.md", OWNER_HEADER + b"trigger: always_on\n---\n\n" + policy),
    ]
    for target, _ in files:
        if target.is_symlink() or (
            target.exists() and (not target.is_file() or not target.read_bytes().startswith(OWNER_HEADER))
        ):
            raise ValueError("Conflicting customization at %s. Move it before installing." % target)

    for target, _ in files:
        target.parent.mkdir(parents=True, exist_ok=True)

    with ExitStack() as stack:
        staged = []
        for target, content in files:
            directory = Path(stack.enter_context(
                TemporaryDirectory(prefix=".dev-pipeline-", dir=target.parent)
            ))
            pending = directory / "pending"
            pending.write_bytes(content)
            backup = None
            if target.exists():
                backup = directory / "previous"
                copy2(target, backup)
                pending.chmod(target.stat().st_mode & 0o777)
            staged.append((target, pending, backup))

        skill_target, skill_pending, previous_skill = staged[0]
        rule_target, rule_pending, _ = staged[1]
        skill_pending.replace(skill_target)
        try:
            rule_pending.replace(rule_target)
        except OSError:
            if previous_skill is None:
                skill_target.unlink()
            else:
                previous_skill.replace(skill_target)
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config-dir", type=Path, default=Path.home() / ".gemini/config")
    config = parser.parse_args().config_dir.expanduser()
    try:
        install(config)
    except (OSError, ValueError) as error:
        parser.exit(1, "%s\n" % error)
    print("Installed Antigravity rule and skill in %s" % config)


if __name__ == "__main__":
    main()
