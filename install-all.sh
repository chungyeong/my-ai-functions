#!/usr/bin/env bash
# my-ai-functions 로컬 설치 원샷 스크립트 (멱등, 재실행 안전).
# "만들어서 푸시"까지가 아니라 활성화 마지막 1마일을 걷기 위함 — 개별 스크립트를 하나로 묶는다.
# 부분 실패가 전체를 멈추지 않도록 set -e를 쓰지 않는다: 각 단계 실패는 경고로 강등하고 다음 단계로 진행한다.
# --codex / --antigravity 플래그로 해당 런타임 설치를 추가한다.
# 오버라이드: CLAUDE_DIR (테스트용 — install-explore-override.sh/install-statusline.sh와 동일 규약)
set -uo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_MD="${CLAUDE_DIR:-$HOME/.claude}/CLAUDE.md"

CODEX=0
ANTIGRAVITY=0
for arg in "$@"; do
  case "$arg" in
    --codex) CODEX=1 ;;
    --antigravity) ANTIGRAVITY=1 ;;
  esac
done

warn() {
  echo "경고: $1 — 계속 진행합니다" >&2
}

step() { # description, command...
  local desc="$1"; shift
  echo "==> $desc"
  if "$@"; then
    echo "완료: $desc"
  else
    warn "$desc 실패"
  fi
  echo
}

# 1) guardrails git-hooks (실패해도 계속 — 경고만)
step "guardrails git-hooks 설치" bash "$SRC_DIR/guardrails/install-git-hooks.sh"

# 2) token-wise Explore→haiku 오버라이드
step "token-wise Explore 오버라이드 설치" bash "$SRC_DIR/token-wise/install-explore-override.sh"

# 3) token-wise statusline
step "token-wise statusline 설치" bash "$SRC_DIR/token-wise/statusline/install-statusline.sh"

# 4) 전역 CLAUDE.md에 Core Instructions(언어 분리·직접 읽기) 및 Compact instructions 섹션이 없으면 추가 (있으면 스킵)
echo "==> ~/.claude/CLAUDE.md Core & Compact instructions 스니펫 확인"
mkdir -p "$(dirname "$CLAUDE_MD")" 2>/dev/null
if [ -f "$CLAUDE_MD" ] && grep -q '^# Core Instructions' "$CLAUDE_MD" 2>/dev/null; then
  echo "스킵: 이미 '# Core Instructions' 섹션이 있습니다 ($CLAUDE_MD)"
else
  if {
    {
      echo ""
      echo "<!-- token-wise core -->"
      echo "# Core Instructions"
      echo "- Process internal reasoning, code analysis, and tool execution strictly in English."
      echo "- Communicate all explanations, summaries, and questions to the user in concise natural Korean."
      echo "- Keep technical identifiers and domain terms (variable/class names, logs, git commits) in English."
      echo "- Omit conversational filler, greetings, and closing remarks."
      echo "- For 1-2 known files or direct symbol lookups, use Read/Grep/Glob directly in the main session; do not spawn Explore or subagents."
      echo "- Tests: cover business logic, key failures, and bypass boundaries only (skip pass-through CRUD, getters/setters, framework defaults); parameterize 3+ similar cases; assert observable behavior, never private/internal call counts."
    } >> "$CLAUDE_MD"
  }; then
    echo "완료: Core Instructions 섹션 추가 ($CLAUDE_MD)"
  else
    warn "Core Instructions 섹션 추가 실패 ($CLAUDE_MD)"
  fi
fi

if [ -f "$CLAUDE_MD" ] && grep -q '^# Compact instructions' "$CLAUDE_MD" 2>/dev/null; then
  echo "스킵: 이미 '# Compact instructions' 섹션이 있습니다 ($CLAUDE_MD)"
else
  if {
    {
      echo ""
      echo "<!-- token-wise compact -->"
      echo "# Compact instructions"
      echo "Preserve: active task state & next step / branch, commit hash, kubectl context / decisions & approvals / failed approaches & reasons / key file paths & verification commands. Discard: raw tool outputs (keep paths only) & intermediate exploration."
      echo "Tag every number or claim with confidence: [measured] (command output in this session) / [inferred] / [unverified]. Drop values that cannot be tagged. Never mix unverified values into tables."
    } >> "$CLAUDE_MD"
  }; then
    echo "완료: Compact instructions 섹션 추가 ($CLAUDE_MD)"
  else
    warn "Compact instructions 섹션 추가 실패 ($CLAUDE_MD)"
  fi
fi
echo

# 5) --codex 플래그 시 3개 플러그인 Codex 설치
if [ "$CODEX" -eq 1 ]; then
  for plugin in dev-pipeline guardrails token-wise; do
    step "$plugin Codex 설치" bash "$SRC_DIR/$plugin/codex/install.sh"
  done
fi

if [ "$ANTIGRAVITY" -eq 1 ]; then
  step "dev-pipeline Antigravity 설치" python3 "$SRC_DIR/dev-pipeline/antigravity/install.py"
fi

# 6) 마무리 안내
echo "다음 단계 (Claude Code에서 실행):"
echo "  /plugin marketplace update my-ai-functions"
echo "  후 /plugin install {dev-pipeline,guardrails,study-pack,token-wise}@my-ai-functions (user 스코프)"
