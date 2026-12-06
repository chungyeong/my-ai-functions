#!/usr/bin/env python3
"""PreToolUse(matcher: Agent) — 서브에이전트 디스패치 시점 git 상태 기준선 기록 (H9 보조).

D2: post_agent_git_audit.py(SubagentStop)가 "서브에이전트 실행 중 무엇이 바뀌었는지"를
행위 기반으로 판단하려면 디스패치 시점 기준선이 필요하다. 이 훅이 최초 디스패치 시점의
{head, ahead}를 상태 파일에 기록한다.

- stdin JSON에서 session_id·cwd를 읽어 git repo이면 {head, ahead}를 상태 파일에 저장
  (`/tmp/guardrails-baseline-<session_id>-<cwd의 md5 8자>.json`).
- 상태 파일이 이미 있으면 갱신하지 않는다 — 같은 세션에서 서브에이전트가 여러 번
  순차 디스패치돼도 최초 디스패치 기준선을 유지한다.
- 실패(비-git, stdin 파싱 실패, session_id/cwd 누락 등)는 전부 무조건 exit 0
  (fail-open — 정보 제공형 훅이므로 디스패치를 절대 막지 않는다).
"""
import hashlib
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _hookio import as_dicts, as_text, read_event, tool_input  # noqa: E402

BASELINE_DIR = "/tmp"


def git(cwd, *args):
    try:
        out = subprocess.run(
            ["git", *args], cwd=cwd, capture_output=True, text=True, timeout=5
        )
        if out.returncode == 0:
            return out.stdout.strip()
    except Exception:
        pass
    return None


def baseline_path(session_id, cwd):
    digest = hashlib.md5(cwd.encode("utf-8")).hexdigest()[:8]
    return os.path.join(BASELINE_DIR, f"guardrails-baseline-{session_id}-{digest}.json")


def main():
    data = read_event()
    session_id = as_text(data.get("session_id"))
    cwd = as_text(data.get("cwd")) or os.getcwd()
    if not session_id or not cwd:
        sys.exit(0)

    if git(cwd, "rev-parse", "--is-inside-work-tree") != "true":
        sys.exit(0)

    path = baseline_path(session_id, cwd)
    if os.path.exists(path):
        sys.exit(0)

    head = git(cwd, "rev-parse", "HEAD")
    ahead_out = git(cwd, "rev-list", "--count", "@{u}..HEAD")
    ahead = int(ahead_out) if ahead_out and ahead_out.isdigit() else 0

    try:
        with open(path, "w") as f:
            json.dump({"head": head, "ahead": ahead}, f)
    except Exception:
        pass

    sys.exit(0)


if __name__ == "__main__":
    main()
