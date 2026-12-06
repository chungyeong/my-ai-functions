#!/usr/bin/env bash
# token-wise 테스트 — statusline 강건성(스키마 변형·결손·파손 입력) + nudge 훅 + agent-cost 집계기 + slim-settings 설정 적용기
set -u
SL="$(cd "$(dirname "$0")/../statusline" && pwd)/statusline.sh"
NUDGE="$(cd "$(dirname "$0")/../hooks/scripts" && pwd)/nudge.py"
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
SELF_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
PASS=0; FAIL=0

# statusline 은 압축 env 두 개를 읽는다. 이 스크립트를 도는 세션에 그 값이 실려
# 있으면 기본값 경로가 한 번도 검증되지 않고, 같은 입력이 머신마다 다른 결과를
# 낸다(실측: 350k 입력이 세션 env 아래서는 경고, 없으면 무경고). 명시 케이스만
# 스스로 값을 싣고, 나머지는 전부 벗겨서 돈다.
SL_CLEAN="env -u CLAUDE_CODE_AUTO_COMPACT_WINDOW -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE"

check() { # name, input, expect_substr
  out="$(printf '%s' "$2" | $SL_CLEAN bash "$SL" 2>/dev/null)"; rc=$?
  if [ $rc -eq 0 ] && case "$out" in *"$3"*) true;; *) false;; esac; then
    PASS=$((PASS+1)); echo "  ok: $1 → '$out'"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $1 (rc=$rc, out='$out', expect~'$3')"
  fi
}

check_absent() { # name, input, must_not_contain_substr
  out="$(printf '%s' "$2" | $SL_CLEAN bash "$SL" 2>/dev/null)"; rc=$?
  if [ $rc -eq 0 ] && case "$out" in *"$3"*) false;; *) true;; esac; then
    PASS=$((PASS+1)); echo "  ok: $1 → '$out'"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $1 (rc=$rc, out='$out', expect NOT~'$3')"
  fi
}

check_nudge() { # name, input_json, expect_substr_or_EMPTY
  out="$(printf '%s' "$2" | python3 "$NUDGE" 2>/dev/null)"; rc=$?
  if [ "$3" = "EMPTY" ]; then
    if [ $rc -eq 0 ] && [ -z "$out" ]; then
      PASS=$((PASS+1)); echo "  ok: $1 → (무음)"
    else
      FAIL=$((FAIL+1)); echo "  FAIL: $1 (rc=$rc, out='$out', expect 무음)"
    fi
  elif [ $rc -eq 0 ] && case "$out" in *"$3"*) true;; *) false;; esac; then
    PASS=$((PASS+1)); echo "  ok: $1 → '$out'"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $1 (rc=$rc, out='$out', expect~'$3')"
  fi
}

check_block() { # name, grep_output, expect_substr_or_EMPTY — §5 자기감사 정규식 실동작
  if [ "$3" = "EMPTY" ]; then
    if [ -z "$2" ]; then
      PASS=$((PASS+1)); echo "  ok: $1 → (0줄)"
    else
      FAIL=$((FAIL+1)); echo "  FAIL: $1 (0줄이어야 하나 매치='$2')"
    fi
  elif case "$2" in *"$3"*) true;; *) false;; esac; then
    PASS=$((PASS+1)); echo "  ok: $1 → '$3' 검출"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $1 (out='$2', expect~'$3')"
  fi
}

check_block_absent() { # name, grep_output, must_not_contain_substr
  if case "$2" in *"$3"*) false;; *) true;; esac; then
    PASS=$((PASS+1)); echo "  ok: $1 → '$3' 미검출"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $1 (out='$2', expect NOT~'$3')"
  fi
}

# ── `$VAR` 뒤 비ASCII 인접 검사 (bash 변수명 흡수 · 게이트 hard abort 재발 방지) ───────
# bash 는 `$VAR` 의 이름을 [A-Za-z0-9_] 뿐 아니라 **비ASCII 바이트까지** 먹는다(bash 3.2.57 실측):
#   set -u; A=1; echo "$A<비ASCII>"  →  `A\xe2: unbound variable` — 셸이 죽고 PASS=/FAIL= 요약 줄도 못 찍는다
#   set -u;      echo "$<비ASCII>"   →  `\xeb..: unbound variable` — ASCII 문자가 없어도 같다
#   set -u 없이  echo "$A<비ASCII>"  →  이름이 unset 이라 빈값 + 남은 바이트만 남아 **조용히 오답**이 된다
# zsh 는 이 형태를 통과시킨다 — zsh 세션에서 손으로 돌려보면 발견되지 않는다. 그래서 게이트로 고정한다.
# 조치는 `${VAR}` 로 이름을 끊는 것. 검사 대상이 아닌 안전한 형태(오탐 금지):
#   `${VAR}` · 위치·특수 파라미터(`$1` `$?` `$@` `$#` `$-`) · 홑따옴표 안 · `$` 뒤 공백.
# ⚠ 이 블록 자신의 셸 변수는 전부 `${...}` 로 쓴다. 주석의 나쁜 예도 `<비ASCII>` 자리표시자로 쓴다 —
#   실제 바이트를 적으면 이 검사가 자기 자신을 FAIL 로 잡는다.
# ⚠ perl 안에서 `my $n = $1` 을 먼저 해야 한다. `$1 =~ /…/` 의 성공이 `$1` 을 undef 로 지운다(실측).
# grep·awk 는 못 쓴다: BSD grep 은 LC_ALL=C 에서도 바이트 범위를 매치하지 않고(히트 0),
# awk 의 `[\200-\377]` 은 ASCII 문자 없는 `$<비ASCII>` 형태를 놓친다. 둘 다 실측 확인했다.
NA_HITS="$(perl -n -e '
  while (/\$([A-Za-z_\x80-\xff][A-Za-z0-9_\x80-\xff]*)/g) {
    my $n = $1;
    next unless $n =~ /[\x80-\xff]/;
    my $col = pos() - length($n);
    my $shown = $n;
    $shown =~ s/([^\x20-\x7e])/sprintf("\\x%02x", ord($1))/ge;
    printf "%s:%d (col %d): \$%s\n", $ARGV, $., $col, $shown;
  }
  close ARGV if eof;
' "${SELF}" "${SL}" 2>&1)"
if [ -z "${NA_HITS}" ]; then
  PASS=$((PASS+1)); echo "  ok: \$VAR 뒤 비ASCII 인접 0건 (run-tests.sh · statusline.sh)"
else
  FAIL=$((FAIL+1))
  echo "  FAIL: \$VAR 뒤에 비ASCII 바이트가 붙었다 — bash 가 변수명으로 먹어 스크립트가 죽는다. \${VAR} 로 끊어라"
  printf '%s\n' "${NA_HITS}" | sed 's/^/        /'
fi

