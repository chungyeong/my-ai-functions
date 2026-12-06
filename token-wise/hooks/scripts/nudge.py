#!/usr/bin/env python3
"""UserPromptSubmit — 프롬프트 패턴에 맞는 token-wise 커맨드를 한 줄로 넛지한다.

근거: 공식 훅 문서상 stdout이 컨텍스트로 주입되는 것이 보장되는 이벤트는
UserPromptSubmit·SessionStart뿐이다 (PreCompact 는 `decision: block` 만 지원하고
컨텍스트를 주입하지 못해 폐기됨).
슬래시 커맨드로 시작하는 프롬프트, 매치 없는 프롬프트, JSON 파싱 실패 등은
전부 무음 exit 0 (fail-open) — 훅이 세션을 방해해서는 안 된다.
최대 1개 제안만 출력한다.

컨텍스트 임계 넛지는 여기 없다. 한때 있었으나 지웠다 — 공식 변수
`CLAUDE_CODE_AUTO_COMPACT_WINDOW` 가 지시가 아니라 **실행**을 하고 서브에이전트에도
적용된다. SessionStart 훅(`ensure-compact-env.py`)이 그 값을 1회 주입하므로,
"compact 하라"고 말하는 것은 중복이자 소음이다.
"""
import json
import re
import sys

RULES = [
    (
        re.compile(r"커밋해|푸시해|커밋만"),
        "[token-wise] /cp — 게이트(정적분석·테스트·CHANGELOG) 내장 커밋·푸시 커맨드가 있습니다",
    ),
    (
        re.compile(r"확실하냐|확실해|검증했|제대로 했|제대로 되"),
        "[token-wise] /verify — 행동 계약표 기반 런타임 검증 커맨드가 있습니다",
    ),
]

CP_MESSAGE = RULES[0][1]

def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return

    if not isinstance(data, dict):
        return

    prompt = data.get("prompt")
    if not isinstance(prompt, str) or not prompt:
        return

    # 시스템 알림·리마인더가 UserPromptSubmit로 유입되는 경우 무음 (F5:
    # task-notification 본문이 사용자 프롬프트로 오인되어 재주입되는 것 방지)
    for marker in ("<task-notification>", "[SYSTEM NOTIFICATION", "<system-reminder>", "<local-command-stdout>"):
        if marker in prompt:
            return

    if prompt.startswith("/"):
        return

    # "커밋 푸시" 인접 구문만 매치 (리뷰 F2: "커밋 메시지에 푸시라고 써줘" 같은
    # 단순 동시 포함 오탐 방지 — 간격 6자 이내 + '푸시라(고)' 형태 제외)
    if re.search(r"커밋[\s\S]{0,6}?푸시(?!라)", prompt):
        print(CP_MESSAGE)
        return

    for pattern, message in RULES:
        if pattern.search(prompt):
            print(message)
            return


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
    sys.exit(0)
