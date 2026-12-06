#!/usr/bin/env python3
"""PreToolUse(Write|Edit|MultiEdit) — 시크릿 값의 파일 저장 차단 (H11).

근거: "토큰 값은 파일/메모리에 절대 저장하지 않는다",
"Claude는 secret 값을 생성/요청/출력하지 않는다"(deploy-wrapper 불변규칙).
history.jsonl에 GitLab PAT 평문 유입 이력 2건. auto-mode 분류기는 credential
'읽기/탐색'만 차단하므로 '쓰기'는 이 훅이 보완한다.

고신뢰 프리픽스만 검사(오탐 최소화). placeholder(xxx/dummy/example/<...>)는 허용.
"""
import json
import re
import sys

import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _hookio import as_dicts, as_text, read_event, tool_input  # noqa: E402

PATTERNS = [
    (re.compile(r"glpat-[A-Za-z0-9_\-]{15,}"), "GitLab PAT"),
    (re.compile(r"xox[baprs]-[A-Za-z0-9\-]{10,}"), "Slack token"),
    (re.compile(r"ghp_[A-Za-z0-9]{30,}"), "GitHub PAT"),
    (re.compile(r"sk-ant-[A-Za-z0-9_\-]{20,}"), "Anthropic API key"),
    (re.compile(r"AKIA[0-9A-Z]{16}"), "AWS access key"),
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"), "Private key"),
]

PLACEHOLDER = re.compile(r"xxx|XXX|dummy|DUMMY|example|placeholder|<[^>]+>|\.\.\.")


def texts_to_check(tool_name, tool_input):
    if tool_name == "Write":
        yield as_text(tool_input.get("content"))
    elif tool_name == "Edit":
        yield as_text(tool_input.get("new_string"))
    elif tool_name == "MultiEdit":
        for edit in as_dicts(tool_input.get("edits")):
            yield as_text(edit.get("new_string"))


def main():
    data = read_event()
    tool_name = as_text(data.get("tool_name"))
    payload = tool_input(data)
    file_path = as_text(payload.get("file_path")) or "?"

    for text in texts_to_check(tool_name, payload):
        for pattern, label in PATTERNS:
            for m in pattern.finditer(text):
                if PLACEHOLDER.search(m.group(0)):
                    continue
                sys.stderr.write(
                    f"[guardrails] {label}로 보이는 값이 파일에 저장되려 합니다: {file_path}\n"
                    f"시크릿 값은 파일/메모리/repo에 저장 금지. 환경변수·credential helper·"
                    f"CI masked variable로 주입하고 파일에는 변수명만 기록하세요.\n"
                )
                sys.exit(2)

    sys.exit(0)


if __name__ == "__main__":
    main()
