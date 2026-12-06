#!/usr/bin/env python3
"""테스트 스위트에서 **실행되지 않는 단언**을 정적으로 찾는다.

bash 는 정의되지 않은 명령을 표준에러에 한 줄 쓰고 그냥 계속 진행한다 — PASS 도
FAIL 도 늘지 않으므로 스위트는 초록으로 남는다. 실측: guardrails 스위트에서 단언 8개 중
6개가 헬퍼 정의보다 위에 놓여 한 번도 실행되지 않았고, 그 상태로 통과 보고가
나갔다. 같은 구멍이 이 스위트에도 있었다. `command_not_found_handle` 로는 못 막는다 —
bash 4.0 기능이고 macOS 는 3.2 다(실측: 이 머신 3.2.57 에서 발동 0회).

두 형태를 잡는다:
  1. 정의보다 앞선 최상위 호출 — 원래 결함
  2. 정의된 이름의 근접 오타   — assert_dst_blockX 처럼

헬퍼 이름을 여기에 적지 않는다. 대상 스크립트의 함수 정의에서 스스로 뽑는다 —
이름을 스위트 쪽에 문자열로 적으면 케이스 수를 세는 불변식 검사가 그 문자열을
케이스 호출로 오인한다(실측: 그렇게 2건이 부풀었다).

사용: audit-assertions.py <run-tests.sh>   → 위반 줄을 표준출력에, 없으면 무음
"""
import re
import sys

HEREDOC = re.compile(r"<<-?\s*(['\"]?)([A-Za-z_]\w*)\1")
DEFN = re.compile(r"^([A-Za-z_]\w*)\s*\(\)\s*\{")
CALL = re.compile(r"^([A-Za-z_]\w*)(\s|$)")


def defined_functions(lines):
    out = {}
    for i, line in enumerate(lines, 1):
        m = DEFN.match(line)
        if m and m.group(1) not in out:
            out[m.group(1)] = i
    return out


def toplevel_lines(lines):
    """heredoc 본문을 건너뛴 최상위 줄만 (번호, 내용) 으로 돌려준다.

    heredoc 안에는 파이썬·SQL 이 들어 있어 첫 단어가 명령처럼 보인다.
    그것까지 검사하면 오지목이 쏟아진다(실측: 34건).
    """
    out = []
    terminator = None
    for i, line in enumerate(lines, 1):
        if terminator is not None:
            if line.strip() == terminator:
                terminator = None
            continue
        out.append((i, line))
        m = HEREDOC.search(line)
        if m:
            terminator = m.group(2)
    return out


def near_miss(name, defined):
    """정의된 이름의 근접 오타인가 — 접두·접미 1글자 차이 또는 편집거리 1."""
    for d in defined:
        if name == d:
            return None
        if len(name) >= 4 and (name.startswith(d) or d.startswith(name)):
            if abs(len(name) - len(d)) <= 2:
                return d
        if len(name) == len(d) and sum(a != b for a, b in zip(name, d)) == 1:
            return d
    return None


def audit(path):
    lines = open(path, encoding="utf-8").read().splitlines()
    defined = defined_functions(lines)
    bad = []
    for i, line in toplevel_lines(lines):
        if DEFN.match(line):
            continue
        m = CALL.match(line)
        if not m:
            continue
        name = m.group(1)
        if name in defined:
            if defined[name] > i:
                bad.append("%d: %s 는 %d행에서 정의된다 — 호출이 먼저라 실행되지 않는다"
                           % (i, name, defined[name]))
            continue
        hit = near_miss(name, defined)
        if hit:
            bad.append("%d: %s 는 정의가 없다 — %s 의 오타로 보인다(실행되지 않는다)"
                       % (i, name, hit))
    return bad


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.stderr.write("usage: audit-assertions.py <run-tests.sh>\n")
        sys.exit(2)
    for line in audit(sys.argv[1]):
        print(line)
