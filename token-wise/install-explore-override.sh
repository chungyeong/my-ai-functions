#!/usr/bin/env bash
# Explore→haiku 오버라이드 설치.
# 플러그인 에이전트는 네임스페이스(token-wise:Explore)가 붙어 내장 Explore 오버라이드가
# 보장되지 않는다. 공식 문서가 보장하는 경로는 "user/project 레벨에 Explore 이름의
# 에이전트 정의" — 이 스크립트가 ~/.claude/agents/Explore.md 로 복사한다.
# 기존 파일이 있으면 .bak으로 백업. 오버라이드: CLAUDE_DIR (테스트용)
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENTS_DIR="${CLAUDE_DIR:-$HOME/.claude}/agents"
DEST="$AGENTS_DIR/Explore.md"

mkdir -p "$AGENTS_DIR"
if [ -f "$DEST" ] && ! cmp -s "$SRC_DIR/overrides/Explore.md" "$DEST"; then
  cp "$DEST" "$DEST.bak"
  echo "기존 파일 백업: $DEST.bak"
fi
cp "$SRC_DIR/overrides/Explore.md" "$DEST"
echo "설치 완료: $DEST (내장 Explore가 haiku로 실행됩니다)"
echo "확인: 새 세션에서 탐색 위임 시 Explore 에이전트 모델이 haiku인지 관찰하세요."