# ── python3 -c '...' 안의 아포스트로피 검사 ──────────────────────────────────
# statusline.sh 는 파이썬 전체를 `python3 -c '...'` 홑따옴표 안에 담는다. 그 안에
# 아포스트로피가 하나라도 있으면 셸이 거기서 문자열을 닫고 나머지를 셸 코드로 실행한다
# (실측: 주석에 쓴 `status line's` 하나로 전 케이스가 rc=2 로 죽었다). 영문 소유격·
# 축약형이 주석에 섞이기 쉬운 자리라 게이트로 고정한다. bash -n 은 이걸 잡지만
# "왜"를 말해주지 않으므로 진단을 따로 낸다.
SQ_HITS="$(awk "/python3 -c '/{inq=1; sub(/.*python3 -c '/,\"\"); }
  inq && /'/ && !/python3 -c '/ { if (\$0 !~ /^'/) { print FILENAME \":\" NR \": \" \$0 } }
  inq && /^'\$/ { inq=0 }" "$SL" 2>/dev/null | grep -v "^$")"
if [ -z "$SQ_HITS" ]; then
  PASS=$((PASS+1)); echo "  ok: statusline.sh 의 python3 -c 블록 안 아포스트로피 0건"
else
  FAIL=$((FAIL+1))
  echo "  FAIL: python3 -c '...' 안에 아포스트로피가 있다 — 셸이 문자열을 닫고 나머지를 실행한다"
  printf '%s\n' "$SQ_HITS" | sed 's/^/        /'
fi

check "모델+비용+워크스페이스" \
  '{"model":{"display_name":"Sonnet 5"},"cost":{"total_cost_usd":1.234},"workspace":{"current_dir":"/tmp/myproj"}}' \
  "Sonnet 5 | \$1.23 | myproj"

check "컨텍스트 사용률 (context_window 스키마)" \
  '{"model":{"display_name":"Fable"},"context_window":{"used_tokens":68000,"max_tokens":200000}}' \
  "ctx 34%"

check "70% 이상이면 경고+행동지시 표시" \
  '{"context_window":{"used_tokens":150000,"max_tokens":200000}}' \
  "⚠압축임박"

# 절대 임계 — 1M 모델에서 70%(700k)는 비용 구간을 통째로 놓친다(실측: 984k 방치 = 100.8M).
# 기본값 500000 × 98% = 발동 490k · 근접 경고선은 그 80% = 392k.
# 아래 두 쌍은 그 선을 양쪽에서 2k 차로 집는다 — 상수를 바꾸면 반드시 깨진다.
check "압축 임박: 1M 모델 400k 는 발동 490k 의 80%(392k)를 넘어 경고" \
  '{"context_window":{"total_input_tokens":400000,"context_window_size":1000000}}' \
  "ctx 40% ⚠압축임박 (400k/1000k)"

check_absent "압축 임박 아님: 390k 는 392k 미만이라 경고하지 않는다" \
  '{"context_window":{"total_input_tokens":390000,"context_window_size":1000000}}' \
  "⚠"

check "압축 임박: max 없이 used 만 있어도 경고" \
  '{"context_window":{"used_tokens":400000}}' \
  "ctx 400k ⚠압축임박"

check_absent "압축 임박 아님: max 없이 used 390k" \
  '{"context_window":{"used_tokens":390000}}' \
  "⚠"

TWCA_OUT="$(printf '%s' '{"context_window":{"total_input_tokens":120000,"context_window_size":1000000}}' | env -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE CLAUDE_CODE_AUTO_COMPACT_WINDOW=100000 bash "$SL" 2>/dev/null)"
check_block "CLAUDE_CODE_AUTO_COMPACT_WINDOW 를 읽는다(100k×98%=98k · 그 80%인 78k 초과)" "$TWCA_OUT" "⚠압축임박"
TWCA_OUT2="$(printf '%s' '{"context_window":{"total_input_tokens":70000,"context_window_size":1000000}}' | env -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE CLAUDE_CODE_AUTO_COMPACT_WINDOW=100000 bash "$SL" 2>/dev/null)"
check_block "_WINDOW 우회: 70k 는 78k 미만이라 경고하지 않는다" "$TWCA_OUT2" "ctx 7% (70k/1000k)"

TWPCT="$(printf '%s' '{"context_window":{"total_input_tokens":170000,"context_window_size":1000000}}' | CLAUDE_CODE_AUTO_COMPACT_WINDOW=500000 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=50 bash "$SL" 2>/dev/null)"
check_block "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE 도 읽는다(500k×50%=250k · 그 80%인 200k 미만이면 무경고)" "$TWPCT" "ctx 17% (170k/1000k)"
TWPCT2="$(printf '%s' '{"context_window":{"total_input_tokens":210000,"context_window_size":1000000}}' | CLAUDE_CODE_AUTO_COMPACT_WINDOW=500000 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=50 bash "$SL" 2>/dev/null)"
check_block "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE 반영 — 210k 는 200k 초과라 경고" "$TWPCT2" "⚠압축임박"

# 격리 자체를 고정한다 — 세션에 압축 env 가 실려 있어도 기본값 경로의 결과는
# 변하지 않아야 한다. 이 단언이 없었을 때 27개 케이스가 내 머신 env 를 검증했다.
ISO_IN='{"context_window":{"total_input_tokens":390000,"context_window_size":1000000}}'
ISO_A="$(printf '%s' "$ISO_IN" | $SL_CLEAN bash "$SL" 2>/dev/null)"
ISO_B="$(printf '%s' "$ISO_IN" | CLAUDE_CODE_AUTO_COMPACT_WINDOW=100000 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=20 $SL_CLEAN bash "$SL" 2>/dev/null)"
check_block "격리: 세션에 압축 env 가 실려도 기본값 경로 결과가 같다" "$ISO_A|$ISO_B" "$ISO_A|$ISO_A"
ISO_C="$(printf '%s' "$ISO_IN" | CLAUDE_CODE_AUTO_COMPACT_WINDOW=100000 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=20 bash "$SL" 2>/dev/null)"
check_block "격리 대조군: 벗기지 않으면 실제로 결과가 달라진다(검사가 무의미하지 않다)" \
  "$(test "$ISO_A" = "$ISO_C" && echo SAME || echo DIFF)" "DIFF"

# 같은 수치가 두 파일에 산다 — statusline 폴백과 훅 기본값이 갈리면 statusline 이
# 실제 발동 지점과 다른 선에서 경고한다. 기계 대조로 못박는다.
DRIFT="$(python3 -c "
import re
h=open('$(cd "$(dirname "$0")/../hooks/scripts" && pwd)/ensure-compact-env.py',encoding='utf-8').read()
t=open('$SL',encoding='utf-8').read()
hw=re.search(r'DEFAULT_WINDOW = \"(\d+)\"',h).group(1)
hp=re.search(r'DEFAULT_PCT = \"(\d+)\"',h).group(1)
sw=re.search(r'AUTO_COMPACT_WINDOW\"\)\) or (\d+)',t).group(1)
sp=re.search(r'pct_env <= 100 else (\d+)\)',t).group(1)
print('MATCH' if (hw,hp)==(sw,sp) else 'DRIFT hook=%s/%s statusline=%s/%s'%(hw,hp,sw,sp))")"
check_block "드리프트: statusline 폴백값이 훅 기본값과 같다" "$DRIFT" "MATCH"

check "대체 스키마 (context.used/max)" \
  '{"context":{"used":50000,"max":1000000}}' \
  "ctx 5%"

check "빈 JSON → 폴백" '{}' "claude"
check "파손 JSON → 폴백, exit 0" 'not-json{{{' "claude"
# 리뷰 발견 S1/S3 회귀: 타입 변형·0값
check "S1: model이 문자열" '{"model":"opus"}' "opus"
check "S1: workspace가 문자열" '{"workspace":"/tmp/proj"}' "proj"
check "S1: cost가 숫자(비객체) → 폴백" '{"cost":2.5}' "claude"
check "S1: context_window가 문자열 → 폴백" '{"context_window":"n/a"}' "claude"
check "S1: 최상위가 배열 → 폴백" '[1,2,3]' "claude"
check "S3: used=0도 표시" '{"context_window":{"used_tokens":0,"max_tokens":200000}}' "ctx 0%"

GITWS=$(mktemp -d) && git -C "$GITWS" init -q -b dev-test
check "git 브랜치 표시" "{\"workspace\":{\"current_dir\":\"$GITWS\"}}" "⎇ dev-test"
rm -rf "$GITWS"

# F1: 공식 스키마(context_window.total_input_tokens/context_window_size/used_percentage)
check "F1: 공식 스키마 전체 페이로드 75%" \
  '{"model":{"display_name":"Sonnet 5"},"context_window":{"total_input_tokens":150000,"context_window_size":200000,"used_percentage":75},"cost":{"total_cost_usd":0},"workspace":{"current_dir":"/tmp/x"}}' \
  "ctx 75% ⚠압축임박 (150k/200k)"

check "F1: 공식 스키마 8% → 경고 없음" \
  '{"context_window":{"total_input_tokens":16000,"context_window_size":200000,"used_percentage":8}}' \
  "ctx 8%"

check_absent "F1: 공식 스키마 8% → ⚠ 미포함" \
  '{"context_window":{"total_input_tokens":16000,"context_window_size":200000,"used_percentage":8}}' \
  "⚠"

check "F1: used_percentage만 있음(1%) → 경고 없음" \
  '{"context_window":{"used_percentage":1}}' \
  "ctx 1%"

check_absent "F1: used_percentage만 있음(1%) → ⚠ 미포함" \
  '{"context_window":{"used_percentage":1}}' \
  "⚠"

check "F1: used_percentage만 있음(85%) → pct 직접 사용" \
  '{"context_window":{"used_percentage":85}}' \
  "ctx 85% ⚠압축임박"

check "F1: 레거시 used_tokens 하위호환" \
  '{"context_window":{"used_tokens":68000,"max_tokens":200000}}' \
  "ctx 34%"

check_nudge "커밋+푸시 동시 포함 → /cp 제안" \
  '{"prompt":"이거 커밋하고 푸시까지 해줘"}' \
  "/cp"

check_nudge "확실하냐 → /verify 제안" \
  '{"prompt":"확실하냐? 진짜 되는거 맞아?"}' \
  "/verify"

check_nudge "슬래시로 시작하는 프롬프트 → 무음" \
  '{"prompt":"/cp 실행해줘"}' \
  "EMPTY"

check_nudge "무관한 프롬프트 → 무음" \
  '{"prompt":"오늘 날씨 어때"}' \
  "EMPTY"

check_nudge "F2 회귀: '커밋 메시지에 푸시라고 써줘' → 무음 (동시 포함 오탐 방지)" \
  '{"prompt":"커밋 메시지에 푸시라고 써줘"}' \
  "EMPTY"

check_nudge "F2 회귀: 'ㅇㅋ 커밋 푸시' → /cp 제안 유지" \
  '{"prompt":"ㅇㅋ 커밋 푸시"}' \
  "/cp"

check_nudge "F5: 시스템 알림 래핑(task-notification) + '커밋 푸시' → 무음" \
  '{"prompt":"<task-notification>\n[SYSTEM NOTIFICATION] 커밋 푸시 필요\n</task-notification>"}' \
  "EMPTY"


# ── SessionStart: 자동 압축 임계 주입 (플러그인은 env 를 실을 수 없어 훅이 유일 경로) ──
# 사용자 설정 파일을 훅으로 자동으로 쓰는 유일한 컴포넌트다. 넷을 고정한다: 정확히 쓰는가 ·
# 사용자 것을 덮지 않는가 · 사용자가 지운 것을 되살리지 않는가 ·
# repo 기본값이 바뀌면 우리가 쓴 값만 1회 갱신하는가 — 표식이 무조건 차단하면
# 기본값을 고쳐도 기존 프로필에 영구히 전파되지 않는다(오늘 실제로 겪은 결함).
ECE="$(cd "$(dirname "$0")/../hooks/scripts" && pwd)/ensure-compact-env.py"
EFX="$(mktemp -d)"
ece_run() { CLAUDE_CONFIG_DIR="$1" python3 "$ECE" 2>&1; }
ece_get() { python3 -c "
import json,sys
try: d=json.load(open('$1/settings.json'))
except Exception: print('NOFILE'); sys.exit()
e=d.get('env') or {}
print(e.get('CLAUDE_CODE_AUTO_COMPACT_WINDOW','NOKEY'), e.get('CLAUDE_AUTOCOMPACT_PCT_OVERRIDE','NOPCT'))"; }
ece_mark() { tr -d ' \n' < "$1/.token-wise-compact-applied" 2>/dev/null || printf 'NOMARK'; }

P1="$EFX/p1"; mkdir -p "$P1"
EO1="$(ece_run "$P1")"
check_block "압축env — settings.json 이 없으면 만들어 두 키를 주입한다" "$(ece_get "$P1")" "500000 98"
check_block "압축env — 안내가 실제 발동 지점을 낸다"                     "$EO1" "발동 490k"
check_block "압축env — %를 함께 못박는다(단독 _WINDOW 는 발동이 미규정)"  "$EO1" "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=98"
check_block "압축env — 다음 세션부터임을 명시한다"                "$EO1" "다음 세션부터"
check_block "압축env — 표식에 쓴 window 를 기록한다"              "$(ece_mark "$P1")" '"window":"500000"'
check_block "압축env — 표식에 쓴 pct 를 기록한다"                 "$(ece_mark "$P1")" '"pct":"98"'

# 같은 기본값으로 재실행 → 멱등, 침묵
EO1B="$(ece_run "$P1")"
check_block "압축env — 기본값이 그대로면 아무것도 하지 않는다" "$(ece_get "$P1")" "500000 98"
check_block "압축env — 멱등 실행은 침묵한다"                   "$EO1B" "EMPTY"

# 사용자가 지운 뒤 재실행 → 되살리지 않는다(표식이 남아 있다).
# 한 키만 지운 경우와 **둘 다** 지운 경우는 서로 다른 분기로 간다 — 둘 다 집는다.
# (한쪽만 있으면 "키가 이미 있다" 분기, 둘 다 없으면 "지웠다" 분기)
python3 -c "
import json;p='$P1/settings.json';d=json.load(open(p));d['env'].pop('CLAUDE_CODE_AUTO_COMPACT_WINDOW');json.dump(d,open(p,'w'))"
ece_run "$P1" >/dev/null
check_block "압축env — 한 키만 지워도 되살리지 않는다" "$(ece_get "$P1")" "NOKEY 98"

PD="$EFX/pd"; mkdir -p "$PD"
printf '{"env":{"JIRA_TOKEN":"keep"}}' > "$PD/settings.json"
printf '{"window":"500000","pct":"98"}' > "$PD/.token-wise-compact-applied"
EOD="$(ece_run "$PD")"
check_block "압축env — 두 키를 다 지우면 되살리지 않는다" "$(ece_get "$PD")" "NOKEY NOPCT"
check_block "압축env — 되살리지 않을 때는 침묵한다"       "$EOD" "EMPTY"
check_block "압축env — 되살리지 않으면서 다른 env 는 보존한다" "$(cat "$PD/settings.json")" "keep"

# repo 기본값 상향 전파 — 우리가 쓴 구값(legacy 표식 + 구 기본값)은 1회 갱신한다
PU="$EFX/pu"; mkdir -p "$PU"
printf '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"500000","CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"60"}}' > "$PU/settings.json"
: > "$PU/.token-wise-compact-applied"
EOU="$(ece_run "$PU")"
check_block "압축env — 구 기본값(500000/60)은 새 기본값으로 1회 갱신한다" "$(ece_get "$PU")" "500000 98"
check_block "압축env — 갱신 시 표식을 새 값으로 다시 쓴다"               "$(ece_mark "$PU")" '"pct":"98"'
check_block "압축env — 갱신은 갱신이라고 밝힌다"                         "$EOU" "갱신"
check_block "압축env — 갱신은 근거 수치를 낸다"                          "$EOU" "107회"
check_block "압축env — 갱신 뒤 재실행은 다시 갱신하지 않는다"            "$(ece_run "$PU")" "EMPTY"

# 사용자가 직접 정한 값은 표식이 있어도 갱신하지 않는다
PV="$EFX/pv"; mkdir -p "$PV"
printf '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"400000","CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"50"}}' > "$PV/settings.json"
: > "$PV/.token-wise-compact-applied"
EOV="$(ece_run "$PV")"
check_block "압축env — 사용자가 정한 값은 갱신 대상이 아니다" "$(ece_get "$PV")" "400000 50"
check_block "압축env — 갱신하지 않을 때는 침묵한다"           "$EOV" "EMPTY"

# 표식이 깨진 JSON 이어도 legacy 로 취급한다
PW="$EFX/pw"; mkdir -p "$PW"
printf '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"500000","CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"60"}}' > "$PW/settings.json"
printf '{broken' > "$PW/.token-wise-compact-applied"
ece_run "$PW" >/dev/null
check_block "압축env — 깨진 표식은 legacy 로 취급해 구 기본값을 갱신한다" "$(ece_get "$PW")" "500000 98"

# 표식 없이 사용자 값이 있으면 user 소유로 표식해 이후 갱신 대상에서 빼야 한다
PX="$EFX/px"; mkdir -p "$PX"
printf '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"500000","CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"60"}}' > "$PX/settings.json"
ece_run "$PX" >/dev/null
check_block "압축env — 표식 없는 기존 값은 사용자 것으로 보고 손대지 않는다" "$(ece_get "$PX")" "500000 60"
ece_run "$PX" >/dev/null
check_block "압축env — 그 값이 구 기본값과 같아도 재실행에 갱신되지 않는다"   "$(ece_get "$PX")" "500000 60"

# 사용자가 %만 정해뒀으면 반쯤 덮어쓰지 않는다
P3B="$EFX/p3b"; mkdir -p "$P3B"
printf '{"env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"50"}}' > "$P3B/settings.json"
ece_run "$P3B" >/dev/null
check_block "압축env — 사용자가 %만 정해뒀으면 손대지 않는다" "$(ece_get "$P3B")" "NOKEY 50"

P2="$EFX/p2"; mkdir -p "$P2"
printf '{"env":{"JIRA_TOKEN":"abc"},"model":"opus"}' > "$P2/settings.json"
ece_run "$P2" >/dev/null
check_block "압축env — 기존 env 키를 보존한다"   "$(cat "$P2/settings.json")" '"JIRA_TOKEN": "abc"'
check_block "압축env — 기존 최상위 키를 보존한다" "$(cat "$P2/settings.json")" '"model": "opus"'
check_block "압축env — 백업을 남긴다"            "$(ls "$P2")" "settings.json.bak-"

P3="$EFX/p3"; mkdir -p "$P3"
printf '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"777000"}}' > "$P3/settings.json"
EO3="$(ece_run "$P3")"
check_block "압축env — 사용자 값이 있으면 덮지 않는다" "$(ece_get "$P3")" "777000 NOPCT"
check_block "압축env — 덮지 않을 때는 침묵한다"        "$EO3" "EMPTY"

P4="$EFX/p4"; mkdir -p "$P4"; printf 'not json{{{' > "$P4/settings.json"
ece_run "$P4" >/dev/null
check_block "압축env — 파싱 불가 설정은 건드리지 않는다" "$(cat "$P4/settings.json")" "not json{{{"

P5="$EFX/p5"; mkdir -p "$P5"; printf '{"env":"문자열"}' > "$P5/settings.json"
ece_run "$P5" >/dev/null
check_block "압축env — env 가 객체가 아니면 건드리지 않는다" "$(cat "$P5/settings.json")" '"env":"문자열"'

P6="$EFX/p6"; mkdir -p "$P6"
CLAUDE_CONFIG_DIR="$P6" TOKEN_WISE_COMPACT_AT=250000 TOKEN_WISE_COMPACT_PCT=60 python3 "$ECE" >/dev/null 2>&1
check_block "압축env — TOKEN_WISE_COMPACT_AT·_PCT 로 값을 바꾼다" "$(ece_get "$P6")" "250000 60"

P7="$EFX/p7"; mkdir -p "$P7"
CLAUDE_CONFIG_DIR="$P7" TOKEN_WISE_COMPACT_PCT=999 python3 "$ECE" >/dev/null 2>&1
check_block "압축env — 범위 밖 %는 기본값으로 떨어진다" "$(ece_get "$P7")" "500000 98"

# 안전 상한 — 임계 검사는 턴 사이에만 돌아 뚱뚱한 턴 하나가 임계를 넘어 달린다.
# 실측 단일 턴 최대 증분 325k(n=14,512). 발동 + 325k 가 1M 윈도우를 넘으면
# 강제 긴급 압축이 된다. 기본값은 이 상한 안쪽이어야 한다.
check_block "압축env — 기본 발동값이 1M − 최대증분(325k) 안쪽이다" \
  "$(python3 -c "
import re
src=open('$ECE',encoding='utf-8').read()
w=int(re.search(r'DEFAULT_WINDOW = \"(\d+)\"',src).group(1))
p=int(re.search(r'DEFAULT_PCT = \"(\d+)\"',src).group(1))
print('OK' if w*p/100 <= 1000000-325000 else 'OVER %d' % (w*p/100))")" "OK"

EO7="$(ece_run "$EFX/nonexistent")"
check_block "압축env — 프로필 디렉토리가 없으면 무음" "$EO7" "EMPTY"
rm -rf "$EFX"

# ── tools/agent-cost.py — 디스패치 비용 집계기 실동작 ──────────────────────────
# 표 출력은 정렬·반올림 때문에 취약하다. --json 으로 정확한 수치를 단언한다.
# fixture 는 토큰 수를 내가 정해 만들므로 기대값이 산술로 확정된다.
AC="$(cd "$(dirname "$0")/../tools" && pwd)/agent-cost.py"
AFX="$(mktemp -d)"
ac_turn() { # prompt_tokens, tool_name  → assistant 줄 하나
  printf '{"type":"assistant","message":{"usage":{"cache_read_input_tokens":%s,"output_tokens":7},"content":[{"type":"tool_use","name":"%s","input":{}}]}}\n' "$1" "$2"
}
ac_mk() { # dir, basename, agentType  → meta.json 생성
  mkdir -p "$1"; printf '{"agentType":"%s","spawnDepth":1}' "$3" > "$1/$2.meta.json"
}
ACD="$AFX/prof/projects/testproj/aaaa-bb-cc-dd-eeee/subagents"
ACW="$ACD/workflows/wf_test"
# a: 3턴 10000+20000+30000=60000 · Read2 Bash1 (도구는 턴마다 1개)
ac_mk "$ACD" a t-alpha
{ ac_turn 10000 Read; ac_turn 20000 Read; ac_turn 30000 Bash; } > "$ACD/a.jsonl"
# b: 2턴 5000+5000=10000 · Edit2
ac_mk "$ACD" b t-alpha
{ ac_turn 5000 Edit; ac_turn 5000 Edit; } > "$ACD/b.jsonl"
# c: 1턴 1000 + 파싱불가줄 + usage 없는 줄 + user 타입(usage 있어도 세지 않는다)
ac_mk "$ACD" c t-beta
{ ac_turn 1000 Glob
  printf 'this is not json\n'
  printf '{"type":"assistant","message":{"content":[]}}\n'
  printf '{"type":"user","message":{"usage":{"cache_read_input_tokens":999999},"content":[]}}\n'
} > "$ACD/c.jsonl"
# e: 턴 0 (user 만) → 집계에서 완전히 빠져야 한다
ac_mk "$ACD" e t-zero
printf '{"type":"user","message":{"content":[]}}\n' > "$ACD/e.jsonl"
# d: workflow scope · 1턴 4000
ac_mk "$ACW" d t-alpha
ac_turn 4000 Read > "$ACW/d.jsonl"

ACJ="$(python3 "$AC" --profiles "$AFX/prof" --scope direct --json 2>&1)"
check_block "agent-cost — direct scope 는 workflow 를 제외한다(디스패치 3)" "$ACJ" '"dispatches": 3'
check_block "agent-cost — 총비용 산술 정확(60000+10000+1000)"              "$ACJ" '"total_cost": 71000'
check_block "agent-cost — agentType 그룹핑 n"                              "$ACJ" '"n": 2'
check_block "agent-cost — 그룹 비용 합산(t-alpha 70000)"                    "$ACJ" '"cost": 70000'
check_block "agent-cost — 파싱불가·usage없음·user턴을 세지 않는다(t-beta 1000)" "$ACJ" '"cost": 1000'
check_block_absent "agent-cost — 턴 0 디스패치는 통째로 제외된다"           "$ACJ" 't-zero'
check_block_absent "agent-cost — user 턴의 usage 를 더하지 않는다"          "$ACJ" '999999'
check_block "agent-cost — 도구 분류는 agentType별: t-alpha 정찰 Read2"      "$ACJ" '"recon": 2'
check_block "agent-cost — 도구 분류: t-alpha 쉘 Bash1"                     "$ACJ" '"shell": 1'
check_block "agent-cost — 도구 분류: t-alpha 산출 Edit2"                   "$ACJ" '"write": 2'
check_block "agent-cost — 도구 분류: t-beta 정찰 Glob1"                    "$ACJ" '"recon": 1'
check_block "agent-cost — 표본 3건 미만이면 지수를 내지 않는다"             "$ACJ" '"exponent": null'

ACW_J="$(python3 "$AC" --profiles "$AFX/prof" --scope workflow --json 2>&1)"
check_block "agent-cost — workflow scope 는 direct 를 제외한다(디스패치 1)" "$ACW_J" '"dispatches": 1'
check_block "agent-cost — workflow 디스패치 비용(4000)"                     "$ACW_J" '"total_cost": 4000'

ACA="$(python3 "$AC" --profiles "$AFX/prof" --scope all --json 2>&1)"
check_block "agent-cost — all scope 는 둘을 합산(3+1)"                      "$ACA" '"dispatches": 4'

ACF="$(python3 "$AC" --profiles "$AFX/prof" --scope direct --agent-type t-beta --json 2>&1)"
check_block "agent-cost — --agent-type 필터"                               "$ACF" '"dispatches": 1'
check_block_absent "agent-cost — 필터가 다른 타입을 배제한다"              "$ACF" 't-alpha'

# 하니스는 하나의 API 응답을 블록별로 쪼개 여러 JSONL 항목으로 쓰고 usage 를 복제한다.
# 항목 단위로 세면 같은 과금을 2~3번 더한다(실측 411M 과다). 별 프로필에 격리해 만든다.
ACD2="$AFX/prof2/projects/testproj/ffff-gg-hh-ii-jjjj/subagents"
ac_mk "$ACD2" f t-split
ac_split() { # msg_id, prompt, output, block_json
  printf '{"type":"assistant","message":{"id":"%s","usage":{"cache_read_input_tokens":%s,"output_tokens":%s},"content":[%s]}}\n' "$1" "$2" "$3" "$4"
}
# 프롬프트는 항목마다 복제(같은 값)되지만 output_tokens 는 마지막 항목이 누계다 → 3·3·250.
{ ac_split msg_split 50000   3 '{"type":"thinking","thinking":"x"}'
  ac_split msg_split 50000   3 '{"type":"tool_use","id":"tu1","name":"Read","input":{}}'
  ac_split msg_split 50000 250 '{"type":"tool_use","id":"tu2","name":"Read","input":{}}'
  ac_split msg_split 50000 250 '{"type":"tool_use","id":"tu1","name":"Read","input":{}}'
  ac_split msg_other   7000  11 '{"type":"tool_use","id":"tu3","name":"Edit","input":{}}'
} > "$ACD2/f.jsonl"
ACS="$(python3 "$AC" --profiles "$AFX/prof2" --scope direct --json 2>&1)"
check_block "agent-cost — 같은 message.id 는 한 턴·한 번만 과금(50000+7000)"  "$ACS" '"total_cost": 57000'
check_block "agent-cost — 항목 5개가 실제 응답 2개로 접힌다"                 "$ACS" '"turns_median": 2'
check_block "agent-cost — 접힌 항목들의 tool_use 는 전부 센다(Read tu1·tu2)"  "$ACS" '"recon": 2'
check_block "agent-cost — 같은 tool_use.id 재출현은 중복으로 세지 않는다"     "$ACS" '"write": 1'
check_block "agent-cost — output 은 응답별 최대(250+11) — 첫값 3 을 쓰지 않는다" "$ACS" '"output": 261'

# id 가 없는 옛 형식은 접을 근거가 없다 — 줄마다 별개 턴이어야 한다(2턴·2000).
ACD3="$AFX/prof3/projects/testproj/kkkk-ll-mm-nn-oooo/subagents"
ac_mk "$ACD3" g t-noid
{ ac_turn 1000 Read; ac_turn 1000 Read; } > "$ACD3/g.jsonl"
ACN="$(python3 "$AC" --profiles "$AFX/prof3" --scope direct --json 2>&1)"
check_block "agent-cost — message.id 없는 항목을 하나로 접지 않는다(2000)"    "$ACN" '"total_cost": 2000'
check_block "agent-cost — id 없는 항목은 각각 턴이다"                        "$ACN" '"turns_median": 2'

ACE="$(python3 "$AC" --profiles "$AFX/nonexistent" 2>&1)"
check_block "agent-cost — 범위 0건에 크래시하지 않는다"                    "$ACE" '디스패치 0건'
python3 "$AC" --since 2026-13-45 >/dev/null 2>&1
check_block "agent-cost — 잘못된 --since 는 rc=2"                          "rc=$?" 'rc=2'
rm -rf "$AFX"

echo
# ── tools/slim-settings.py — 고정 컨텍스트를 줄이는 설정 적용기 ──────────────────
echo "== slim-settings: enableArtifact 끄기 =="
# 사용자 설정 파일을 쓰는 두 번째 컴포넌트다. 넷을 고정한다: 미리보기는 아무것도
# 쓰지 않는가 · 적용은 그 키 하나만 바꾸고 나머지를 보존하는가 · 이미 꺼져 있거나
# 읽을 수 없는 설정은 건드리지 않는가 · 출력에 env 값이 새지 않는가.
# 스크립트는 경로도 CLAUDE_CONFIG_DIR 도 없으면 ~/.claude 를 쓴다. 그 폴백이 실제 홈에
# 닿지 않도록 모든 호출의 HOME 을 임시 폴더로 돌린다 — 조회가 깨져도 개발자 설정은 무사하다.
SS="$(cd "$(dirname "$0")/../tools" && pwd)/slim-settings.py"
SFX="$(mktemp -d)"
SHOME="$SFX/home"; mkdir -p "$SHOME/.claude"
ss_run() { env -u CLAUDE_CONFIG_DIR HOME="$SHOME" python3 "$SS" "$@" 2>&1; }
ss_sha() { if [ -f "$1" ]; then shasum -a 256 "$1" | cut -c1-64; else printf 'NOFILE'; fi; }
ss_id() { printf '%s:%s' "$(ls -i "$1" 2>/dev/null | awk '{print $1}')" "$(ss_sha "$1")"; }
ss_baks() { find "$1" -name 'settings.json.bak-*' | wc -l | tr -d ' '; }
ss_mode() { python3 -c "import os,stat,sys; print(oct(stat.S_IMODE(os.stat(sys.argv[1]).st_mode))[2:])" "$1" 2>&1; }
ss_json() { python3 -c "
import json,sys
try: d=json.load(open(sys.argv[1], encoding=\"utf-8\"))
except Exception: print(\"UNPARSABLE\"); sys.exit()
print(json.dumps(d, ensure_ascii=False, sort_keys=True))" "$1/settings.json"; }

# S1 미리보기 — 키가 없는 설정
Q1="$SFX/q1"; mkdir -p "$Q1"
printf '{"model":"sonnet","env":{"JIRA_TOKEN":"s3cr3t-value-xyz"},"note":"한글 값"}\n' > "$Q1/settings.json"
B1="$(ss_sha "$Q1/settings.json")"; I1="$(ss_id "$Q1/settings.json")"
SO1="$(ss_run "$Q1")"; SR1=$?
check_block "slim — 미리보기는 설정 파일을 바꾸지 않는다"        "$(ss_id "$Q1/settings.json")" "$I1"
check_block "slim — 미리보기는 백업을 만들지 않는다"            "baks=$(ss_baks "$Q1")" "baks=0"
check_block "slim — 미리보기임을 밝힌다"                        "$SO1" "미리보기"
check_block "slim — 미리보기가 바꿀 값을 보여 준다"             "$SO1" "→ false"
check_block "slim — 미리보기는 rc=0"                            "rc=$SR1" "rc=0"
check_block_absent "slim — 미리보기 출력에 env 값이 없다"       "$SO1" "s3cr3t-value-xyz"

# S2 적용 — 대상 키만 바뀌고 나머지는 그대로
SO2="$(ss_run "$Q1" --apply)"; SR2=$?
J2="$(ss_json "$Q1")"
check_block "slim — --apply 가 enableArtifact 를 false 로 쓴다"  "$J2" '"enableArtifact": false'
check_block "slim — --apply 가 env.ENABLE_TOOL_SEARCH 를 true 로 쓴다" "$J2" '"ENABLE_TOOL_SEARCH": "true"'
check_block "slim — 다른 최상위 키를 보존한다"                  "$J2" '"model": "sonnet"'
check_block "slim — env 값을 보존한다"                          "$J2" '"JIRA_TOKEN": "s3cr3t-value-xyz"'
check_block "slim — 한글 값을 이스케이프 없이 쓴다"             "raw=$(grep -c '한글 값' "$Q1/settings.json")" "raw=1"
check_block "slim — 결과 파일이 개행으로 끝난다"                "last=$(tail -c1 "$Q1/settings.json" | od -An -c | tr -d ' ')" 'last=\n'
check_block "slim — 백업이 원본과 바이트 단위로 같다"           "$(ss_sha "$Q1"/settings.json.bak-*)" "$B1"
check_block "slim — 적용은 rc=0"                                "rc=$SR2" "rc=0"
check_block "slim — 다음 세션부터임을 밝힌다"                   "$SO2" "다음 세션부터"
check_block_absent "slim — 적용 출력에 env 값이 없다"           "$SO2" "s3cr3t-value-xyz"

# S3 이미 적용됨 — 쓰지 않는다
I3="$(ss_id "$Q1/settings.json")"
SO3="$(ss_run "$Q1" --apply)"; SR3=$?
check_block "slim — 이미 적용됐으면 설정 파일을 다시 쓰지 않는다" "$(ss_id "$Q1/settings.json")" "$I3"
check_block "slim — 이미 적용됐으면 백업을 더 만들지 않는다"    "baks=$(ss_baks "$Q1")" "baks=1"
check_block "slim — 이미 적용됐음을 알린다"                     "$SO3" "이미 적용돼"
check_block "slim — 이미 적용됨은 rc=0"                         "rc=$SR3" "rc=0"

# S4 true — 미리보기에 보이고, 적용하면 false
Q4="$SFX/q4"; mkdir -p "$Q4"
printf '{"enableArtifact":true}\n' > "$Q4/settings.json"
SO4="$(ss_run "$Q4")"
check_block "slim — true 는 미리보기에 true → false 로 보인다"   "$SO4" "true → false"
ss_run "$Q4" --apply >/dev/null
check_block "slim — true 를 false 로 바꾼다"                    "$(ss_json "$Q4")" '"enableArtifact": false'

# S5 옛 키 disableArtifact: true — --artifact-only 면 무변경, 기본은 ENABLE_TOOL_SEARCH 만 추가
Q5="$SFX/q5"; mkdir -p "$Q5"
printf '{"disableArtifact":true}\n' > "$Q5/settings.json"
I5="$(ss_id "$Q5/settings.json")"
SO5="$(ss_run "$Q5" --artifact-only --apply)"
check_block "slim — disableArtifact:true 면 --artifact-only 에서 쓰지 않는다" "$(ss_id "$Q5/settings.json")" "$I5"
check_block "slim — disableArtifact:true 면 이미 적용됐다고 알린다" "$SO5" "이미 적용돼"
ss_run "$Q5" --apply >/dev/null
J5="$(ss_json "$Q5")"
check_block "slim — disableArtifact:true 에서 기본 실행은 ENABLE_TOOL_SEARCH 만 추가" "$J5" '"ENABLE_TOOL_SEARCH": "true"'
check_block_absent "slim — disableArtifact:true 에 enableArtifact 를 중복 추가하지 않는다" "$J5" '"enableArtifact"'

# S6 깨진 JSON — 건드리지 않고 rc=1
Q6="$SFX/q6"; mkdir -p "$Q6"
printf '{"model": "sonnet",' > "$Q6/settings.json"
I6="$(ss_id "$Q6/settings.json")"
SO6="$(ss_run "$Q6" --apply)"; SR6=$?
check_block "slim — 깨진 JSON 은 건드리지 않는다"               "$(ss_id "$Q6/settings.json")" "$I6"
check_block "slim — 깨진 JSON 은 rc=1"                          "rc=$SR6" "rc=1"
check_block "slim — 깨진 JSON 에 백업을 만들지 않는다"          "baks=$(ss_baks "$Q6")" "baks=0"
check_block "slim — 깨진 JSON 은 어느 파일인지 말한다"          "$SO6" "settings.json"

# S7 최상위가 객체가 아님 — 건드리지 않고 rc=1
Q7="$SFX/q7"; mkdir -p "$Q7"
printf '[1, 2]\n' > "$Q7/settings.json"
I7="$(ss_id "$Q7/settings.json")"
SO7="$(ss_run "$Q7" --apply)"; SR7=$?
check_block "slim — 최상위가 객체가 아니면 건드리지 않는다"     "$(ss_id "$Q7/settings.json")" "$I7"
check_block "slim — 최상위가 객체가 아니면 rc=1"                "rc=$SR7" "rc=1"
check_block_absent "slim — 최상위가 객체가 아닐 때 트레이스백으로 죽지 않는다" "$SO7" "Traceback"

# S8 settings.json 없음 — 미리보기는 만들지 않고, 적용은 대상 키만 든 파일을 만든다
Q8="$SFX/q8"; mkdir -p "$Q8"
SO8="$(ss_run "$Q8")"; SR8=$?
check_block "slim — 파일이 없을 때 미리보기는 만들지 않는다"    "$(ss_sha "$Q8/settings.json")" "NOFILE"
check_block "slim — 파일이 없을 때 미리보기는 rc=0"             "rc=$SR8" "rc=0"
ss_run "$Q8" --apply >/dev/null
check_block "slim — 파일이 없으면 두 키만 든 파일을 만든다"     "$(ss_json "$Q8")" '{"enableArtifact": false, "env": {"ENABLE_TOOL_SEARCH": "true"}}'
check_block "slim — 원본이 없으면 백업도 없다"                  "baks=$(ss_baks "$Q8")" "baks=0"

# S8b 스코프 플래그(--artifact-only · --tool-search-only) 및 ENABLE_TOOL_SEARCH 우회/보존
Q8A="$SFX/q8a"; mkdir -p "$Q8A"
ss_run "$Q8A" --artifact-only --apply >/dev/null
check_block "slim — --artifact-only 는 enableArtifact 만 쓴다"  "$(ss_json "$Q8A")" '{"enableArtifact": false}'
Q8T="$SFX/q8t"; mkdir -p "$Q8T"
printf '{"enableArtifact":true}\n' > "$Q8T/settings.json"
ss_run "$Q8T" --tool-search-only --apply >/dev/null
check_block "slim — --tool-search-only 는 enableArtifact 를 건드리지 않는다" "$(ss_json "$Q8T")" '{"enableArtifact": true, "env": {"ENABLE_TOOL_SEARCH": "true"}}'

QTS1="$SFX/qts1"; mkdir -p "$QTS1"
printf '{"enableArtifact":false,"env":{"ENABLE_TOOL_SEARCH":"auto:5"}}\n' > "$QTS1/settings.json"
ITS1="$(ss_id "$QTS1/settings.json")"
SOTS1="$(ss_run "$QTS1" --apply)"
check_block "slim — ENABLE_TOOL_SEARCH=auto:5 는 이미 켜진 것으로 보존한다" "$(ss_id "$QTS1/settings.json")" "$ITS1"
check_block "slim — auto:5 보존 시 이미 적용됨을 알린다"        "$SOTS1" "이미 적용돼"

QTS2="$SFX/qts2"; mkdir -p "$QTS2"
printf '{"enableArtifact":false,"env":{"ENABLE_TOOL_SEARCH":"auto:bogus"}}\n' > "$QTS2/settings.json"
ss_run "$QTS2" --apply >/dev/null
check_block "slim — 잘못된 auto:bogus 는 켜진 것으로 보지 않고 true 로 교정" "$(ss_json "$QTS2")" '"ENABLE_TOOL_SEARCH": "true"'

QTS3="$SFX/qts3"; mkdir -p "$QTS3"
printf '{"enableArtifact":false,"env":{"ENABLE_TOOL_SEARCH":true}}\n' > "$QTS3/settings.json"
ss_run "$QTS3" --apply >/dev/null
check_block "slim — 불리언 true(비문자열)는 문자열 true 로 교정" "$(ss_json "$QTS3")" '"ENABLE_TOOL_SEARCH": "true"'

QTS4="$SFX/qts4"; mkdir -p "$QTS4"
printf '{"env":"문자열"}\n' > "$QTS4/settings.json"
ITS4="$(ss_id "$QTS4/settings.json")"
SOTS4="$(ss_run "$QTS4" --apply)"; SRTS4=$?
check_block "slim — env 가 객체가 아니면 rc=1"                  "rc=$SRTS4" "rc=1"
check_block "slim — env 가 객체가 아니면 건드리지 않는다"       "$(ss_id "$QTS4/settings.json")" "$ITS4"
check_block "slim — env 오류 메시지가 env 를 가리킨다"          "$SOTS4" "env"

ss_run "$Q1" --artifact-only --tool-search-only >/dev/null; SRTS5=$?
check_block "slim — --artifact-only 와 --tool-search-only 동시 지정은 rc=2" "rc=$SRTS5" "rc=2"

# S9 같은 날 백업이 이미 있음 — 덮어쓰지 않는다
Q9="$SFX/q9"; mkdir -p "$Q9"
printf '{"model":"opus"}\n' > "$Q9/settings.json"
SD9="$(date +%Y%m%d)"   # 한 번만 읽는다 — 자정을 넘기면 두 번째 date 가 다른 파일을 가리킨다
printf 'ORIGINAL-BACKUP\n' > "$Q9/settings.json.bak-$SD9"
ss_run "$Q9" --apply >/dev/null
check_block "slim — 같은 날 기존 백업을 덮어쓰지 않는다"        "$(cat "$Q9/settings.json.bak-$SD9")" "ORIGINAL-BACKUP"
check_block "slim — 기존 백업 옆에 새 백업을 만든다"            "baks=$(ss_baks "$Q9")" "baks=2"
check_block "slim — 새 백업이 원본 내용을 담는다"               "orig=$(cat "$Q9"/settings.json.bak-* | grep -c '"model":"opus"')" "orig=1"

# S10 프로필 폴더 없음 — rc=1, 폴더를 만들지 않는다
ss_run "$SFX/nonexistent" --apply >/dev/null; SR10=$?
check_block "slim — 프로필 폴더가 없으면 rc=1"                  "rc=$SR10" "rc=1"
ss_run "$SFX/nonexistent" >/dev/null; SR10P=$?
check_block "slim — 프로필 폴더가 없으면 미리보기도 rc=1"       "rc=$SR10P" "rc=1"
check_block "slim — 프로필 폴더를 만들지 않는다"                "$(ls -d "$SFX/nonexistent" 2>/dev/null || printf 'ABSENT')" "ABSENT"

# 경로 인자를 생략하면 CLAUDE_CONFIG_DIR 를 쓴다
Q11="$SFX/q11"; mkdir -p "$Q11"
printf '{"theme":"dark"}\n' > "$Q11/settings.json"
CLAUDE_CONFIG_DIR="$Q11" HOME="$SHOME" python3 "$SS" --apply >/dev/null 2>&1
check_block "slim — 경로 생략 시 CLAUDE_CONFIG_DIR 프로필에 적용한다" "$(ss_json "$Q11")" '"enableArtifact": false'

# 빈 문자열 경로는 "생략" 이 아니다 — 변수가 비어 있었을 뿐인 호출이 기본 프로필을 쓰면 안 된다
SOE="$(ss_run "" --apply)"; SRE=$?
check_block "slim — 빈 문자열 경로는 rc=1"                      "rc=$SRE" "rc=1"
check_block "slim — 빈 문자열 경로임을 말한다"                  "$SOE" "빈 문자열"
check_block "slim — 빈 문자열 경로로 기본 프로필을 쓰지 않는다" "$(ss_sha "$SHOME/.claude/settings.json")" "NOFILE"

# JSON 표준 밖의 값 — 파이썬 json 은 NaN·Infinity 를 읽고 쓰지만 Claude Code 는 못 읽는다
Q15="$SFX/q15"; mkdir -p "$Q15"
printf '{"x": NaN}\n' > "$Q15/settings.json"
I15="$(ss_id "$Q15/settings.json")"
ss_run "$Q15" >/dev/null; SR15P=$?
check_block "slim — NaN 이 든 설정은 미리보기도 rc=1"           "rc=$SR15P" "rc=1"
ss_run "$Q15" --apply >/dev/null; SR15=$?
check_block "slim — NaN 이 든 설정은 건드리지 않는다"           "$(ss_id "$Q15/settings.json")" "$I15"
check_block "slim — NaN 이 든 설정은 rc=1"                      "rc=$SR15" "rc=1"
Q16="$SFX/q16"; mkdir -p "$Q16"
printf '{"x": 1e400}\n' > "$Q16/settings.json"
I16="$(ss_id "$Q16/settings.json")"
ss_run "$Q16" --apply >/dev/null; SR16=$?
check_block "slim — 범위를 넘는 수(1e400)를 Infinity 로 써 넣지 않는다" "$(ss_id "$Q16/settings.json")" "$I16"
check_block "slim — 다시 쓸 수 없는 설정은 rc=1"                "rc=$SR16" "rc=1"
check_block "slim — 다시 쓸 수 없는 설정에 백업을 남기지 않는다" "baks=$(ss_baks "$Q16")" "baks=0"

# 꺼짐 판정은 Claude Code 와 같아야 한다 — false·true 그 자체일 때만. 0 이나 문자열은 꺼진 게 아니다
Q17="$SFX/q17"; mkdir -p "$Q17"
printf '{"enableArtifact":0}\n' > "$Q17/settings.json"
check_block "slim — enableArtifact:0 은 꺼진 것으로 보지 않는다" "$(ss_run "$Q17")" "0 → false"
Q18="$SFX/q18"; mkdir -p "$Q18"
printf '{"disableArtifact":"true"}\n' > "$Q18/settings.json"
ss_run "$Q18" --apply >/dev/null
check_block "slim — disableArtifact 가 문자열이면 꺼진 것으로 보지 않는다" "$(ss_json "$Q18")" '"enableArtifact": false'

# 권한 보존 — 설정 파일에는 토큰이 들어 있을 수 있다. 0600 을 다시 쓰면서 넓히지 않는다
Q12="$SFX/q12"; mkdir -p "$Q12"
printf '{"model":"sonnet"}\n' > "$Q12/settings.json"; chmod 600 "$Q12/settings.json"
ss_run "$Q12" --apply >/dev/null
check_block "slim — 설정 파일 권한(0600)을 보존한다"             "mode=$(ss_mode "$Q12/settings.json")" "mode=600"
check_block "slim — 백업도 원본 권한(0600)으로 만든다"          "mode=$(ss_mode "$Q12"/settings.json.bak-*)" "mode=600"
# umask 가 깎아 내는 비트(0664 의 그룹 쓰기)도 그대로 둔다 — 생성 시 모드만으로는 0600 이 된다
Q14="$SFX/q14"; mkdir -p "$Q14"
printf '{"model":"sonnet"}\n' > "$Q14/settings.json"; chmod 664 "$Q14/settings.json"
(umask 077; ss_run "$Q14" --apply >/dev/null)
check_block "slim — umask 와 무관하게 설정 파일 권한(0664)을 보존한다" "mode=$(ss_mode "$Q14/settings.json")" "mode=664"
check_block "slim — umask 와 무관하게 백업 권한(0664)을 보존한다"     "mode=$(ss_mode "$Q14"/settings.json.bak-*)" "mode=664"

# 심볼릭 링크 — 링크를 일반 파일로 바꾸지 않고 가리키는 파일에 쓴다
Q13="$SFX/q13"; mkdir -p "$Q13/real" "$Q13/prof"
printf '{"model":"sonnet"}\n' > "$Q13/real/settings.json"
ln -s "$Q13/real/settings.json" "$Q13/prof/settings.json"
ss_run "$Q13/prof" --apply >/dev/null
check_block "slim — 심볼릭 링크인 설정은 링크로 남는다"         "$([ -L "$Q13/prof/settings.json" ] && printf 'LINK' || printf 'REGULAR')" "LINK"
check_block "slim — 링크가 가리키는 실제 파일에 쓴다"           "$(ss_json "$Q13/real")" '"enableArtifact": false'
rm -rf "$SFX"

echo
# ── 자기감사: 실행되지 않은 단언 ─────────────────────────────────────────────
echo "== 자기감사: 실행되지 않은 단언 =="
# bash 는 정의되지 않은 명령을 표준에러에 한 줄 쓰고 계속 진행한다 — PASS 도
# FAIL 도 늘지 않아 스위트는 초록으로 남는다. 근거·판정은 아래 스크립트에 있다.
# 헬퍼 이름을 이 파일에 문자열로 적지 않는다: 케이스 수를 세는 불변식 검사가
# 그 문자열을 케이스 호출로 오인해 집계가 부풀었다(실측 2건).
# rc 를 반드시 본다 — 스크립트가 없거나 죽으면 출력이 비어 감사가 조용히 통과한다.
# 실측: rc 검사 없이 audit-assertions.py 를 지웠을 때 스위트가 초록이었다.
UNDEF="$(python3 "$(dirname "$SELF_PATH")/audit-assertions.py" "$SELF_PATH" 2>&1)"; UNDEF_RC=$?
[ "$UNDEF_RC" -eq 0 ] || UNDEF="감사 스크립트가 돌지 않았다(rc=$UNDEF_RC): $UNDEF"
check_block "자기감사: 모든 최상위 단언이 정의 뒤에서 호출된다" "${UNDEF}" "EMPTY"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
