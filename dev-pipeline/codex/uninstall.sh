#!/usr/bin/env bash
# dev-pipeline Codex 제거: 스킬 디렉토리 삭제 + Codex 지침 파일에서 헌법 managed block 제거 (사용자 내용 보존).
# 마커가 손상된 파일은 수정하지 않고 중단한다.
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS_ROOT="${CODEX_SKILLS_DIR:-$HOME/.agents/skills}"
AGENTS_FILE="${CODEX_AGENTS_FILE:-$HOME/.codex/AGENTS.md}"
policy_files=("$AGENTS_FILE")
if [ "${AGENTS_FILE##*/}" = "AGENTS.md" ]; then
  policy_files+=("$(dirname "$AGENTS_FILE")/AGENTS.override.md")
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
for i in "${!policy_files[@]}"; do
  file="${policy_files[$i]}"
  if [ -f "$file" ] &&
     grep -qE '^<!-- (BEGIN|END) (dev-pipeline constitution|DEV-PIPELINE GLOBAL POLICY)' "$file" &&
     ! awk -f "$SRC_DIR/strip-policy.awk" "$file" > "$TMP_DIR/$i"; then
    echo "오류: $file 의 dev-pipeline 마커 짝이 잘못됐습니다. 파일을 수정하지 않았습니다." >&2
    exit 1
  fi
done

# 설치 목록과 같은 소스(skills/*/ · prompts/*.md)에서 유도한다 — 하드코딩하면
# 새 스킬·프롬프트가 추가될 때 제거가 조용히 뒤처진다(install.sh 와 동일한 글롭).
for skill_dir in "$SRC_DIR/skills/"*/; do
  name="$(basename "$skill_dir")"
  if [ -d "${SKILLS_ROOT:?}/$name" ]; then
    rm -rf "${SKILLS_ROOT:?}/$name"
    echo "[1/2] 스킬 제거 완료: $SKILLS_ROOT/$name"
  else
    echo "[1/2] 스킬 없음 (건너뜀): $SKILLS_ROOT/$name"
  fi
done

PROMPTS_DIR="${CODEX_PROMPTS_DIR:-$HOME/.codex/prompts}"
for prompt in "$SRC_DIR/prompts/"*.md; do
  rm -f "$PROMPTS_DIR/$(basename "$prompt")"
done
echo "[1b/2] 프롬프트 제거 완료: $PROMPTS_DIR ($(ls "$SRC_DIR/prompts/" | tr '\n' ' '))"

for i in "${!policy_files[@]}"; do
  if [ -f "$TMP_DIR/$i" ]; then
    file="${policy_files[$i]}"
    cat "$TMP_DIR/$i" > "$file"
    echo "[2/2] 헌법 블록 제거 완료: $file (사용자 내용 보존)"
  fi
done

echo "완료."
