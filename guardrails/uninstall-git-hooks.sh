#!/usr/bin/env bash
# guardrails git-hooks 제거 — core.hooksPath가 guardrails를 가리킬 때만 해제한다.
set -euo pipefail

DEST="${GUARDRAILS_HOOKS_DIR:-$HOME/.guardrails/git-hooks}"
current="$(git config --global core.hooksPath 2>/dev/null || true)"

if [ "$current" = "$DEST" ]; then
  git config --global --unset core.hooksPath
  echo "core.hooksPath 해제 완료"
else
  echo "core.hooksPath가 guardrails($DEST)가 아니라 '$current' — 변경하지 않았습니다" >&2
fi
rm -rf "$DEST"
echo "훅 디렉토리 제거 완료: $DEST"
