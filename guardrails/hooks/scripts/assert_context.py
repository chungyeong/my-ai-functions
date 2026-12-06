#!/usr/bin/env python3
"""PreToolUse(Bash|Edit|Write|MultiEdit) — 작업 컨텍스트 각인 (H-CTX).

사고 이력(usage insights 2026-07~08 실측):
- 엉뚱한 repo 편집: '~/.claude-lee' 힌트를 오독해 my-ai-functions를 편집(대상은 photo-record).
- 엉뚱한 브랜치 분석: weever 브랜치를 보고 "Custom Agent 미구현"이라 잘못 결론.
- 뒤진 base: master 대비 13커밋 뒤진 브랜치에 api-first 변경을 스테이징.
- 컨텍스트 오독: stale KUBECONFIG를 "클러스터 접근 불가"로 단정.

기존 훅(protect_branches·block_secrets)은 전부 "금지된 행위" 매칭이다. 위 사고들은
행위가 아니라 **대상**이 틀린 것이라 명령 문자열만 봐서는 판정 불가다. 이 훅은 판정하지
않고 "지금 어디에 서 있는지"를 모델 컨텍스트에 주입한다.

정책:
- git repo 안에서만 동작. 비-git cwd는 무음(측정된 사고가 전부 repo 안에서 발생).
- (repo, worktree 여부, branch, upstream ↓↑, kube-context) 튜플이 **직전 발화와 다를 때만** 발화.
  같으면 침묵 — Bash 호출이 세션당 수천 건이라 매번 찍으면 컨텍스트를 도로 잡아먹는다.
- 스로틀: 같은 cwd에서 THROTTLE초 안에 재호출되면 git 호출 없이 즉시 종료.
  cwd가 바뀌면 스로틀을 우회한다(repo 이동은 즉시 잡아야 하므로).
- behind가 임계 이상이면 경고 문구를 덧붙인다.
- 전부 fail-open(exit 0) — 정보 제공형 훅이라 도구 호출을 절대 막지 않는다.

오버라이드:
- GUARDRAILS_CTX_OFF=1        → 비활성
- GUARDRAILS_CTX_THROTTLE=<초> → 스로틀 (기본 5)
- GUARDRAILS_BEHIND_WARN=<n>  → behind 경고 임계 (기본 5, 0이면 경고 끔)
"""
import hashlib
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _hookio import as_dicts, as_text, read_event, tool_input  # noqa: E402
import time

STATE_DIR = "/tmp"
DEFAULT_THROTTLE = 5.0
DEFAULT_BEHIND_WARN = 5
CURRENT_CONTEXT_RE = re.compile(r"^current-context:\s*(.+?)\s*$")
KUBECONFIG_MAX_LINES = 5000


def env_num(name, default, cast):
    raw = os.environ.get(name, "").strip()
    if not raw:
        return default
    try:
        return cast(raw)
    except ValueError:
        return default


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


def state_path(session_id, cwd):
    key = session_id or hashlib.md5(cwd.encode("utf-8")).hexdigest()[:8]
    return os.path.join(STATE_DIR, f"guardrails-ctx-{key}.json")


def load_state(path):
    try:
        with open(path) as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def save_state(path, state):
    try:
        with open(path, "w") as f:
            json.dump(state, f)
    except Exception:
        pass


def kube_context(kubeconfig=None):
    """current-context 추출. `kubeconfig` 를 주면 그 경로(콜론 구분 가능)를,
    없으면 KUBECONFIG 환경변수 또는 ~/.kube/config 를 읽는다.

    B3: 명령이 `--kubeconfig` 나 인라인 `KUBECONFIG=` 로 클러스터를 고르면 앰비언트
    설정과 다른 클러스터다. 인자를 못 받으면 승인 문구가 **확신에 차서 틀린 클러스터를
    지목**하고, 그건 이 훅이 존재하는 이유(무엇을 승인하는지 보이게 한다)를 무너뜨린다.

    kubectl 서브프로세스를 띄우지 않는다 — 이 훅은 모든 Bash/Edit 호출에 걸리므로
    프로세스 생성 비용을 감당할 수 없다. current-context는 최상위 스칼라 키라
    컬럼 0 앵커 정규식으로 안전하게 읽힌다. 병합 규칙상 먼저 정의한 파일이 이긴다.
    """
    raw = (kubeconfig or os.environ.get("KUBECONFIG", "")).strip()
    paths = raw.split(os.pathsep) if raw else [os.path.expanduser("~/.kube/config")]
    for path in paths:
        path = path.strip()
        if not path or not os.path.isfile(path):
            continue
        try:
            with open(path, errors="replace") as f:
                for i, line in enumerate(f):
                    if i >= KUBECONFIG_MAX_LINES:
                        break
                    m = CURRENT_CONTEXT_RE.match(line)
                    if m:
                        value = m.group(1).strip().strip("\"'")
                        if value:
                            return value
        except Exception:
            continue
    return None


