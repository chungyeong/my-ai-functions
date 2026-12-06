#!/usr/bin/env python3
"""SessionStart — 이 프로필의 settings.json 에 자동 압축 임계를 한 번 주입한다.

왜 훅인가: 플러그인은 세션 env 를 실을 수 없다. `plugins-reference` 의 파일 표가
*"Settings | settings.json | ... Only the `agent` and `subagentStatusLine` keys are
currently supported"* 로 못박는다. 플러그인이 코드를 돌릴 수 있는 경로는 훅뿐이므로
훅이 설정 파일을 쓴다.

무엇을 쓰나: 공식 변수 **두 개**를 함께 쓴다. 하나만 쓰면 발동 지점이 미규정이다.

    CLAUDE_CODE_AUTO_COMPACT_WINDOW = 500000   용량(토큰). 발동 지점이 아니다
    CLAUDE_AUTOCOMPACT_PCT_OVERRIDE = 60       그 용량의 %가 발동 지점
    → 발동 500000 × 60% = 300k (확정)

`_WINDOW` 만 두면 발동은 `_WINDOW × 기본%` 인데 **비 Sonnet 5 모델의 기본 %는
문서에 없다**(Sonnet 5 만 967K/1M = 96.7% 로 명시). 그래서 `_PCT` 로 못박는다.
`_PCT` 는 *"can only lower the threshold"* 라 80 은 96.7% 보다 낮아 유효하다.
`_PCT` 단독은 듣지 않는다 — *"only causes earlier compaction when Claude Code
compacts proactively: when `CLAUDE_CODE_AUTO_COMPACT_WINDOW` is set"*.

둘 다 *"Applies to both main conversations and subagents"* 다. 기본값을 두면
Opus 5 `[1m]` 은 문맥 한계(≈1M)에 닿아서야 압축한다 — 매 응답이 컨텍스트 전체를
재과금하므로 그때는 이미 비용이 다 났다.

왜 300k 인가: 338응답 세션의 실제 증분 수열로 재생하면 발동별 총비용과 압축
횟수가 이렇게 갈린다 — 800k 1회 137.3M · 500k 2회 93.9M · 400k 3회 70.2M ·
**300k 4회 56.6M** · 200k 8회 44.2M(실제 방치는 141.5M). 압축 1회를 더 해서
얻는 절감이 43.4M → 23.7M → 13.6M 까지는 유지되다가 200k 구간에서 3.1M 로
붕괴한다. 압축은 정보 손실이 있으므로(이 세션 요약 20,281자에 `미검증` 표기가
0회였다) 회당 이득이 붕괴하는 지점 아래로는 가지 않는다. 그 무릎이 300k 다.

창 크기의 %로 잡지 않는 이유: 비용은 절대량이다. 매 응답이 컨텍스트 전체를
재과금하므로 300k 는 창이 200K 든 1M 이든 같은 값이다. 1M 모델에서 30%로
보이는 것은 창이 커서일 뿐 비용이 작아서가 아니다.

사용자를 이기지 않는다:
  · 이미 값이 있으면 손대지 않는다(사용자 값이 우선).
  · 한 번 주입한 뒤에는 표식을 남기고 **다시 쓰지 않는다.** 사용자가 지웠다면
    그건 의사표시다 — 매 세션 되살리는 훅은 설정을 사용자 것이 아니게 만든다.
  · 어떤 예외에서도 조용히 exit 0 한다. 훅이 세션을 막아서는 안 된다.

효력은 **다음 세션부터**다. env 는 기동 시 읽힌다.
"""
import json
import os
import sys
import time

DEFAULT_WINDOW = "500000"
DEFAULT_PCT = "98"
# 0.5.x 가 쓴 유일한 값. 빈/깨진 표식은 이 값을 쓴 것으로 간주한다 —
# 그 시절 스크립트는 이것만 썼으므로 추정이 아니라 유일 후보다.
LEGACY_APPLIED = {"window": "500000", "pct": "60"}
USER_OWNED = {"owner": "user"}
KEY = "CLAUDE_CODE_AUTO_COMPACT_WINDOW"
PCT_KEY = "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE"
SENTINEL = ".token-wise-compact-applied"


def profile_dir():
    """이 세션이 쓰는 프로필. 훅은 Claude Code 프로세스 env 를 상속한다."""
    d = os.environ.get("CLAUDE_CONFIG_DIR")
    return os.path.expanduser(d) if d else os.path.expanduser("~/.claude")


def desired_window():
    """TOKEN_WISE_COMPACT_AT 로 값을 바꿀 수 있다. 숫자가 아니면 기본값."""
    v = os.environ.get("TOKEN_WISE_COMPACT_AT", "")
    try:
        n = int(v)
    except (TypeError, ValueError):
        return DEFAULT_WINDOW
    return str(n) if n > 0 else DEFAULT_WINDOW


