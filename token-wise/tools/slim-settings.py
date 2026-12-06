#!/usr/bin/env python3
"""프로필 settings.json 에 고정 컨텍스트 축소 설정을 적용한다.

두 항목을 다룬다:
  1) 최상위 `"enableArtifact": false` — Artifact 도구 정의(38,645자 실측) 제거
  2) `env.ENABLE_TOOL_SEARCH = "true"` — MCP 도구 정의 지연 로딩(필요 시 검색)

기본은 둘 다 적용하며, `--artifact-only` / `--tool-search-only` 로 한 항목만 선택할 수 있다.
이미 적용된 항목(`enableArtifact: false` 또는 폐기 키 `disableArtifact: true`,
`ENABLE_TOOL_SEARCH` 가 `"true"`·`"auto"`·`"auto:<N>"`)은 건드리지 않는다.

사용:
    python3 slim-settings.py [PROFILE_DIR] [--artifact-only | --tool-search-only]           미리보기
    python3 slim-settings.py [PROFILE_DIR] [--artifact-only | --tool-search-only] --apply   적용

PROFILE_DIR 생략 시 $CLAUDE_CONFIG_DIR, 없으면 ~/.claude.
오류는 stderr + exit 1. 출력에는 경로와 대상 키 값만 싣고 다른 env 값은 절대 출력하지 않는다.
"""
import argparse
import json
import os
import re
import stat
import sys
import time

KEY = "enableArtifact"
DEPRECATED_KEY = "disableArtifact"
TS_KEY = "ENABLE_TOOL_SEARCH"
TS_ENABLED_RE = re.compile(r"^(?:true|auto(?::\d+)?)$")


def profile_dir(arg):
    """인자 > $CLAUDE_CONFIG_DIR(비어 있지 않을 때) > ~/.claude."""
    if arg is not None:
        return os.path.expanduser(arg)
    d = os.environ.get("CLAUDE_CONFIG_DIR")
    return os.path.expanduser(d) if d else os.path.expanduser("~/.claude")


def backup_path(path):
    """덮어쓰지 않는 백업 이름: -<날짜> → -<날짜>-<시각> → -<날짜>-<시각>-N."""
    base = "%s.bak-%s" % (path, time.strftime("%Y%m%d"))
    if not os.path.exists(base):
        return base
    base = "%s-%s" % (base, time.strftime("%H%M%S"))
    if not os.path.exists(base):
        return base
    n = 1
    while os.path.exists("%s-%d" % (base, n)):
        n += 1
    return "%s-%d" % (base, n)


def reject_constant(name):
    """NaN·Infinity 는 JSON 표준에 없다. 파이썬은 읽고 쓰지만 Claude Code 는 그 파일을 못 읽는다."""
    raise ValueError("JSON 표준에 없는 값 %s" % name)


def fail(msg):
    print(msg, file=sys.stderr)
    return 1


def artifact_is_off(data):
    return data.get(KEY) is False or data.get(DEPRECATED_KEY) is True


def tool_search_is_on(env):
    val = env.get(TS_KEY) if isinstance(env, dict) else None
    return isinstance(val, str) and bool(TS_ENABLED_RE.match(val))


