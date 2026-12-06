#!/usr/bin/env python3
"""Stop — API 계약 변경 시 짝 스펙 레포 미반영 경고 (H-SYNC).

사고 이력(usage insights 2026-07~08 실측):
- 서비스 레포의 REST 계약을 바꾸고 별도 api-first OpenAPI 스펙 레포를 빠뜨린 사례 최소 2건.
  매번 사용자가 'api-first 수정 했냐?'로 잡아냈다 — 즉 누락은 항상 사후에 발견됐다.

정책:
- 서비스 레포 작업 브랜치에 **계약 형태 파일** 변경이 있는데 짝 스펙 레포에는 아무 변경이
  없으면 세션 종료 시 1회 알린다.
- 짝 레포 경로가 설정되지 않으면 **무음** — 매핑을 추측하지 않는다. 프로젝트마다 다르고,
  틀린 경고는 진짜 경고까지 무시하게 만든다.
- 같은 계약 변경 집합에 대해 한 번만 발화(중복 방지). Stop 훅의 additionalContext는 모델을
  계속 돌리므로 재발화하면 루프가 된다. stop_hook_active도 존중한다.
- 전부 fail-open(exit 0).

설정:
- GUARDRAILS_SPEC_REPO=<스펙 레포 절대경로>   (미설정 시 이 훅은 아무 것도 하지 않는다)
- GUARDRAILS_CONTRACT_GLOBS=<콤마구분 fnmatch 패턴>  (기본값 아래 DEFAULT_GLOBS)
"""
import fnmatch
import hashlib
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _hookio import as_dicts, as_text, read_event, tool_input  # noqa: E402

STATE_DIR = "/tmp"
DEFAULT_GLOBS = [
    "*Controller.kt", "*Controller.java",
    "*Request.kt", "*Response.kt", "*Dto.kt",
    "*/api/*", "*/openapi/*",
    "openapi*.yaml", "openapi*.yml", "openapi*.json",
    "*/openapi*.yaml", "*/openapi*.yml", "*/openapi*.json",
    "swagger*.yaml", "swagger*.yml", "swagger*.json",
    "*.proto",
]


def git(cwd, *args):
    try:
        out = subprocess.run(
            ["git", *args], cwd=cwd, capture_output=True, text=True, timeout=10
        )
        if out.returncode == 0:
            return out.stdout
    except Exception:
        pass
    return None


def globs():
    raw = os.environ.get("GUARDRAILS_CONTRACT_GLOBS", "").strip()
    if raw:
        return [p.strip() for p in raw.split(",") if p.strip()]
    return DEFAULT_GLOBS


def dirty_paths(repo):
    """미커밋(스테이징·미스테이징·미추적) 변경 경로."""
    paths = set()
    # --untracked-files=all 필수: 기본값(normal)은 미추적 디렉토리를 'src/'로 접어버려
    # 새로 만든 컨트롤러 파일이 통째로 누락된다(계약 변경은 대개 신규 파일이다).
    # core.quotePath=false 필수: 기본값은 비ASCII 경로를 옥탈 이스케이프로 감싸 출력해
    # 경고 문구에 'src/\355\225\234...' 처럼 읽을 수 없는 경로가 찍힌다.
    porcelain = git(repo, "-c", "core.quotePath=false",
                    "status", "--porcelain", "--untracked-files=all")
    if not porcelain:
        return paths
    for line in porcelain.splitlines():
        if len(line) <= 3:
            continue
        # rename/copy는 "old -> new" 형태 — 양쪽 다 담는다.
        for part in line[3:].split(" -> "):
            part = part.strip().strip('"')
            if part:
                paths.add(part)
    return paths


def unpushed_paths(repo):
    """원격에 아직 올라가지 않은 커밋에서 변경된 경로.

    A1: `@{u}..HEAD` 만 쓰면 upstream 미설정 브랜치에서 git이 실패하고, git()이 이를
    삼켜 '변경 없음'이 된다. 새 feature 브랜치는 upstream이 없는 것이 정상이므로
    이 훅이 존재하는 바로 그 상황에서 아무 것도 못 잡는다. upstream이 없으면
    `HEAD --not --remotes`(어느 원격에도 없는 커밋)로 대체한다.
    원격 자체가 없으면 '미푸시'라는 개념이 성립하지 않으므로 빈 집합.
    """
    out = git(repo, "diff", "--name-only", "@{u}..HEAD")
    if out is None:
        if not (git(repo, "remote") or "").strip():
            return set()
        out = git(repo, "log", "--name-only", "--pretty=format:", "HEAD", "--not", "--remotes")
    return {p.strip() for p in (out or "").splitlines() if p.strip()}


