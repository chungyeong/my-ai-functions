#!/usr/bin/env bash
# statusline 스크립트를 고정 경로(~/.claude/token-wise-statusline.sh)로 복사하고
# settings.json에 넣을 스니펫을 출력한다. settings 자체는 수정하지 않는다(사용자 승인 영역).
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${CLAUDE_DIR:-$HOME/.claude}/token-wise-statusline.sh"

cp "$SRC_DIR/statusline.sh" "$DEST"
chmod +x "$DEST"

echo "설치 완료: $DEST"
echo
echo "활성화 — settings.json에 추가 (또는 Claude Code에서 /statusline 으로 등록):"
cat <<EOF
  "statusLine": {
    "type": "command",
    "command": "bash $DEST"
  }
EOF
