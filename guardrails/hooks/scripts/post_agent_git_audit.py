#!/usr/bin/env python3
"""SubagentStop — 서브에이전트 종료 후 git 변화의 행위 기반 사후 감사 (H9).

사고 이력: 2026-06-22 ABIZP-1113 — "commit/push 안 함" 보고 후 서브에이전트가
dev-test에 commit+push → dev 자동 빌드 트리거. 메모리 규칙 "종료 후 항상
git status + git log로 사후 검증한다"를 기계화한 것.

D2 재설계 (기존 설계 결함 2건 수정):
1. plain stdout(print)은 SubagentStop 이벤트에서 debug log로만 가고 모델에는
   노출되지 않는다(공식 훅 계약 — stdout이 컨텍스트로 주입되는 이벤트는
   UserPromptSubmit·SessionStart뿐). hookSpecificOutput.additionalContext JSON으로
   출력해야 실제로 노출된다.
2. "미푸시 커밋이 존재하기만 하면" 발화하는 상태 기반 조건은 서브에이전트 종료마다
   반복 발화해 노이즈를 유발한다. record_agent_baseline.py(PreToolUse matcher Agent)가
   기록한 디스패치 시점 기준선과 비교해 **HEAD가 바뀌었거나 ahead가 증가한 경우에만**
   발화하는 행위 기반 조건으로 교체한다.

기준선 상태 파일이 없으면(기록 안 됨) 무조건 무음. 비-git·파싱 실패 전부 무음 exit 0.
발화 후에는 상태 파일을 현재 값으로 갱신해 같은 변화의 중복 보고를 막는다.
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


def load_baseline(path):
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return None


def save_baseline(path, state):
    try:
        with open(path, "w") as f:
            json.dump(state, f)
    except Exception:
        pass


def current_state(cwd):
    head = git(cwd, "rev-parse", "HEAD")
    ahead_out = git(cwd, "rev-list", "--count", "@{u}..HEAD")
    # F6: upstream 부재 시(ahead_out None) ahead=0으로 뭉개면 "미푸시 0건" 오표기 —
    # ahead=None을 유지해 emit()·비교식에서 upstream 없음으로 구분한다.
    ahead = int(ahead_out) if ahead_out and ahead_out.isdigit() else None
    return {"head": head, "ahead": ahead}


def emit(branch, new_commits, unpushed):
    if unpushed is None:
        unpushed_desc = "(upstream 없음)"
        hint = f"git log --oneline -{max(new_commits, 1)}"
    else:
        unpushed_desc = f"미푸시 {unpushed}건"
        hint = f"git log origin/{branch}..HEAD --oneline"
    payload = {
        "hookSpecificOutput": {
            "hookEventName": "SubagentStop",
            "additionalContext": (
                f"[guardrails] 서브에이전트 실행 중 git 변화 감지({branch}): "
                f"신규 커밋 {new_commits}건/{unpushed_desc} — 지시한 작업인지 확인: "
                f"{hint}"
            ),
        }
    }
    print(json.dumps(payload, ensure_ascii=False))


def main():
    data = read_event()
    session_id = as_text(data.get("session_id"))
    cwd = as_text(data.get("cwd")) or os.getcwd()
    if not session_id or not cwd:
        sys.exit(0)

    if git(cwd, "rev-parse", "--is-inside-work-tree") != "true":
        sys.exit(0)

    path = baseline_path(session_id, cwd)
    baseline = load_baseline(path)
    if baseline is None:
        sys.exit(0)

    current = current_state(cwd)
    baseline_ahead = baseline.get("ahead")
    head_changed = current["head"] != baseline.get("head")
    # F6: None→0 정규화는 비교 직전에만 적용 — current["ahead"]/baseline_ahead 원본은
    # emit()·save_baseline()에 None 그대로 전달해 upstream 없음 상태를 보존한다.
    ahead_increased = (current["ahead"] or 0) > (baseline_ahead or 0)

    if head_changed or ahead_increased:
        branch = git(cwd, "branch", "--show-current") or "?"
        new_commits = 0
        if head_changed and baseline.get("head"):
            count_out = git(cwd, "rev-list", "--count", f"{baseline['head']}..HEAD")
            new_commits = int(count_out) if count_out and count_out.isdigit() else 0
        emit(branch, new_commits, current["ahead"])
        save_baseline(path, current)

    sys.exit(0)


if __name__ == "__main__":
    main()
