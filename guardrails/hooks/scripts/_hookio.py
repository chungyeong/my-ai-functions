#!/usr/bin/env python3
"""훅 공통 입력 처리 — 어떤 입력에도 죽지 않는다.

왜 필요한가: PreToolUse 훅이 0/2 아닌 코드로 죽으면 하니스는 그것을 도구 호출 실패로
처리한다. 즉 훅 하나의 크래시가 **모든 Bash/Write/Edit 을 막아 세션을 못 쓰게** 만든다.
실측으로 비정상 형태의 stdin(최상위 리스트, command 가 숫자/리스트, cwd 가 숫자,
edits 가 문자열)에서 7개 훅에 걸쳐 12건의 미포착 예외가 났다. 정상 스키마에서는
도달하지 않지만 방어 비용이 0에 가깝고 실패 대가가 세션 전체다.

원칙: 모르는 모양은 "판정 대상 아님"으로 취급한다(fail-open). 훅은 정보/확인 계층이지
입력 검증기가 아니다.
"""
import json
import sys


def read_event():
    """stdin 의 훅 이벤트를 dict 로. 어떤 실패든 빈 dict — 호출부는 그대로 진행하면 된다."""
    try:
        data = json.load(sys.stdin)
    except Exception:
        return {}
    return data if isinstance(data, dict) else {}


def tool_input(data):
    v = data.get("tool_input")
    return v if isinstance(v, dict) else {}


def as_text(value):
    """문자열이 아닌 값은 빈 문자열 — 숫자/리스트가 들어와도 정규식·토크나이저가 죽지 않는다."""
    return value if isinstance(value, str) else ""


def as_dicts(value):
    """리스트 안의 dict 만. MultiEdit 의 edits 가 문자열로 와도 안전하다."""
    if not isinstance(value, list):
        return []
    return [x for x in value if isinstance(x, dict)]
