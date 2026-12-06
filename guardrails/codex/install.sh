#!/usr/bin/env bash
# guardrails Codex 설치: git-hooks(유니버설 강제층) 설치 + 글로벌 AGENTS.md에 규칙 managed block 병합.
# 재실행 멱등. 마커 손상(BEGIN/END 짝 불일치) 시 파일을 수정하지 않고 중단.
# 오버라이드: CODEX_AGENTS_FILE (테스트용)
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENTS_FILE="${CODEX_AGENTS_FILE:-$HOME/.codex/AGENTS.md}"
BEGIN_PREFIX='<!-- BEGIN guardrails rules'
END_LINE='<!-- END guardrails rules -->'

check_markers() {
  awk -v b="$BEGIN_PREFIX" -v e="$END_LINE" '
    index($0, b) == 1 && $0 ~ /-->[[:space:]]*$/ { if (bal) bad = 1; bal = 1; next }
    index($0, e) == 1                            { if (!bal) bad = 1; bal = 0 }
    END { exit (bad || bal) ? 1 : 0 }
  ' "$1"
}

strip_block() {
  awk -v b="$BEGIN_PREFIX" -v e="$END_LINE" '
    index($0, b) == 1 && $0 ~ /-->[[:space:]]*$/ { inblock = 1; next }
    inblock { if (index($0, e) == 1) inblock = 0; next }
    { lines[++n] = $0 }
    END {
      while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
      for (i = 1; i <= n; i++) print lines[i]
    }
  ' "$1"
}

# 1. git-hooks 설치 (Claude/Codex/사람 공통 강제층)
bash "$SRC_DIR/../install-git-hooks.sh"
echo "[1/2] git-hooks 설치 완료"

# 2. AGENTS.md 규칙 병합
mkdir -p "$(dirname "$AGENTS_FILE")"
touch "$AGENTS_FILE"
if ! check_markers "$AGENTS_FILE"; then
  echo "오류: $AGENTS_FILE 의 guardrails 마커가 손상됨(BEGIN/END 짝 불일치). 수정하지 않았습니다." >&2
  exit 1
fi
TMP_FILE="$(mktemp)"
strip_block "$AGENTS_FILE" > "$TMP_FILE"
if [ -s "$TMP_FILE" ]; then
  printf '\n' >> "$TMP_FILE"
fi
cat "$SRC_DIR/AGENTS.md" >> "$TMP_FILE"
cat "$TMP_FILE" > "$AGENTS_FILE"
rm -f "$TMP_FILE"
echo "[2/2] AGENTS.md 규칙 병합 완료: $AGENTS_FILE"
