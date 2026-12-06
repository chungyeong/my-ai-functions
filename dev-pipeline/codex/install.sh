#!/usr/bin/env bash
# dev-pipeline Codex 설치: 스킬 복사 + 글로벌 AGENTS.md에 헌법 managed block 병합.
# 재실행 멱등: 기존 블록은 교체되고 사용자 내용은 보존된다.
# 마커가 손상된 파일(BEGIN/END 짝 불일치)은 수정하지 않고 중단한다.
# 오버라이드: CODEX_SKILLS_DIR, CODEX_AGENTS_FILE (테스트/비표준 환경용 — 검증은 경고로 강등)
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS_ROOT="${CODEX_SKILLS_DIR:-$HOME/.agents/skills}"
AGENTS_FILE="${CODEX_AGENTS_FILE:-$HOME/.codex/AGENTS.md}"
OVERRIDE_FILE="$(dirname "$AGENTS_FILE")/AGENTS.override.md"
if [ "${AGENTS_FILE##*/}" = "AGENTS.md" ] && [ -f "$OVERRIDE_FILE" ] &&
   grep -q '[^[:space:]]' "$OVERRIDE_FILE"; then
  AGENTS_FILE="$OVERRIDE_FILE"
fi

# 먼저 기존 지침을 읽어 두 종류의 관리 블록을 정확히 짝짓는다.
TMP_FILE="$(mktemp)"
trap 'rm -f "$TMP_FILE"' EXIT
if [ -f "$AGENTS_FILE" ] && ! awk -f "$SRC_DIR/strip-policy.awk" "$AGENTS_FILE" > "$TMP_FILE"; then
  echo "오류: $AGENTS_FILE 의 dev-pipeline 마커 짝이 잘못됐습니다. 파일을 수정하지 않았습니다." >&2
  exit 1
fi

# 1. 스킬 설치 — 유저 스킬 루트는 ~/.agents/skills (~/.codex/skills 는 Codex가 스캔하지 않음)
mkdir -p "$SKILLS_ROOT"
for skill_dir in "$SRC_DIR/skills/"*/; do
  name="$(basename "$skill_dir")"
  rm -rf "${SKILLS_ROOT:?}/$name"
  cp -R "$skill_dir" "$SKILLS_ROOT/$name"
  echo "[1/3] 스킬 설치 완료: $SKILLS_ROOT/$name"
done

# 1b. 커스텀 프롬프트 설치 — ~/.codex/prompts/*.md 는 /이름 커맨드가 된다 (/cp, /adv-review)
PROMPTS_DIR="${CODEX_PROMPTS_DIR:-$HOME/.codex/prompts}"
mkdir -p "$PROMPTS_DIR"
cp "$SRC_DIR/prompts/"*.md "$PROMPTS_DIR/"
echo "[1b/3] 프롬프트 설치 완료: $PROMPTS_DIR (/cp, /adv-review)"

# 2. AGENTS.md 헌법 병합 — 기존 managed block 교체, 사용자 내용 보존
mkdir -p "$(dirname "$AGENTS_FILE")"
if [ -s "$TMP_FILE" ]; then
  printf '\n' >> "$TMP_FILE"
fi
cat "$SRC_DIR/AGENTS.md" >> "$TMP_FILE"
cat "$TMP_FILE" > "$AGENTS_FILE"
echo "[2/3] 헌법 병합 완료: $AGENTS_FILE"

# 3. 검증 — Codex가 dev-pipeline 스킬 자체를 등록했는지 확인 (스킬 미인식은 조용히 폴백되므로 필수).
#    스킬 루트 경로가 아니라 스킬 등록 라인(dev-pipeline/SKILL.md)을 확인한다.
#    파이프 대신 herestring 사용 — pipefail 환경에서 SIGPIPE(141) 오판 방지.
#    설치한 **모든** 스킬을 개별 확인한다 — 하나만 확인하면 나머지가 미인식돼도
#    통과하고, 그건 이 주석이 경고하는 바로 그 조용한 실패다.
if command -v codex >/dev/null 2>&1; then
  OUT="$(codex debug prompt-input 2>/dev/null || true)"
  MISSING=""
  for skill_dir in "$SRC_DIR/skills/"*/; do
    name="$(basename "$skill_dir")"
    grep -qE "${name}/SKILL\.md" <<<"$OUT" || MISSING="$MISSING $name"
  done
  if [ -z "$MISSING" ]; then
    echo "[3/3] 검증 OK: Codex가 모든 dev-pipeline 스킬을 등록했습니다"
  elif [ "$SKILLS_ROOT" != "$HOME/.agents/skills" ]; then
    echo "[3/3] 검증 강등(경고): 비표준 스킬 루트($SKILLS_ROOT)는 Codex 스캔 경로가 아닐 수 있습니다. 미등록:$MISSING" >&2
  else
    echo "[3/3] 검증 실패: Codex 스킬 목록에 다음이 없습니다 —$MISSING. 'codex debug prompt-input' 출력의 Skill roots/skills 섹션을 확인하세요." >&2
    exit 1
  fi
else
  echo "[3/3] 검증 생략: codex CLI 미발견 — 설치 후 'codex debug prompt-input' 출력에서 각 스킬의 SKILL.md 를 확인하세요"
fi

echo "완료. 새 Codex 세션에서 일반 작업과 H 작업의 실행 경로를 확인하세요."
