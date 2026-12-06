#!/usr/bin/env bash
# token-wise Codex 설치: verify · harness-evolve 스킬을 Codex 유저 스킬 루트(~/.agents/skills)에 복사.
# Codex 0.117+에서 ~/.codex/prompts 가 제거되어 Agent Skills($verify · $harness-evolve)로 배포한다.
# Explore/digest 에이전트·UserPromptSubmit 넛지 훅·statusline·/token-wise:token-doctor는 Claude Code 전용.
# 재실행 멱등. 오버라이드: CODEX_SKILLS_DIR (테스트/비표준 환경용)
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS_ROOT="${CODEX_SKILLS_DIR:-$HOME/.agents/skills}"

mkdir -p "$SKILLS_ROOT"
for skill_dir in "$SRC_DIR/skills/"*/; do
  name="$(basename "$skill_dir")"
  rm -rf "${SKILLS_ROOT:?}/$name"
  cp -R "$skill_dir" "$SKILLS_ROOT/$name"
  echo "스킬 설치: $SKILLS_ROOT/$name"
done

# 검증 — Codex가 모든 스킬을 등록했는지 확인 (미인식은 조용히 폴백되므로 필수)
if command -v codex >/dev/null 2>&1; then
  OUT="$(codex debug prompt-input 2>/dev/null || true)"
  MISSING=""
  for skill_dir in "$SRC_DIR/skills/"*/; do
    name="$(basename "$skill_dir")"
    grep -qE "${name}/SKILL\.md" <<<"$OUT" || MISSING="$MISSING $name"
  done
  if [ -z "$MISSING" ]; then
    echo "검증 OK: Codex가 모든 token-wise 스킬을 등록했습니다 (\$verify, \$harness-evolve)"
  elif [ "$SKILLS_ROOT" != "$HOME/.agents/skills" ]; then
    echo "검증 강등(경고): 비표준 스킬 루트($SKILLS_ROOT)는 Codex 스캔 경로가 아닐 수 있습니다. 미등록:$MISSING" >&2
  else
    echo "검증 실패: Codex 스킬 목록에 다음이 없습니다 —$MISSING. 'codex debug prompt-input' 출력을 확인하세요." >&2
    exit 1
  fi
else
  echo "검증 생략: codex CLI 미발견 — 설치 후 'codex debug prompt-input' 출력에서 각 스킬의 SKILL.md 를 확인하세요"
fi