def changed_paths(repo):
    """미커밋 + 미푸시 커밋에서 변경된 경로 집합."""
    return dirty_paths(repo) | unpushed_paths(repo)


def contract_hits(paths, patterns):
    hits = []
    for path in sorted(paths):
        if any(fnmatch.fnmatch(path, pat) for pat in patterns):
            hits.append(path)
    return hits


def spec_repo_touched(spec_repo, patterns):
    """스펙 레포에 **계약 파일** 변경(미커밋 또는 미푸시)이 있으면 True, 없으면 False.

    A2: 판정 불가(None)를 '변경 없음'과 같이 취급해 경고하면, 사용자가 실제로는 스펙
    레포를 고쳤는데도 매 세션 경고가 뜬다. 틀린 경고는 진짜 경고까지 무시하게 만든다.
    unpushed_paths가 upstream 유무와 무관하게 판정하므로 None은 '경로가 git repo가
    아님'(=설정 오류) 한 가지만 남는다 — 그건 별도 메시지로 알린다.

    B4: 반대로 '아무 경로나 더러우면 손댄 것'으로 보면 억제 조건이 사실상 "레포가
    조금이라도 지저분한가"가 된다. 실측: 스펙 레포에 macOS `.DS_Store` 하나만 있어도
    가드가 세션 내내 꺼졌다. 서비스 레포 쪽과 **같은 계약 글롭**으로 판정한다.
    """
    if git(spec_repo, "rev-parse", "--is-inside-work-tree") is None:
        return None  # 설정 오류 — 경로가 git repo가 아니다
    if contract_hits(dirty_paths(spec_repo), patterns):
        return True
    return bool(contract_hits(unpushed_paths(spec_repo), patterns))


def state_path(session_id, repo):
    key = session_id or hashlib.md5(repo.encode("utf-8")).hexdigest()[:8]
    return os.path.join(STATE_DIR, f"guardrails-sync-{key}.json")


def emit_context(text):
    payload = {
        "hookSpecificOutput": {
            "hookEventName": "Stop",
            "additionalContext": text,
        }
    }
    print(json.dumps(payload, ensure_ascii=False))


def emit_missing_sync(hits, spec_repo):
    shown = hits[:5]
    more = f" 외 {len(hits) - len(shown)}건" if len(hits) > len(shown) else ""
    emit_context(
        f"[guardrails] API 계약 파일이 변경됐는데 짝 스펙 레포는 변경 없음: "
        f"{', '.join(shown)}{more} — 스펙 레포({spec_repo})에 같은 계약 변경을 "
        f"반영하거나, 불필요하다면 그 이유를 보고에 한 줄로 남겨라. "
        f"(사람이 없는 실행이면 물어보지 말고 판단해서 보고에 적는다)"
    )


def emit_misconfigured(spec_repo):
    emit_context(
        f"[guardrails] GUARDRAILS_SPEC_REPO='{spec_repo}' 가 git 저장소가 아니다 — "
        f"계약 동기화 검사가 동작하지 않는다. 경로를 고치거나 환경변수를 제거하라."
    )


def main():
    spec_repo = os.environ.get("GUARDRAILS_SPEC_REPO", "").strip()
    if not spec_repo:
        sys.exit(0)
    spec_repo = os.path.expanduser(spec_repo)

    data = read_event()
    if data.get("stop_hook_active"):
        sys.exit(0)

    cwd = as_text(data.get("cwd")) or os.getcwd()
    toplevel = (git(cwd, "rev-parse", "--show-toplevel") or "").strip()
    if not toplevel:
        sys.exit(0)
    if os.path.realpath(toplevel) == os.path.realpath(spec_repo):
        sys.exit(0)  # 스펙 레포 자체에서 작업 중

    hits = contract_hits(changed_paths(toplevel), globs())
    if not hits:
        sys.exit(0)

    touched = spec_repo_touched(spec_repo, globs())
    if touched is True:
        sys.exit(0)

    path = state_path(data.get("session_id"), toplevel)
    fingerprint = hashlib.md5(
        ("misconfigured" if touched is None else "\n".join(hits)).encode("utf-8")
    ).hexdigest()
    try:
        with open(path) as f:
            if json.load(f).get("fingerprint") == fingerprint:
                sys.exit(0)
    except Exception:
        pass

    if touched is None:
        emit_misconfigured(spec_repo)
    else:
        emit_missing_sync(hits, spec_repo)
    try:
        with open(path, "w") as f:
            json.dump({"fingerprint": fingerprint}, f)
    except Exception:
        pass
    sys.exit(0)


if __name__ == "__main__":
    main()