def main():
    ap = argparse.ArgumentParser(description="settings.json 에 고정 컨텍스트 축소 설정(enableArtifact / ENABLE_TOOL_SEARCH)을 적용한다.")
    ap.add_argument("profile_dir", nargs="?", help="프로필 폴더 (기본 $CLAUDE_CONFIG_DIR, 없으면 ~/.claude)")
    ap.add_argument("--apply", action="store_true", help="실제로 쓴다 (없으면 미리보기)")
    grp = ap.add_mutually_exclusive_group()
    grp.add_argument("--artifact-only", action="store_true", help="enableArtifact: false 만 적용")
    grp.add_argument("--tool-search-only", action="store_true", help="env.ENABLE_TOOL_SEARCH=true 만 적용")
    args = ap.parse_args()

    if args.profile_dir == "":
        return fail("프로필 경로가 빈 문자열이다 — 생략하려면 인자를 아예 주지 마라")
    prof = profile_dir(args.profile_dir)
    if not os.path.isdir(prof):
        return fail("프로필 폴더가 없다: %s" % prof)
    path = os.path.join(prof, "settings.json")

    exists = os.path.exists(path)
    if exists:
        try:
            with open(path, encoding="utf-8") as fh:
                data = json.load(fh, parse_constant=reject_constant)
        except (OSError, ValueError) as e:
            return fail("%s 를 읽거나 파싱하지 못했다 — 건드리지 않는다: %s" % (path, e))
        if not isinstance(data, dict):
            return fail("%s 의 최상위가 객체가 아니다 — 건드리지 않는다" % path)
    else:
        data = {}

    want_artifact = not args.tool_search_only
    want_ts = not args.artifact_only

    if want_ts and "env" in data and not isinstance(data["env"], dict):
        return fail("%s 의 env 가 객체가 아니다 — 건드리지 않는다" % path)

    changes = []
    apply_artifact = False
    apply_ts = False

    if want_artifact and not artifact_is_off(data):
        current = json.dumps(data[KEY], ensure_ascii=False) if KEY in data else "(없음)"
        changes.append("%s: %s → false" % (KEY, current))
        apply_artifact = True

    env = data.get("env") if isinstance(data.get("env"), dict) else {}
    if want_ts and not tool_search_is_on(env):
        current_ts = json.dumps(env[TS_KEY], ensure_ascii=False) if TS_KEY in env else "(없음)"
        changes.append("env.%s: %s → \"true\"" % (TS_KEY, current_ts))
        apply_ts = True

    if not changes:
        print("이미 적용돼 있다 (%s) — 바꿀 것이 없다." % path)
        return 0

    summary = ", ".join(changes)
    if not args.apply:
        print("[미리보기] %s" % summary)
        if exists:
            print("대상: %s" % path)
        else:
            print("대상: %s (파일이 없어 새로 만든다)" % path)
        print("적용하려면 --apply 를 붙여 다시 실행하라. 지금은 아무것도 쓰지 않았다.")
        return 0

    if apply_artifact:
        data[KEY] = False
    if apply_ts:
        if "env" not in data:
            data["env"] = {}
        data["env"][TS_KEY] = "true"

    try:
        out = (json.dumps(data, ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode("utf-8")
    except ValueError as e:
        return fail("%s 를 JSON 으로 다시 쓸 수 없다 — 건드리지 않는다: %s" % (path, e))

    target = os.path.realpath(path)
    bak = None
    tmp = None
    try:
        mode = stat.S_IMODE(os.stat(target).st_mode) if exists else None
        if exists:
            with open(path, "rb") as src:
                blob = src.read()
            bak = backup_path(path)
            fd = os.open(bak, os.O_WRONLY | os.O_CREAT | os.O_EXCL, mode)
            with os.fdopen(fd, "wb") as dst:
                dst.write(blob)
            os.chmod(bak, mode)
        tmp = "%s.tw-tmp.%d" % (target, os.getpid())
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o666 if mode is None else mode)
        with os.fdopen(fd, "wb") as fh:
            fh.write(out)
            fh.flush()
            os.fsync(fh.fileno())
        if mode is not None:
            os.chmod(tmp, mode)
        with open(tmp, encoding="utf-8") as fh:
            json.load(fh, parse_constant=reject_constant)
        os.replace(tmp, target)
    except (OSError, ValueError) as e:
        if tmp is not None:
            try:
                os.unlink(tmp)
            except FileNotFoundError:
                pass
            except OSError as e2:
                print("임시 파일을 지우지 못했다: %s (%s)" % (tmp, e2), file=sys.stderr)
        return fail("%s 에 쓰지 못했다: %s" % (path, e))

    print("적용했다: %s" % summary)
    print("설정: %s" % path)
    if os.path.islink(path):
        print("실제 파일: %s (설정이 심볼릭 링크다)" % target)
    if bak:
        print("백업: %s" % bak)
    print("다음 세션부터 적용된다.")
    print("되돌리려면 해당 키를 지우거나 백업으로 복원하라.")
    if apply_artifact:
        print("참고: 헤드리스 `claude -p` 세션에는 Artifact 정의가 애초에 없어 그것으로는 검증할 수 없다.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
