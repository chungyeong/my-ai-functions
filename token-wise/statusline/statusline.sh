#!/usr/bin/env bash
# token-wise statusline — 모델 · 컨텍스트 사용률 · 세션 비용 · 브랜치 상시 표시.
# 목적: /context·/usage를 거의 안 보는 습관(각 4회/5.5개월) 보완 — 세션을 끊을 타이밍과
# 모델 상태가 항상 눈에 보이게 한다.
# stdin: Claude Code statusline JSON. 키 결손·타입 변형(문자열/숫자/배열)·파손 입력
# 전부에서 크래시 없이 폴백해야 한다 (리뷰 발견 S1/S3 회귀 대상).
input=$(cat)
printf '%s' "$input" | python3 -c '
import json, os, subprocess, sys


def as_dict(v):
    return v if isinstance(v, dict) else {}


def first_num(*vals):
    for v in vals:
        if v is None:
            continue
        try:
            return float(v)
        except (TypeError, ValueError):
            continue
    return None


try:
    raw = json.load(sys.stdin)
except Exception:
    raw = None
d = as_dict(raw)

parts = []
try:
    model_raw = d.get("model")
    model = as_dict(model_raw)
    name = model.get("display_name") or model.get("id") or (model_raw if isinstance(model_raw, str) else "")
    if name:
        parts.append(str(name))

    cw = as_dict(d.get("context_window")) or as_dict(d.get("context"))
    used = first_num(cw.get("total_input_tokens"), cw.get("used_tokens"), cw.get("used"), cw.get("input_tokens"))
    mx = first_num(cw.get("context_window_size"), cw.get("max_tokens"), cw.get("max"), cw.get("size"))
    pct_direct = first_num(cw.get("used_percentage"))
    # 경고는 두 제약 중 먼저 걸리는 쪽이다.
    #  · pct >= 70   — 모델 컨텍스트 상한이 가깝다
    #  · used >= 압축창의 80% — 자동 압축이 임박했다
    # 압축창은 공식 변수 CLAUDE_CODE_AUTO_COMPACT_WINDOW 다(SessionStart 훅이 주입한다).
    # 이걸 읽어야 하는 이유가 공식 문서에 있다 — 그 변수를 설정하면 압축 임계가
    # statusline 의 used_percentage 와 분리되고, used_percentage 는 언제나 모델의
    # 전체 컨텍스트 창을 기준으로 한다. 즉 %만 보면 압축 임박을 볼 수 없다.
    # (이 블록은 python3 -c 의 홑따옴표 안이다 — 아포스트로피를 쓰면 셸이 문자열을
    #  닫아버리고 나머지가 셸 코드로 실행된다. 영문 소유격·축약형 금지.)
    # 표기는 지시가 아니라 상태다. 압축은 하니스가 자동으로 한다.
    # 발동 지점은 용량(_WINDOW) 자체가 아니라 용량 × %(_PCT_OVERRIDE) 다. 둘 다 읽는다.
    win = first_num(os.environ.get("CLAUDE_CODE_AUTO_COMPACT_WINDOW")) or 500000
    pct_env = first_num(os.environ.get("CLAUDE_AUTOCOMPACT_PCT_OVERRIDE"))
    trigger = win * ((pct_env if pct_env and 0 < pct_env <= 100 else 98) / 100)
    near = trigger * 0.8
    if used is not None and mx:
        pct = round(100 * used / mx)
        size = f"({round(used/1000)}k/{round(mx/1000)}k)"
        if pct >= 70 or used >= near:
            parts.append(f"ctx {pct}% ⚠압축임박 {size}")
        else:
            parts.append(f"ctx {pct}% {size}")
    elif used is not None:
        if used >= near:
            parts.append(f"ctx {round(used/1000)}k ⚠압축임박")
        else:
            parts.append(f"ctx {round(used/1000)}k")
    elif pct_direct is not None:
        pct = round(pct_direct)
        if pct >= 70:
            parts.append(f"ctx {pct}% ⚠압축임박")
        else:
            parts.append(f"ctx {pct}%")

    cost = first_num(as_dict(d.get("cost")).get("total_cost_usd"))
    if cost is not None:
        parts.append(f"${cost:.2f}")

    ws_raw = d.get("workspace")
    ws = as_dict(ws_raw).get("current_dir") or (ws_raw if isinstance(ws_raw, str) else "") or d.get("cwd") or ""
    if isinstance(ws, str) and ws:
        seg = os.path.basename(ws.rstrip("/"))
        try:
            b = subprocess.run(["git", "-C", ws, "branch", "--show-current"],
                               capture_output=True, text=True, timeout=2)
            if b.returncode == 0 and b.stdout.strip():
                seg += " ⎇ " + b.stdout.strip()
        except Exception:
            pass
        if seg:
            parts.append(seg)
except Exception:
    pass

print(" | ".join(parts) if parts else "claude")
'