def upstream_gap(cwd):
    """(behind, ahead) — upstream 없으면 (None, None)."""
    out = git(cwd, "rev-list", "--left-right", "--count", "@{u}...HEAD")
    if not out:
        return None, None
    parts = out.split()
    if len(parts) != 2 or not all(p.isdigit() for p in parts):
        return None, None
    return int(parts[0]), int(parts[1])


def collect(cwd):
    """현재 컨텍스트 수집. git repo가 아니면 None."""
    toplevel = git(cwd, "rev-parse", "--show-toplevel")
    if not toplevel:
        return None

    git_dir = git(cwd, "rev-parse", "--absolute-git-dir")
    common_dir = git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir")
    linked_worktree = bool(git_dir and common_dir and git_dir != common_dir)

    branch = git(cwd, "branch", "--show-current")
    if not branch:
        short = git(cwd, "rev-parse", "--short", "HEAD")
        branch = f"detached@{short}" if short else "detached"

    behind, ahead = upstream_gap(cwd)
    return {
        "toplevel": toplevel,
        "repo": os.path.basename(toplevel),
        "worktree": linked_worktree,
        "branch": branch,
        "behind": behind,
        "ahead": ahead,
        "kube": kube_context(),
    }


def signature(ctx):
    # D5: basename만으로 식별하면 같은 이름의 다른 체크아웃(~/dev/api-first vs
    # ~/review/api-first)이 동일 시그니처가 되어 이동이 탐지되지 않는다. 표시는
    # basename으로 하되 식별은 전체 경로로 한다.
    return "|".join(
        str(ctx[k])
        for k in ("toplevel", "worktree", "branch", "behind", "ahead", "kube")
    )


def describe(ctx):
    parts = [ctx["repo"] + (" (worktree)" if ctx["worktree"] else ""), ctx["branch"]]
    if ctx["behind"] is None:
        parts.append("upstream 없음")
    else:
        parts.append(f"upstream ↓{ctx['behind']} ↑{ctx['ahead']}")
    if ctx["kube"]:
        parts.append(f"kube={ctx['kube']}")
    return " · ".join(parts)


def emit(ctx, prev_toplevel, behind_warn):
    text = f"[guardrails] 작업 컨텍스트: {describe(ctx)}"
    if prev_toplevel and prev_toplevel != ctx["toplevel"]:
        prev_name = os.path.basename(prev_toplevel)
        if prev_name == ctx["repo"]:
            text += (
                f" — 직전 작업 경로는 '{prev_toplevel}' 였다"
                " (이름은 같고 체크아웃이 다르다). 대상이 맞는지 확인"
            )
        else:
            text += f" — 직전 repo는 '{prev_name}'였다. 대상 repo가 맞는지 확인"
    if behind_warn and ctx["behind"] is not None and ctx["behind"] >= behind_warn:
        text += (
            f" — base보다 {ctx['behind']}커밋 뒤졌다."
            " 이 위에 쌓은 작업은 오래된 base 위에 놓인다."
            " rebase 하거나, 하지 않기로 했다면 그 판단을 보고에 한 줄로 남겨라"
        )
    payload = {
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "additionalContext": text,
        }
    }
    print(json.dumps(payload, ensure_ascii=False))


def main():
    if os.environ.get("GUARDRAILS_CTX_OFF", "").strip() == "1":
        sys.exit(0)

    data = read_event()
    cwd = as_text(data.get("cwd")) or os.getcwd()
    path = state_path(data.get("session_id"), cwd)
    state = load_state(path)
    now = time.time()

    throttle = env_num("GUARDRAILS_CTX_THROTTLE", DEFAULT_THROTTLE, float)
    # cwd가 같을 때만 스로틀 — repo 이동은 지연 없이 잡아야 한다.
    if state.get("cwd") == cwd and (now - state.get("checked_at", 0)) < throttle:
        sys.exit(0)

    ctx = collect(cwd)
    if ctx is None:
        # 비-git 디렉토리: 발화하지 않되, cwd를 기록해 복귀 시 재발화되게 둔다.
        save_state(path, {"cwd": cwd, "checked_at": now, "sig": state.get("sig"),
                          "toplevel": state.get("toplevel")})
        sys.exit(0)

    sig = signature(ctx)
    if sig == state.get("sig"):
        state.update({"cwd": cwd, "checked_at": now})
        save_state(path, state)
        sys.exit(0)

    emit(ctx, state.get("toplevel"), env_num("GUARDRAILS_BEHIND_WARN", DEFAULT_BEHIND_WARN, int))
    save_state(path, {"cwd": cwd, "checked_at": now, "sig": sig, "toplevel": ctx["toplevel"]})
    sys.exit(0)


if __name__ == "__main__":
    main()
