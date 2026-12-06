#!/usr/bin/env bash
# guardrails git-hooks 설치 — 어느 에이전트(Claude/Codex)든, 어느 머신이든 git 레벨에서 강제.
# 동작: 훅을 ~/.guardrails/git-hooks 로 복사하고 git 글로벌 core.hooksPath 를 지정한다.
# - repo가 자체 core.hooksPath(husky 등)를 로컬로 설정한 경우: 로컬 설정이 글로벌보다 우선 → 영향 없음
# - repo가 .git/hooks 기본 경로를 쓰는 경우: 훅이 로컬 훅을 체이닝하므로 기존 동작 보존
# 제거: uninstall-git-hooks.sh
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${GUARDRAILS_HOOKS_DIR:-$HOME/.guardrails/git-hooks}"

mkdir -p "$DEST"
cp "$SRC_DIR/git-hooks/pre-commit" "$SRC_DIR/git-hooks/pre-push" "$DEST/"
chmod +x "$DEST/pre-commit" "$DEST/pre-push"

current="$(git config --global core.hooksPath 2>/dev/null || true)"
if [ -n "$current" ] && [ "$current" != "$DEST" ]; then
  echo "경고: core.hooksPath가 이미 '$current'로 설정되어 있습니다. 덮어쓰지 않았습니다." >&2
  echo "기존 훅 디렉토리에 guardrails 훅을 수동 병합하거나, 아래를 직접 실행하세요:" >&2
  echo "  git config --global core.hooksPath \"$DEST\"" >&2
  exit 1
fi
git config --global core.hooksPath "$DEST"

echo "설치 완료: core.hooksPath → $DEST"
echo "검증: 보호 브랜치의 repo에서 'git commit --allow-empty -m test' 시도 시 차단되어야 합니다."
echo "우회: GUARDRAILS_SKIP=1 <git 명령>  · 예외 브랜치: GUARDRAILS_PROTECTED_BRANCHES"