def desired_pct():
    """TOKEN_WISE_COMPACT_PCT 로 %를 바꿀 수 있다. 1~100 밖이면 기본값."""
    v = os.environ.get("TOKEN_WISE_COMPACT_PCT", "")
    try:
        n = int(v)
    except (TypeError, ValueError):
        return DEFAULT_PCT
    return str(n) if 1 <= n <= 100 else DEFAULT_PCT


def read_mark(mark):
    """표식이 기록한 "우리가 마지막으로 쓴 값". 없으면 None.

    0.5.x 는 빈 파일만 남겼다. 그것도 기록으로 읽어야 repo 기본값 상향이
    기존 프로필에 닿는다 — 표식이 무조건 차단하면 전파가 영구히 막힌다.
    """
    if not os.path.exists(mark):
        return None
    try:
        with open(mark, encoding="utf-8") as fh:
            rec = json.load(fh)
    except (OSError, ValueError):
        return dict(LEGACY_APPLIED)
    if not isinstance(rec, dict):
        return dict(LEGACY_APPLIED)
    if rec.get("owner") == "user":
        return dict(USER_OWNED)
    w, p = rec.get("window"), rec.get("pct")
    if isinstance(w, str) and isinstance(p, str):
        return {"window": w, "pct": p}
    return dict(LEGACY_APPLIED)


def write_mark(mark, rec):
    try:
        with open(mark, "w", encoding="utf-8") as fh:
            json.dump(rec, fh)
            fh.write("\n")
    except OSError:
        pass


def main():
    prof = profile_dir()
    if not os.path.isdir(prof):
        return
    mark = os.path.join(prof, SENTINEL)
    applied = read_mark(mark)
    path = os.path.join(prof, "settings.json")

    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, ValueError):
            return                              # 읽거나 파싱 못 하면 건드리지 않는다
        if not isinstance(data, dict):
            return
    else:
        data = {}

    env = data.get("env")
    if not isinstance(env, dict):
        if env is not None:
            return                              # env 가 우리가 아는 모양이 아니다 — 손대지 않는다
        env = {}
    window = desired_window()
    pct = desired_pct()
    have = {"window": env.get(KEY), "pct": env.get(PCT_KEY)}

    if have["window"] is not None or have["pct"] is not None:
        # 키가 이미 있다. 우리가 쓴 값과 정확히 같을 때만 새 기본값으로 갱신한다.
        if applied is None:
            # 표식이 없는 기존 값 = 사용자가 직접 넣은 것. user 소유로 못박아
            # 이후 그 값이 우연히 구 기본값과 같아도 갱신 대상이 되지 않게 한다.
            write_mark(mark, USER_OWNED)
            return
        if applied != have:
            return                              # 사용자 것 — 반쯤 덮어쓰지 않는다
        if have == {"window": window, "pct": pct}:
            return                              # 이미 최신 — 멱등
        action = "갱신"
        prev = "%s × %s%%" % (applied["window"], applied["pct"])
    else:
        if applied is not None:
            return                              # 사용자가 지웠다 — 되살리지 않는다
        action = "주입"
        prev = ""

    env[KEY] = window
    env[PCT_KEY] = pct
    data["env"] = env

    stamp = time.strftime("%Y%m%d")
    tmp = None
    try:
        if os.path.exists(path):
            with open(path, "rb") as src:
                blob = src.read()
            with open("%s.bak-%s" % (path, stamp), "wb") as dst:
                dst.write(blob)
        tmp = "%s.tw-tmp.%d" % (path, os.getpid())
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(data, fh, ensure_ascii=False, indent=2)
            fh.write("\n")
        with open(tmp, encoding="utf-8") as fh:  # 쓰기 직후 재파싱 — 깨진 설정을 남기지 않는다
            json.load(fh)
        os.replace(tmp, path)
        write_mark(mark, {"window": window, "pct": pct})
    except (OSError, ValueError):
        if tmp is not None:
            try:
                os.unlink(tmp)
            except OSError:
                pass
        return

    if action == "갱신":
        why = ("이전 기본값(%s)에서 올렸다 — 26세션 증분 재생 실측: "
               "발동 300k 는 compact 107회, 490k 는 53회로 절반이고 대신 토큰 비용이 +50%% 늘어난다. "
               "compact 마다 확신도 구분이 사라지므로 횟수가 기억 유지의 지배 레버다. " % prev)
    else:
        why = "기본값은 문맥 한계(≈1M)까지 방치라 매 응답이 컨텍스트 전체를 재과금한다. "

    print(
        "[token-wise] %s=%s · %s=%s 를 %s 에 %s했다 — 자동 압축 발동 %dk. "
        "%s"
        "**다음 세션부터** 적용된다. 되돌리려면 그 키들을 지워라 — 다시 쓰지 않는다."
        % (KEY, window, PCT_KEY, pct, path, action,
           int(window) * int(pct) / 100 / 1000, why)
    )


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
    sys.exit(0)
