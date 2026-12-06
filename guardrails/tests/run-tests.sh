#!/usr/bin/env bash
# guardrails 훅 테스트 — 스펙 케이스 기준
# (protect_branches 25 / block_secrets 8 / baseline+audit 8 / git-hooks 7
#  / assert_context 9 / confirm_destructive 132 / contract_sync_check 15
#  / hooks.json 배선 1 / 공유 헬퍼 회귀 6 / 비정상 입력 방어 1 / 자기감사 1 = 213)
set -u

# FIND-3: 앰비언트 GUARDRAILS_* 가 남아 있으면 PASS 수가 코드가 아니라 개발자 셸의
# 성질이 된다. 실측: DESTRUCTIVE_OFF=1 → 87/41, PROTECTED_BRANCHES='release/*' → 111/17.
# 플러그인이 스스로 문서화한 환경변수라 실제로 설정해 둔 머신이 존재한다.
# 이름을 열거하지 않고 접두사로 지우므로 변수가 추가돼도 뒤처지지 않는다.
for _gr_name in $(env | grep '^GUARDRAILS_' | cut -d= -f1); do
  unset "$_gr_name"
done
unset _gr_name

SCRIPTS="$(cd "$(dirname "$0")/../hooks/scripts" && pwd)"
SELF_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
PASS=0; FAIL=0


assert_exit() { # name, expected_exit, actual_exit
  if [ "$2" -eq "$3" ]; then PASS=$((PASS+1)); echo "  ok: $1"
  else FAIL=$((FAIL+1)); echo "  FAIL: $1 (expected exit $2, got $3)"; fi
}

assert_ask() { # name, command, cwd — exit 0 + stdout JSON permissionDecision=="ask"
  local name="$1" out rc
  out="$(json_bash "$2" "$3" | python3 "$SCRIPTS/protect_branches.py" 2>/dev/null)"; rc=$?
  if [ "$rc" -eq 0 ] && printf '%s' "$out" | python3 -c '
import json, sys
try:
    d = json.loads(sys.stdin.read())
    sys.exit(0 if d.get("hookSpecificOutput", {}).get("permissionDecision") == "ask" else 1)
except Exception:
    sys.exit(1)
'; then
    PASS=$((PASS+1)); echo "  ok: $name"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $name (rc=$rc out='$out')"
  fi
}

json_bash() { # command, cwd
  printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' \
    "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")" \
    "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$2")"
}

make_repo() { # branch → echoes repo path
  local d; d="$(mktemp -d)"
  git -C "$d" init -q -b "$1"
  git -C "$d" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  echo "$d"
}

echo "== protect_branches.py =="
MAIN_REPO="$(make_repo main)"
FEAT_REPO="$(make_repo dev-test)"
DEVELOP_REPO="$(make_repo develop)"
RELEASE_REPO="$(make_repo release/1.2.0)"

run_pb() { json_bash "$1" "$2" | python3 "$SCRIPTS/protect_branches.py" 2>/dev/null; echo $?; }

assert_exit "main에서 git commit 차단"            2 "$(run_pb 'git commit -m "x"' "$MAIN_REPO")"
assert_ask "D4: develop에서 git commit → ask"     'git add . && git commit -m x' "$DEVELOP_REPO"
assert_ask "D4: release/*에서 git commit → ask"   'git commit -am x' "$RELEASE_REPO"
assert_exit "dev-test에서 git commit 허용"        0 "$(run_pb 'git commit -m x' "$FEAT_REPO")"
assert_exit "push origin master 차단 (어느 브랜치서든)" 2 "$(run_pb 'git push origin master' "$FEAT_REPO")"
assert_exit "push origin HEAD:main 차단"          2 "$(run_pb 'git push origin HEAD:main' "$FEAT_REPO")"
assert_ask "D4: push refs/heads/develop → ask"    'git push origin HEAD:refs/heads/develop' "$FEAT_REPO"
assert_exit "push origin dev-test 허용"           0 "$(run_pb 'git push origin dev-test' "$FEAT_REPO")"
assert_exit "push 태그(v1.0.0) 허용 — prd 배포 트리거" 0 "$(run_pb 'git push origin v1.0.0' "$FEAT_REPO")"
assert_exit "인자 없는 push, 현재 브랜치 main → 차단" 2 "$(run_pb 'git push' "$MAIN_REPO")"
assert_exit "git 아닌 명령 허용"                   0 "$(run_pb 'ls -la && kubectl get pods' "$MAIN_REPO")"
assert_exit "환경변수 오버라이드로 main 허용"      0 "$(json_bash 'git commit -m x' "$MAIN_REPO" | GUARDRAILS_PROTECTED_BRANCHES='release/*' python3 "$SCRIPTS/protect_branches.py" 2>/dev/null; echo $?)"
# 리뷰 발견 G1~G5 회귀 케이스
assert_exit "G1: 커밋 메시지에 'push origin main' 문구 — feature에서 허용" 0 "$(run_pb 'git commit -m "docs: explain how to push origin main safely"' "$FEAT_REPO")"
assert_exit "G1b: push -u origin main 차단 유지"   2 "$(run_pb 'git push -u origin main' "$FEAT_REPO")"
assert_exit "G3: force refspec +main 차단"         2 "$(run_pb 'git push origin +main' "$FEAT_REPO")"
BOTH_REPO="$(make_repo main)"; git -C "$BOTH_REPO" checkout -q -b dev-test
assert_exit "G4: push --all에 보호 브랜치 포함 시 차단" 2 "$(run_pb 'git push --all origin' "$BOTH_REPO")"
assert_exit "G5: git -C <main-repo> commit — cwd가 feature여도 차단" 2 "$(run_pb "git -C $MAIN_REPO commit -m x" "$FEAT_REPO")"
# D3 회귀 케이스: --force-with-lease bare/=ref 형태의 PUSH_OPTS_WITH_VALUE 오분류로 인한 우회
assert_exit "D3: --force-with-lease origin feature:main (bare) 차단" 2 "$(run_pb 'git push --force-with-lease origin feature:main' "$FEAT_REPO")"
assert_exit "D3: --force-with-lease=ref origin main 차단"           2 "$(run_pb 'git push --force-with-lease=ref origin main' "$FEAT_REPO")"
assert_exit "D3: --force-with-lease origin dev-test 허용"           0 "$(run_pb 'git push --force-with-lease origin dev-test' "$FEAT_REPO")"
# F3 회귀 케이스: 복합 명령 브랜치 컨텍스트 추적
assert_exit "F3: checkout -b feat && commit 허용 (main 위에서 실행돼도)" 0 "$(run_pb 'git checkout -b feat && git commit -m x' "$MAIN_REPO")"
assert_exit "F3: checkout main && commit 차단"     2 "$(run_pb 'git checkout main && git commit -m x' "$FEAT_REPO")"
assert_exit "F3: checkout README.md(pathspec) && commit — main 위 차단 유지" 2 "$(run_pb 'git checkout README.md && git commit -m x' "$MAIN_REPO")"
assert_exit "F3: checkout -b feat && git -C <다른 main repo> commit 차단" 2 "$(run_pb "git checkout -b feat && git -C $MAIN_REPO commit -m x" "$FEAT_REPO")"
assert_exit "F3: checkout -b feat; commit; checkout main; commit — 차단" 2 "$(run_pb 'git checkout -b feat; git commit -m x; git checkout main; git commit -m y' "$MAIN_REPO")"

echo "== block_secrets.py =="
run_bs() { printf '%s' "$1" | python3 "$SCRIPTS/block_secrets.py" 2>/dev/null; echo $?; }
mk_write() { python3 -c 'import json,sys;print(json.dumps({"tool_name":"Write","tool_input":{"file_path":"/tmp/t.md","content":sys.argv[1]}}))' "$1"; }
mk_edit()  { python3 -c 'import json,sys;print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":"/tmp/t.md","old_string":"a","new_string":sys.argv[1]}}))' "$1"; }

assert_exit "Write에 GitLab PAT 차단"     2 "$(run_bs "$(mk_write 'token: glpat-Abc123XyzQwer_-9tuv')")"
assert_exit "Write에 Slack 토큰 차단"     2 "$(run_bs "$(mk_write 'SLACK=xoxb-1234567890-abcDEF')")"
assert_exit "Edit에 AWS 키 차단"          2 "$(run_bs "$(mk_edit 'key=AKIAIOSFODNN7EXAMPL0')")"
assert_exit "Write에 Private key 차단"    2 "$(run_bs "$(mk_write '-----BEGIN RSA PRIVATE KEY-----')")"
assert_exit "placeholder(glpat-xxxx...) 허용" 0 "$(run_bs "$(mk_write 'token: glpat-xxxxxxxxxxxxxxxxxxxx')")"
assert_exit "<GITLAB_TOKEN> 표기 허용"    0 "$(run_bs "$(mk_write 'curl -H \"PRIVATE-TOKEN: <GITLAB_TOKEN>\"')")"
assert_exit "일반 내용 허용"              0 "$(run_bs "$(mk_write '평범한 마크다운 내용입니다')")"
assert_exit "G2: 태그로 감싼 실제 시크릿 차단" 2 "$(run_bs "$(mk_write '<token>glpat-Abc123XyzQwerRealSecret9</token>')")"

echo "== record_agent_baseline.py + post_agent_git_audit.py (D2: 행위 기반) =="
AUDIT_REPO="$(make_repo dev-test)"
SESSION_ID="test-session-$$"
BASELINE_HASH="$(python3 -c 'import hashlib,sys;print(hashlib.md5(sys.argv[1].encode()).hexdigest()[:8])' "$AUDIT_REPO")"
BASELINE_FILE="/tmp/guardrails-baseline-${SESSION_ID}-${BASELINE_HASH}.json"
rm -f "$BASELINE_FILE"

json_agent() { # session_id, cwd
  printf '{"session_id":"%s","cwd":"%s"}' "$1" "$2"
}

json_agent "$SESSION_ID" "$AUDIT_REPO" | python3 "$SCRIPTS/record_agent_baseline.py" >/dev/null 2>&1
if [ -f "$BASELINE_FILE" ]; then PASS=$((PASS+1)); echo "  ok: 디스패치 시점 기준선 파일 기록"
else FAIL=$((FAIL+1)); echo "  FAIL: 기준선 파일 미기록 ($BASELINE_FILE)"; fi

OUT_NOCHANGE="$(json_agent "$SESSION_ID" "$AUDIT_REPO" | python3 "$SCRIPTS/post_agent_git_audit.py")"; RC_NOCHANGE=$?
if [ "$RC_NOCHANGE" -eq 0 ] && [ -z "$OUT_NOCHANGE" ]; then PASS=$((PASS+1)); echo "  ok: 변화 없음 → 무음"
else FAIL=$((FAIL+1)); echo "  FAIL: 변화 없는데 발화 (rc=$RC_NOCHANGE out='$OUT_NOCHANGE')"; fi

git -C "$AUDIT_REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "subagent work"
OUT_CHANGED="$(json_agent "$SESSION_ID" "$AUDIT_REPO" | python3 "$SCRIPTS/post_agent_git_audit.py")"; RC_CHANGED=$?
assert_exit "커밋 추가 후 exit 0" 0 "$RC_CHANGED"
case "$OUT_CHANGED" in
  *'"additionalContext"'*) PASS=$((PASS+1)); echo "  ok: 커밋 추가 → JSON 발화(additionalContext)";;
  *) FAIL=$((FAIL+1)); echo "  FAIL: 커밋 추가했는데 발화 안 함 (out='$OUT_CHANGED')";;
esac

OUT_DUP="$(json_agent "$SESSION_ID" "$AUDIT_REPO" | python3 "$SCRIPTS/post_agent_git_audit.py")"; RC_DUP=$?
if [ "$RC_DUP" -eq 0 ] && [ -z "$OUT_DUP" ]; then PASS=$((PASS+1)); echo "  ok: 재실행 시 중복 발화 없음"
else FAIL=$((FAIL+1)); echo "  FAIL: 재실행 시 중복 발화 (out='$OUT_DUP')"; fi

NONGIT="$(mktemp -d)"
OUT_NONGIT="$(json_agent "nogit-session-$$" "$NONGIT" | python3 "$SCRIPTS/post_agent_git_audit.py")"; RC_NONGIT=$?
if [ "$RC_NONGIT" -eq 0 ] && [ -z "$OUT_NONGIT" ]; then PASS=$((PASS+1)); echo "  ok: 비-git 디렉토리 무출력 exit 0"
else FAIL=$((FAIL+1)); echo "  FAIL: 비-git 처리 (rc=$RC_NONGIT, out='$OUT_NONGIT')"; fi

rm -f "$BASELINE_FILE"

# F6 회귀 케이스: upstream 없는 repo — ahead=None, "미푸시 0건" 오표기 금지 + 크래시 없음
NOUP_REPO="$(make_repo dev-test)"
NOUP_SESSION="test-noupstream-$$"
NOUP_HASH="$(python3 -c 'import hashlib,sys;print(hashlib.md5(sys.argv[1].encode()).hexdigest()[:8])' "$NOUP_REPO")"
NOUP_BASELINE="/tmp/guardrails-baseline-${NOUP_SESSION}-${NOUP_HASH}.json"
rm -f "$NOUP_BASELINE"
json_agent "$NOUP_SESSION" "$NOUP_REPO" | python3 "$SCRIPTS/record_agent_baseline.py" >/dev/null 2>&1
git -C "$NOUP_REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "subagent work no upstream"
OUT_NOUP="$(json_agent "$NOUP_SESSION" "$NOUP_REPO" | python3 "$SCRIPTS/post_agent_git_audit.py")"; RC_NOUP=$?
assert_exit "F6: upstream 없는 repo 감사 — 크래시 없음(exit 0)" 0 "$RC_NOUP"
case "$OUT_NOUP" in
  *'미푸시 0건'*) FAIL=$((FAIL+1)); echo "  FAIL: F6: upstream 없는데 '미푸시 0건' 오표기 (out='$OUT_NOUP')";;
  *) PASS=$((PASS+1)); echo "  ok: F6: upstream 없는 repo — '미푸시 0건' 미출현";;
esac
rm -f "$NOUP_BASELINE"
rm -rf "$NOUP_REPO"

echo "== hooks.json 배선 (C: 테스트가 배선을 읽지 않던 공백) =="
# 실측: hooks.json 을 세 군데 동시에 망가뜨려도(스크립트 경로 오타·잘못된 이벤트명·
# 잘못된 matcher) 스위트는 초록이었다. 배선이 깨지면 하니스가 **모든** 도구 호출을
# 차단하므로(없는 스크립트 → python3 rc=2 → PreToolUse 차단) 폭발 반경이 가장 크다.
HOOKS_JSON="$(cd "$(dirname "$0")/../hooks" && pwd)/hooks.json"
WIRING="$(python3 - "$HOOKS_JSON" "$SCRIPTS" <<'PYEOF'
import json, os, re, sys
hj, scripts_dir = sys.argv[1], sys.argv[2]
VALID_EVENTS = {"PreToolUse", "PostToolUse", "Stop", "SubagentStop", "SubagentStart",
                "SessionStart", "SessionEnd", "UserPromptSubmit", "PreCompact",
                "PostCompact", "Notification", "PermissionRequest", "StopFailure"}
bad = []
j = json.load(open(hj, encoding="utf-8"))
events = j.get("hooks", {})
if not events:
    bad.append("hooks 블록이 비어 있다")
referenced = set()
for ev, blocks in events.items():
    if ev not in VALID_EVENTS:
        bad.append("알 수 없는 이벤트명: %s" % ev)
    for b in blocks:
        for h in b.get("hooks", []):
            if h.get("type") != "command":
                bad.append("%s: type 이 command 가 아니다" % ev)
            for m in re.findall(r"hooks/scripts/(\S+?\.py)", h.get("command", "")):
                referenced.add(m)
                if not os.path.isfile(os.path.join(scripts_dir, m)):
                    bad.append("%s 가 없는 스크립트를 참조: %s" % (ev, m))
# `_` 로 시작하는 파일은 훅이 아니라 훅들이 공유하는 모듈이다 — 배선 대상이 아니다.
# 다만 아무도 import 하지 않는 모듈은 죽은 코드이므로 그건 따로 본다.
on_disk = {f for f in os.listdir(scripts_dir) if f.endswith(".py")}
hooks_on_disk = {f for f in on_disk if not f.startswith("_")}
for orphan in sorted(hooks_on_disk - referenced):
    bad.append("배선되지 않은 훅 스크립트: %s" % orphan)
for mod in sorted(on_disk - hooks_on_disk):
    stem = mod[:-3]
    # `import x` 와 `from x import …` 두 형태를 다 본다 — 한쪽만 보면 실제로 쓰는
    # 모듈을 죽은 코드로 오판한다(이 체크가 처음 돌 때 그렇게 오탐했다).
    used = any(re.search(r"^\s*(?:import\s+%s\b|from\s+%s\s+import\b)" % (stem, stem),
                         open(os.path.join(scripts_dir, f), encoding="utf-8").read(), re.M)
               for f in hooks_on_disk)
    if not used:
        bad.append("아무도 import 하지 않는 공유 모듈: %s" % mod)
print("; ".join(bad))
PYEOF
)"
if [ -z "$WIRING" ]; then PASS=$((PASS+1)); echo "  ok: hooks.json 배선 — 이벤트명·type·스크립트 실재·고아 없음"
else FAIL=$((FAIL+1)); echo "  FAIL: hooks.json 배선 ($WIRING)"; fi


echo "== 비정상 입력 방어 (훅 크래시 = 모든 도구 호출 차단) =="
# PreToolUse 훅이 0/2 아닌 코드로 죽으면 하니스는 도구 호출 실패로 처리한다 —
# 훅 하나의 크래시가 세션 전체를 멎게 한다. 실측으로 12건의 미포착 예외가 있었다.
MALFORMED_BAD="$(python3 - "$SCRIPTS" <<'PYEOF'
import json, os, subprocess, sys
scripts_dir = sys.argv[1]
payloads = {
    "tool_input=null":  {"tool_name": "Bash", "tool_input": None, "cwd": "/tmp"},
    "command=int":      {"tool_name": "Bash", "tool_input": {"command": 123}, "cwd": "/tmp"},
    "command=list":     {"tool_name": "Bash", "tool_input": {"command": ["a"]}, "cwd": "/tmp"},
    "cwd=null":         {"tool_name": "Bash", "tool_input": {"command": "ls"}, "cwd": None},
    "cwd=int":          {"tool_name": "Bash", "tool_input": {"command": "ls"}, "cwd": 5},
    "content=null":     {"tool_name": "Write", "tool_input": {"file_path": "/tmp/x", "content": None}},
    "edits=str":        {"tool_name": "MultiEdit", "tool_input": {"edits": "nope"}},
    "session_id=int":   {"session_id": 9, "cwd": "/tmp", "stop_hook_active": False},
    "toplevel=list":    [1, 2, 3],
    "empty-object":     {},
}
raw_extra = {"empty-stdin": "", "truncated-json": '{"tool_name":'}
bad = []
hooks = [f for f in sorted(os.listdir(scripts_dir))
         if f.endswith(".py") and not f.startswith("_")]
if not hooks:
    bad.append("훅 스크립트를 하나도 못 찾았다")
for name, p in list(payloads.items()) + list(raw_extra.items()):
    body = p if isinstance(p, str) else json.dumps(p)
    for h in hooks:
        r = subprocess.run([sys.executable, os.path.join(scripts_dir, h)],
                           input=body, capture_output=True, text=True, timeout=30)
        if r.returncode not in (0, 2):
            tail = (r.stderr.strip().split("\n") or [""])[-1][:60]
            bad.append("%s rc=%d on %s (%s)" % (h, r.returncode, name, tail))
print("; ".join(bad))
PYEOF
)"
if [ -z "$MALFORMED_BAD" ]; then PASS=$((PASS+1)); echo "  ok: 비정상 입력 12종 × 훅 전수 — 크래시 없음(rc ∈ {0,2})"
else FAIL=$((FAIL+1)); echo "  FAIL: 비정상 입력에 훅이 죽는다 ($MALFORMED_BAD)"; fi

echo "== 공유 헬퍼 회귀 (effective_commands ↔ git 판정) =="
# effective_commands 는 confirm_destructive 와 protect_branches 가 공유한다. 회귀
# 케이스가 H-DST 쪽에만 있어 헬퍼를 되돌려도 git 판정 단언은 하나도 움직이지 않았다.
assert_exit "PB-W1: sudo git push origin main 차단"   2 "$(run_pb 'sudo git push origin main' "$FEAT_REPO")"
assert_exit "PB-W2: for 루프 안 리터럴 main push 차단" 2 "$(run_pb 'for i in 1; do git push origin main; done' "$FEAT_REPO")"
assert_exit "PB-W3: sh -c \"git push origin main\" 차단" 2 "$(run_pb 'sh -c "git push origin main"' "$FEAT_REPO")"
assert_exit "PB-W4: 래퍼 뒤 비보호 브랜치는 허용 유지"  0 "$(run_pb 'sudo git push origin dev-test' "$FEAT_REPO")"
# 타깃이 셸 변수면 브랜치명을 해석할 수 없다. 무음은 fail-open — 보호 브랜치일 수도 있다.
assert_ask "PB-W5: push 타깃이 미해석 변수 → ask(fail-safe)" 'git push origin $BRANCH' "$FEAT_REPO"
assert_exit "PB-W6: 변수 아닌 평범한 브랜치는 무음 유지"  0 "$(run_pb 'git push origin feature/x' "$FEAT_REPO")"

echo "== git-hooks (pre-commit / pre-push) =="
HOOKS_SRC="$(cd "$(dirname "$0")/../git-hooks" && pwd)"
GH_REPO="$(make_repo main)"
git -C "$GH_REPO" config core.hooksPath "$HOOKS_SRC"
git -C "$GH_REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x 2>/dev/null
assert_exit "pre-commit: main에서 commit 차단" 1 "$?"
git -C "$GH_REPO" checkout -q -b dev-test
git -C "$GH_REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m ok 2>/dev/null
assert_exit "pre-commit: dev-test에서 commit 허용" 0 "$?"
printf 'glpat-Abc123XyzQwerRealSecret9' > "$GH_REPO/leak.txt" && git -C "$GH_REPO" add leak.txt
git -C "$GH_REPO" -c user.email=t@t -c user.name=t commit -q -m leak 2>/dev/null
assert_exit "pre-commit: staged 시크릿 차단" 1 "$?"
git -C "$GH_REPO" rm -q --cached leak.txt && rm -f "$GH_REPO/leak.txt"
GUARDRAILS_SKIP=1 git -C "$GH_REPO" checkout -q main && GUARDRAILS_SKIP=1 git -C "$GH_REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m skip 2>/dev/null
assert_exit "pre-commit: GUARDRAILS_SKIP=1 우회 허용" 0 "$?"
PP_OUT="$(printf 'refs/heads/dev-test aaa refs/heads/main bbb\n' | (cd "$GH_REPO" && bash "$HOOKS_SRC/pre-push" origin url) 2>/dev/null; echo $?)"
assert_exit "pre-push: 원격 main 대상 차단" 1 "${PP_OUT##*$'\n'}"
PP_OUT2="$(printf 'refs/heads/dev-test aaa refs/heads/dev-test bbb\n' | (cd "$GH_REPO" && bash "$HOOKS_SRC/pre-push" origin url) 2>/dev/null; echo $?)"
assert_exit "pre-push: dev-test 대상 허용" 0 "${PP_OUT2##*$'\n'}"
PP_OUT3="$(printf 'refs/tags/v1.0.0 aaa refs/tags/v1.0.0 bbb\n' | (cd "$GH_REPO" && bash "$HOOKS_SRC/pre-push" origin url) 2>/dev/null; echo $?)"
assert_exit "pre-push: 태그 push 허용" 0 "${PP_OUT3##*$'\n'}"
echo "== assert_context.py (H-CTX) =="
CTX_SCRIPT="$SCRIPTS/assert_context.py"
CTX_REPO="$(make_repo dev-test)"
CTX_REPO2="$(make_repo dev-test)"
CTX_NONGIT="$(mktemp -d)"

json_ctx() { # session_id, cwd
  printf '{"session_id":"%s","cwd":"%s","tool_name":"Bash","tool_input":{"command":"ls"}}' "$1" "$2"
}
ctx_state() { echo "/tmp/guardrails-ctx-$1.json"; }
# CAP_OUT/CAP_RC 로 받는다 — 종료코드를 잃지 않기 위해 서브셸 치환을 쓰지 않는다 (A4).
run_ctx() { # session_id, cwd
  CAP_OUT="$(json_ctx "$1" "$2" | GUARDRAILS_CTX_THROTTLE=0 python3 "$CTX_SCRIPT" 2>/dev/null)"
  CAP_RC=$?
}
assert_has() { # name, haystack, needle
  case "$2" in *"$3"*) PASS=$((PASS+1)); echo "  ok: $1";;
    *) FAIL=$((FAIL+1)); echo "  FAIL: $1 (out='$2')";; esac
}
# A4: 종료코드를 함께 본다. 출력만 검사하면 스크립트가 크래시(import/문법 오류)해도
# stdout이 비어 있어 PASS로 집계된다 — 무음 케이스 전체가 실패할 수 없는 테스트가 된다.
assert_silent() { # name, output, rc
  if [ -z "$2" ] && [ "${3:-1}" -eq 0 ]; then PASS=$((PASS+1)); echo "  ok: $1"
  else FAIL=$((FAIL+1)); echo "  FAIL: $1 (기대: 무음 exit 0, rc=${3:-미전달} out='$2')"; fi
}

CTX_S="ctx-session-$$"; rm -f "$(ctx_state "$CTX_S")"
run_ctx "$CTX_S" "$CTX_REPO";  assert_has "최초 호출 → 컨텍스트 발화" "$CAP_OUT" "작업 컨텍스트"
run_ctx "$CTX_S" "$CTX_REPO";  assert_silent "동일 컨텍스트 재호출 → 무음" "$CAP_OUT" "$CAP_RC"
git -C "$CTX_REPO" checkout -q -b other-branch
run_ctx "$CTX_S" "$CTX_REPO";  assert_has "브랜치 변경 → 재발화" "$CAP_OUT" "other-branch"
run_ctx "$CTX_S" "$CTX_REPO2"; assert_has "repo 변경 → '직전 repo' 명시" "$CAP_OUT" "직전 repo"
run_ctx "$CTX_S" "$CTX_NONGIT"; assert_silent "비-git 디렉토리 → 무음" "$CAP_OUT" "$CAP_RC"
CTX_OFF_S="ctx-off-$$"; rm -f "$(ctx_state "$CTX_OFF_S")"
CAP_OUT="$(json_ctx "$CTX_OFF_S" "$CTX_REPO" | GUARDRAILS_CTX_OFF=1 python3 "$CTX_SCRIPT" 2>/dev/null)"; CAP_RC=$?
assert_silent "GUARDRAILS_CTX_OFF=1 → 무음" "$CAP_OUT" "$CAP_RC"
CTX_TH_S="ctx-throttle-$$"; rm -f "$(ctx_state "$CTX_TH_S")"
json_ctx "$CTX_TH_S" "$CTX_REPO" | python3 "$CTX_SCRIPT" >/dev/null 2>&1
git -C "$CTX_REPO" checkout -q -b throttled-branch
CAP_OUT="$(json_ctx "$CTX_TH_S" "$CTX_REPO" | python3 "$CTX_SCRIPT" 2>/dev/null)"; CAP_RC=$?
assert_silent "스로틀 내 동일 cwd 재호출 → git 조회 없이 무음" "$CAP_OUT" "$CAP_RC"

# D5 회귀: 같은 이름의 다른 체크아웃 — basename만으로 식별하면 이동이 탐지되지 않는다
D5_BASE="$(mktemp -d)"
mkdir -p "$D5_BASE/a/api-first" "$D5_BASE/b/api-first"
for d in "$D5_BASE/a/api-first" "$D5_BASE/b/api-first"; do
  git -C "$d" init -q -b main
  git -C "$d" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
done
CTX_D5_S="ctx-d5-$$"; rm -f "$(ctx_state "$CTX_D5_S")"
run_ctx "$CTX_D5_S" "$D5_BASE/a/api-first"
run_ctx "$CTX_D5_S" "$D5_BASE/b/api-first"
assert_has "D5: 동명 다른 체크아웃 이동 → 경로 명시 발화" "$CAP_OUT" "체크아웃이 다르다"

# behind 경고: bare origin에 push 후 로컬을 되감아 뒤진 상태를 만든다
CTX_UP="$(mktemp -d)"; git init -q --bare -b main "$CTX_UP"
CTX_CLONE="$(mktemp -d)"; git clone -q "$CTX_UP" "$CTX_CLONE" 2>/dev/null
for i in 1 2 3 4 5 6 7; do
  git -C "$CTX_CLONE" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "c$i"
done
git -C "$CTX_CLONE" push -q -u origin main 2>/dev/null
git -C "$CTX_CLONE" reset -q --hard HEAD~6
CTX_B_S="ctx-behind-$$"; rm -f "$(ctx_state "$CTX_B_S")"
run_ctx "$CTX_B_S" "$CTX_CLONE"; assert_has "behind 임계 초과 → rebase 확인 경고" "$CAP_OUT" "커밋 뒤졌다"

echo "== confirm_destructive.py (H-DST) =="
DST_SCRIPT="$SCRIPTS/confirm_destructive.py"
run_dst() { # command
  CAP_OUT="$(json_bash "$1" "/tmp" | python3 "$DST_SCRIPT" 2>/dev/null)"; CAP_RC=$?
}
is_ask() { printf '%s' "$1" | python3 -c '
import json, sys
try:
    d = json.loads(sys.stdin.read())
    sys.exit(0 if d.get("hookSpecificOutput", {}).get("permissionDecision") == "ask" else 1)
except Exception:
    sys.exit(1)
'; }
assert_dst_ask() { # name, command
  run_dst "$2"
  if is_ask "$CAP_OUT"; then PASS=$((PASS+1)); echo "  ok: $1"
  else FAIL=$((FAIL+1)); echo "  FAIL: $1 (기대: ask, rc=$CAP_RC out='$CAP_OUT')"; fi
}
assert_dst_pass() { # name, command
  run_dst "$2"; assert_silent "$1" "$CAP_OUT" "$CAP_RC"
}
assert_dst_block() { # name, command
  run_dst "$2"
  if [ "$CAP_RC" -eq 2 ]; then PASS=$((PASS+1)); echo "  ok: $1"
  else FAIL=$((FAIL+1)); echo "  FAIL: $1 (기대: exit 2, rc=$CAP_RC out='$CAP_OUT')"; fi
}

echo '== 토크나이저 대 bash 의미 차이 (BP-1: # 무장해제) =='
# shlex 는 단어 중간의 `#` 도 주석 시작으로 본다. bash 는 **단어 처음**에서만 주석이다.
# 그 차이로 URL 프래그먼트·`--grep=#12`·`--color=#fff` 한 번에 토큰 스트림이 잘려
# 뒤따르는 명령이 통째로 안 보인다 — 두 차단 훅이 동시에 침묵했다(실측).
# tokenize 는 리스트를 돌려주므로 tokenize 실패용 fail-safe 도 발동하지 않는다.
assert_dst_block "BP1: URL 프래그먼트 뒤 delete -A"      'curl -s https://ex.com/docs#install && kubectl delete pods -A'
assert_dst_block "BP1: --grep=#42 뒤 delete -A"          'git log --grep=#42 && kubectl delete pods -A'
assert_dst_block "BP1: --color=#fff 뒤 delete -A"        'echo --color=#fff && kubectl delete pods -A'
assert_dst_ask   "BP1: 프래그먼트 뒤 일반 delete → ask"    'curl https://x.dev/#a && kubectl delete deploy web -n prod'
# 진짜 셸 주석(단어 처음의 `#`)은 여전히 주석이다 — 뒤 내용은 실행되지 않는다.
assert_dst_pass  "BP1: 단어 처음의 # 는 주석 유지"         'echo hi # kubectl delete pods -A'
assert_dst_pass  "BP1: 줄 처음의 # 는 주석 유지"           '# kubectl delete pods -A'
# 주석 안의 제어 연산자 — 주석을 자르지 않으면 `&&` 가 분리자 토큰으로 읽혀
# **주석 처리된 명령이 실제 명령으로 판정된다**(오지목). commenters 만 끄고
# 끝내면 이 경로가 남으므로 strip_comment 가 필요하다는 것을 고정한다.
assert_dst_pass  "BP1: 주석 안의 && 뒤 delete -A 는 주석" 'kubectl get pods -n dev # && kubectl delete pods -A'
assert_dst_pass  "BP1: 주석 안의 ; 뒤 delete -A 는 주석"  'echo ok # ; kubectl delete pods -A'
MAIN_HASH_REPO="$(make_repo main)"
assert_exit "BP1: 프래그먼트 뒤 push main 차단"  2 "$(run_pb 'curl https://x.dev/#a && git push origin main' "$MAIN_HASH_REPO")"
assert_exit "BP1: 단어 처음 # 뒤 push 는 주석"    0 "$(run_pb 'echo hi # git push origin main' "$FEAT_REPO")"
assert_exit "BP1: 주석 안의 && 뒤 push 는 주석"   0 "$(run_pb 'git log # && git push origin main' "$FEAT_REPO")"
rm -rf "$MAIN_HASH_REPO"

assert_dst_ask   "kubectl delete → ask"                 'kubectl delete deploy foo -n dev-service'
run_dst 'kubectl delete deploy foo -n dev-service'
assert_has       "ask 문구에 namespace 명시"            "$CAP_OUT" "namespace=dev-service"
assert_dst_pass  "kubectl get → 무음"                   'kubectl get pods -n dev-service'
assert_dst_pass  "kubectl apply → 무음 (의도적 제외)"   'kubectl apply -f deploy.yaml -n dev-service'
assert_dst_block "kubectl delete -A → 하드 차단"        'kubectl delete pod foo -A'
assert_dst_pass  "kubectl delete --dry-run=client → 무음" 'kubectl delete deploy foo --dry-run=client'
assert_dst_ask   "kubectl rollout undo → ask"           'kubectl rollout undo deploy/foo -n prd'
assert_dst_ask   "kubectl scale → ask"                  'kubectl scale deploy foo --replicas=1 -n prd'
assert_dst_pass  "argocd app sync → 무음"               'argocd app sync my-app'
assert_dst_ask   "argocd app sync --prune → ask"        'argocd app sync my-app --prune'
assert_dst_ask   "argocd app delete → ask"              'argocd app delete my-app'
assert_dst_ask   "helm uninstall → ask"                 'helm uninstall my-release -n dev'
assert_dst_ask   "helm delete → ask"                    'helm delete my-release -n dev'
assert_dst_ask   "psql DELETE FROM → ask"               'psql -h db -c "delete from photo_record where id=1"'
assert_dst_pass  "grep으로 delete from 검색 → 무음"     'grep -rn "delete from" ./src'
assert_dst_ask   "kubectl exec -- psql truncate → ask"  'kubectl exec pod/db -- psql -c "truncate tbl"'

# D1 회귀: 서브커맨드 앞에 값 동반 전역 옵션이 오면 동사 판정이 통째로 빗나간다
assert_dst_block "D1: kubectl -n prod delete ... -A → 하드 차단"  'kubectl -n prod delete pods --all -A'
assert_dst_ask   "D1: kubectl --context prod delete → ask"        'kubectl --context prod delete deploy api'
assert_dst_ask   "D1: kubectl -n prod scale → ask"                'kubectl -n prod scale deploy api --replicas=0'
assert_dst_ask   "D1: kubectl -n prod rollout undo → ask"         'kubectl -n prod rollout undo deploy/api'
assert_dst_ask   "D1: helm --namespace prod uninstall → ask"      'helm --namespace prod uninstall rel'
assert_dst_ask   "D1: argocd --server x app delete → ask"         'argocd --server argo.io app delete prod'
assert_dst_pass  "D1: kubectl -n prod get → 무음(오탐 없음)"      'kubectl -n prod get pods'
assert_dst_pass  "D1: kubectl --context prod apply → 무음"        'kubectl --context prod apply -f d.yaml'

# D3 회귀: SQL 판정은 클라이언트가 포함된 단순 명령 안으로 한정된다
assert_dst_pass  "D3: psql select && coreutils truncate → 무음" 'psql -c "SELECT count(*) FROM t" && truncate -s 0 /var/log/app.log'
assert_dst_ask   "D3: psql delete && echo → ask 유지"           'psql -c "delete from t where id=1" && echo done'
# D4 회귀: argocd에도 dry-run 제외가 적용된다
assert_dst_pass  "D4: argocd app sync --prune --dry-run → 무음" 'argocd app sync my-app --prune --dry-run'

# H-DST-1 / FIND-1 회귀: 래퍼·셸 구문이 동사 판정을 통째로 무력화하던 형태.
# 전부 실측으로 무음 통과했었다 — 유일한 하드 차단(delete -A)까지 sh -c / if-then 한 겹에 뚫렸다.
assert_dst_ask   "W1: 파이프 뒤 xargs kubectl delete"        'kubectl get pods -o name | xargs kubectl delete'
assert_dst_ask   "W2: xargs -I{} kubectl delete"             'kubectl get pods -o name | xargs -I{} kubectl delete pod {}'
assert_dst_ask   "W3: for ... do kubectl delete ... done"    'for ns in dev prd; do kubectl delete ns $ns; done'
assert_dst_block "W4: if true; then kubectl delete -A; fi"   'if true; then kubectl delete pods -A; fi'
assert_dst_ask   "W5: while read ... do kubectl delete"      'kubectl get ns -o name | while read n; do kubectl delete ns $n; done'
assert_dst_block "W6: { kubectl delete pods -A; }"           '{ kubectl delete pods -A; }'
assert_dst_block "W7: sh -c \"kubectl delete --all-namespaces\"" 'sh -c "kubectl delete pods --all-namespaces"'
assert_dst_ask   "W8: bash -lc \"kubectl delete ns prod\""    'bash -lc "kubectl delete ns prod"'
assert_dst_ask   "W9: sudo kubectl delete"                   'sudo kubectl delete pod foo'
assert_dst_ask   "W10: sudo -u root kubectl delete"          'sudo -u root kubectl delete pod foo'
assert_dst_ask   "W11: timeout 30 kubectl delete"            'timeout 30 kubectl delete pod foo'
assert_dst_ask   "W12: env VAR=x kubectl delete"             'env KUBECONFIG=/x kubectl delete pod foo'
assert_dst_ask   "W13: nice -n 10 kubectl delete"            'nice -n 10 kubectl delete pod foo'
assert_dst_ask   "W14: nohup kubectl delete"                 'nohup kubectl delete pod foo'
assert_dst_block "W15: kubectl exec -- kubectl delete -A"    'kubectl exec -it db-0 -- kubectl delete pods -A'
assert_dst_ask   "W16: sudo helm uninstall"                  'sudo helm uninstall rel -n prod'
assert_dst_ask   "W17: then argocd app delete"               'if true; then argocd app delete prod; fi'
# 래퍼를 벗겨도 무해한 명령은 그대로 무음 (오탐 방지)
assert_dst_pass  "W18: sudo kubectl get → 무음"              'sudo kubectl get pods'
assert_dst_pass  "W19: for ... do kubectl apply ... done → 무음" 'for f in a b; do kubectl apply -f $f; done'
assert_dst_pass  "W20: echo 로 명령 예시 출력 → 무음"          'echo kubectl delete pods -A'
assert_dst_pass  "W21: 런북에 명령 기록 → 무음"                'echo kubectl delete pods -A >> runbook.md'
assert_dst_pass  "W21b: 따옴표로 감싼 명령 출력 → 무음"        'grep -rn "kubectl delete" ./src'
# H-DST-4 회귀: soft 판정이 먼저 매치돼도 hard 차단이 우선한다
assert_dst_block "W22: ask 매치 뒤 delete -A → 하드 차단 유지" 'kubectl delete pod foo -n dev && kubectl delete pods -A'

# FN-1 회귀(감사 발견): 리다이렉트·heredoc 이 SQL 본문을 클라이언트에서 잘라내던 형태
assert_dst_ask   "R1: psql heredoc delete from"  'psql -h prod <<SQL
delete from payments where id=1;
SQL'
assert_dst_ask   "R2: psql heredoc 앞에 begin; 이 있어도" 'psql -h prod <<SQL
begin;
delete from payments where id=1;
SQL'
assert_dst_ask   "R3: mysql heredoc drop table"  'mysql billing <<EOF
drop table payments;
EOF'
# 리다이렉트 파일 입력은 본문을 읽을 수 없다 — 알려진 한계로 고정(무음)
assert_dst_pass  "R4: psql < file.sql → 무음(알려진 한계)" 'psql -h prod -d billing < drop.sql'
# D3 회귀 유지: 제어 연산자 뒤 무관한 coreutils truncate 는 여전히 무음
assert_dst_pass  "R5: psql select && truncate 로그 → 무음 유지" 'psql -c "SELECT count(*) FROM t" && truncate -s 0 /var/log/app.log'

CAP_OUT="$(json_bash 'kubectl delete deploy foo' /tmp | GUARDRAILS_DESTRUCTIVE_OFF=1 python3 "$DST_SCRIPT" 2>/dev/null)"; CAP_RC=$?
assert_silent "GUARDRAILS_DESTRUCTIVE_OFF=1 → 무음 exit 0" "$CAP_OUT" "$CAP_RC"

mk_write_dst() { python3 -c 'import json,sys;print(json.dumps({"tool_name":"Write","tool_input":{"file_path":"/tmp/x.sql","content":sys.argv[1]}}))' "$1"; }
run_write_dst() { CAP_OUT="$(mk_write_dst "$1" | python3 "$DST_SCRIPT" 2>/dev/null)"; CAP_RC=$?; }
UPSERT_BAD='INSERT INTO s (id, name) VALUES (1,:n) ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, session_file_id = EXCLUDED.session_file_id;'
UPSERT_OK='INSERT INTO s (id, name) VALUES (1, :n) ON CONFLICT (id) DO UPDATE SET session_file_id = COALESCE(EXCLUDED.session_file_id, s.session_file_id);'
run_write_dst "$UPSERT_BAD"
if is_ask "$CAP_OUT"; then PASS=$((PASS+1)); echo "  ok: COALESCE 없는 UPSERT 파일 저장 → ask"
else FAIL=$((FAIL+1)); echo "  FAIL: COALESCE 없는 UPSERT → ask 아님 (out='$CAP_OUT')"; fi
run_write_dst "$UPSERT_OK"
assert_silent "COALESCE 있는 UPSERT → 무음" "$CAP_OUT" "$CAP_RC"
# D2 회귀: 무관한 COALESCE 한 줄이 뒤따르는 위험 upsert의 ask를 죽이면 안 된다
run_write_dst "SELECT COALESCE(a,b) FROM t1;
$UPSERT_BAD"
if is_ask "$CAP_OUT"; then PASS=$((PASS+1)); echo "  ok: D2: 무관한 COALESCE가 있어도 위험 UPSERT는 ask"
else FAIL=$((FAIL+1)); echo "  FAIL: D2: 무관한 COALESCE가 ask를 억제함 (out='$CAP_OUT')"; fi

# ── 적대적 리뷰 2차 회귀 (A1~A4 · B1~B2) ────────────────────────────────────
# A1(H-DST-2): 전역 플래그를 열거로 막는 설계는 CLI가 플래그를 추가할 때마다 fail-open
# 한다. 동사를 **알려진 verb 집합에서 찾는** 방식이라야 미지의 플래그가 판정을 못 가린다.
assert_dst_block "A1: --username(미등재 값동반) 뒤 delete -A"  'kubectl --username admin delete pods -A'
assert_dst_block "A1: --warnings-as-errors(불리언) 뒤 delete -A" 'kubectl --warnings-as-errors delete pods -A'
assert_dst_ask   "A1: --password 뒤 delete"                    'kubectl --password hunter2 delete pod foo'
assert_dst_ask   "A1: argocd --port-forward-namespace 뒤 app delete" 'argocd --port-forward-namespace argocd app delete my-app'
assert_dst_ask   "A1: helm --kube-tls-server-name 뒤 uninstall" 'helm --kube-tls-server-name x uninstall rel'
assert_dst_pass  "A1: 미등재 플래그 + 비파괴 동사 → 무음"        'kubectl --username admin get pods'
assert_dst_pass  "A1: 값이 verb 와 동명이어도 등재 플래그면 무음" 'kubectl -n delete get pods'

# A2(NEW-HEREDOC-FP): heredoc 전체문자열 스캔이 SQL 클라이언트와 무관한 heredoc 까지
# 삼켜 읽기 전용 명령을 파괴적으로 오판했다. 이번 변경이 만든 회귀다.
assert_dst_pass  "A2: psql select && 무관한 cat<<EOF 본문 → 무음" \
  "psql -d db -c 'select 1' && cat <<EOF > /tmp/r.md
We must not truncate the table.
EOF"
assert_dst_ask   "A2: psql heredoc 본문의 진짜 delete → ask 유지" \
  "psql -h prod <<SQL
delete from payments where id=1;
SQL"

# A3(H-DST-6): `--flag=false` 를 '설정됨'으로 읽어 거짓 하드차단이 났다.
assert_dst_ask   "A3: --all-namespaces=false → ask (하드차단 아님)" 'kubectl delete pod foo --all-namespaces=false'
assert_dst_block "A3: --all-namespaces=true → 하드차단 유지"        'kubectl delete pod foo --all-namespaces=true'

# A4(H-DST-1 잔여): shlex 실패는 무조건 fail-open 이었다. bash 는 받아들이는 입력이라
# 실제 명령이 하드차단 동사를 싣고 통과했다.
assert_dst_block "A4: tokenize 실패해도 delete -A 는 차단" "echo it's && kubectl delete pods -A"
assert_dst_pass  "A4: tokenize 실패 + 비파괴 → 무음 유지"    "echo it's && kubectl get pods"

# B1(NEW-MONGOSH): mongo/mongosh 가 SQL_CLIENTS 에 있는데 판정 패턴은 전부 SQL 구문이라
# 두 클라이언트에 대해 가드가 증명 가능하게 무력했다.
assert_dst_ask   "B1: mongosh drop()"        'mongosh billing --eval "db.payments.drop()"'
assert_dst_ask   "B1: mongosh deleteMany"    'mongosh billing --eval "db.payments.deleteMany({})"'
assert_dst_ask   "B1: mongosh dropDatabase"  'mongosh billing --eval "db.dropDatabase()"'
assert_dst_pass  "B1: mongosh find → 무음"    'mongosh billing --eval "db.payments.find({})"'

# B2(H-DST-5): UPSERT 검사가 Bash 경로에서 SQL 클라이언트 게이트 없이 돌아, 읽기 전용
# grep 과 커밋 메시지가 승인 프롬프트를 띄웠다. analyze_sql 은 이미 게이트돼 있다.
assert_dst_pass  "B2: grep 으로 ON CONFLICT 검색 → 무음" "grep -rn 'ON CONFLICT (id) DO UPDATE SET' src/"
assert_dst_pass  "B2: 커밋 메시지의 ON CONFLICT → 무음"   'git commit -m "docs: ON CONFLICT DO UPDATE SET is unsafe"'
assert_dst_ask   "B2: psql 로 실행하는 COALESCE 없는 UPSERT → ask" \
  'psql -d billing -c "INSERT INTO s (id) VALUES (1) ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name"'

# ── B3: 명령이 고른 클러스터를 승인 문구가 지목해야 한다 ──────────────────────
# 판정은 맞는데 대상 식별이 확신에 차서 틀리면, 이 훅이 존재하는 이유(무엇을 승인하는지
# 보이게 한다)가 무너진다. --kubeconfig · 인라인 KUBECONFIG= · env KUBECONFIG= 전부.
KC_DIR="$(mktemp -d)"; KC="$KC_DIR/kc-prod.yaml"
printf 'apiVersion: v1\ncurrent-context: PROD-CLUSTER\nkind: Config\n' > "$KC"
assert_dst_ctx() { # name, command, expected-context
  run_dst "$2"
  case "$CAP_OUT" in *"context=$3"*) PASS=$((PASS+1)); echo "  ok: $1";;
    *) FAIL=$((FAIL+1)); echo "  FAIL: $1 (기대 context=$3, out='$CAP_OUT')";; esac
}
assert_dst_ctx "B3: --kubeconfig 가 고른 클러스터를 지목"    "kubectl --kubeconfig $KC delete deploy web" "PROD-CLUSTER"
assert_dst_ctx "B3: --kubeconfig=<path> 형태"               "kubectl --kubeconfig=$KC delete deploy web" "PROD-CLUSTER"
assert_dst_ctx "B3: 인라인 KUBECONFIG= 할당"                "KUBECONFIG=$KC kubectl delete deploy web" "PROD-CLUSTER"
assert_dst_ctx "B3: env KUBECONFIG= 래퍼"                   "env KUBECONFIG=$KC kubectl delete deploy web" "PROD-CLUSTER"
assert_dst_ctx "B3: helm --kubeconfig"                      "helm --kubeconfig $KC uninstall rel" "PROD-CLUSTER"
assert_dst_ctx "B3: --context 는 kubeconfig 보다 우선"       "kubectl --context EXPLICIT --kubeconfig $KC delete deploy web" "EXPLICIT"

# ── C: 선언은 했으나 단언이 없던 파괴적 동사 9종 ─────────────────────────────
assert_dst_ask "C: kubectl patch"          'kubectl patch deploy web -p {"spec":{}} -n prod'
assert_dst_ask "C: kubectl replace"        'kubectl replace -f deploy.yaml -n prod'
assert_dst_ask "C: kubectl drain"          'kubectl drain node-1'
assert_dst_ask "C: kubectl cordon"         'kubectl cordon node-1'
assert_dst_ask "C: kubectl taint"          'kubectl taint nodes node-1 key=value:NoSchedule'
assert_dst_ask "C: kubectl rollout restart" 'kubectl rollout restart deploy/web -n prod'
assert_dst_ask "C: argocd app rollback"    'argocd app rollback my-app 3'
assert_dst_ask "C: helm rollback"          'helm rollback my-release 2 -n prod'
assert_dst_ask "C: SQL UPDATE ... SET"     'psql -d billing -c "update payments set status = 1"'
assert_dst_ask "C: SQL ALTER TABLE ... DROP" 'psql -d billing -c "alter table payments drop column memo"'

# ── C2: SQL·Mongo 경로도 대상 식별자를 문구에 박는다 ────────────────────────
# README 는 "대상 식별자를 문구에 박아 ask" 라고 주장하는데 SQL/UPSERT 분기는 host·db·
# table 을 하나도 적지 않았다. 무엇을 승인하는지 안 보이면 이 훅의 존재 이유가 무너진다.
assert_dst_has() { # name, command, expected-substring
  run_dst "$2"
  case "$CAP_OUT" in *"$3"*) PASS=$((PASS+1)); echo "  ok: $1";;
    *) FAIL=$((FAIL+1)); echo "  FAIL: $1 (기대 '$3', out='$CAP_OUT')";; esac
}
# 라벨까지 단언한다. 값만 보면 `host=` 를 `db=` 로 바꿔도 초록이라 라벨 오류가 안 잡힌다.
assert_dst_has "C2: psql 문구에 host"   'psql -h prod-db -d billing -c "delete from payments where id=1"' "host=prod-db"
assert_dst_has "C2: psql 문구에 db"     'psql -h prod-db -d billing -c "delete from payments where id=1"' "db=billing"
assert_dst_has "C2: psql 문구에 테이블"  'psql -h prod-db -d billing -c "delete from payments where id=1"' "테이블=payments"
assert_dst_has "C2: mysql -D 형태"      'mysql -h db1 -D shop -e "truncate orders"' "db=shop"
assert_dst_has "C2: mongo 문구에 대상"   'mongosh billing --eval "db.payments.drop()"' "컬렉션=payments"
assert_dst_has "C2: UPSERT 문구에 테이블" 'psql -d billing -c "INSERT INTO session_files (id) VALUES (1) ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name"' "테이블=session_files"
# 대상을 못 뽑아도 판정은 유지된다 — 파싱은 문구용이지 판정용이 아니다.
assert_dst_ask "C2: 대상 미상이어도 ask 유지" 'psql -c "delete from t"'
assert_dst_lacks() { # name, command, forbidden-substring
  # 종료코드를 함께 본다. 안 보면 스크립트가 아예 안 돌아도(빈 출력) ok 가 된다 —
  # A4 주석이 assert_silent 에 대해 지적한 것과 같은 구멍이다.
  run_dst "$2"
  if [ "$CAP_RC" -ne 0 ]; then FAIL=$((FAIL+1)); echo "  FAIL: $1 (rc=$CAP_RC — 스크립트가 정상 종료하지 않음)"; return; fi
  case "$CAP_OUT" in *"$3"*) FAIL=$((FAIL+1)); echo "  FAIL: $1 (금지 '$3' 가 나옴, out='$CAP_OUT')";;
    *) PASS=$((PASS+1)); echo "  ok: $1";; esac
}
assert_dst_lacks "C2: -c 값을 DB명으로 오인하지 않는다" 'psql -c "delete from t"' "db="
assert_dst_has   "C2: 아무것도 못 뽑으면 '대상 미상'"    'psql -c "truncate"' "대상 미상"

# ── 2차 적대적 리뷰 회귀 (G1~G5 · ReDoS · heredoc 오탐) ─────────────────────
# G2: ALTER..DROP 의 대상은 ALTER 의 테이블이다. DROP 패턴이 먼저 매치하면 컬럼 이름을
# 테이블로 보고한다 — 확신에 차서 틀린 대상을 지목하는 것이 이 기능의 최악 실패다.
assert_dst_has "G2: ALTER..DROP COLUMN → ALTER 의 테이블" 'psql -d billing -c "alter table payments drop column memo"' "테이블=payments"
assert_dst_has "G2: ALTER..DROP INDEX → ALTER 의 테이블"  'mysql -D shop -e "alter table orders drop index idx_x"' "테이블=orders"
assert_dst_has "G2: TRUNCATE ONLY 한정어 건너뜀"          'psql -d billing -c "truncate only payments"' "테이블=payments"
assert_dst_has "G2: DELETE FROM ONLY 한정어 건너뜀"       'psql -d billing -c "delete from only payments"' "테이블=payments"
# G3/G5: 옵션 arity 는 클라이언트마다 다르다. 공유하면 SQL 문이나 암호가 DB 이름이 된다.
assert_dst_has "G3: clickhouse --query 를 DB로 오인 안 함" 'clickhouse-client --query "drop table events" --database analytics' "db=analytics"
assert_dst_has "G5: mysql -p(값 없음) 뒤 -D 를 읽는다"     'mysql -p -D shop -e "truncate orders"' "db=shop"
# G4: 위치인자는 클라이언트 이후에서만 — 래퍼의 서브커맨드가 DB 이름이 되면 안 된다.
assert_dst_lacks "G4: 래퍼 서브커맨드를 DB로 오인 안 함"   'kubectl exec pod/db -- psql billing -c "delete from payments"' "db=exec"
assert_dst_has   "G4: 래퍼 뒤 진짜 DB 를 읽는다"           'kubectl exec pod/db -- psql billing -c "delete from payments"' "db=billing"
# G1: 대상 문구를 준 세그먼트가 판정 근거를 준 세그먼트와 같아야 한다.
assert_dst_has "G1: 체인된 두 번째 upsert 의 DB 를 지목"   'psql -d staging -c "select 1" && psql -d prod -c "INSERT INTO t (id) VALUES (1) ON CONFLICT (id) DO UPDATE SET a=1"' "db=prod"
# heredoc 본문의 '언급'을 SQL 호출로 오인하면 문서 작성이 파괴적 명령이 된다.
assert_dst_pass "heredoc: 본문이 psql 을 언급만 해도 무음"   "cat <<'EOF' > runbook.md
When the job fails, run psql and delete from the queue table.
EOF"
# G6-역방향: 미끼 주석·리터럴이 승인 문구의 **동사와 대상을 둘 다** 오도했다.
# 주석은 실행되지 않으므로 제거가 안전하고, 리터럴 내용은 공백화한다. 실행 가능한
# 텍스트에서 아무것도 안 걸리면 원문으로 되돌아가므로 동적 SQL 탐지력은 줄지 않는다.
assert_dst_has "G6: 주석 미끼 무시 — 실제 DROP 대상을 지목" \
  'psql -d prod -c "-- delete from decoy_table
drop table real_customers"' "테이블=real_customers"
assert_dst_has "G6: 리터럴 미끼 무시" \
  "psql -d prod -c \"select 'truncate audit_log'; drop table real_customers\"" "테이블=real_customers"
assert_dst_has "G6: 동적 SQL(리터럴 안에만 있음)은 여전히 잡는다" \
  "psql -d prod -c \"EXECUTE 'drop table x'\"" "SQL DROP"
assert_dst_pass "G6: 주석뿐이면 무음" 'psql -d prod -c "-- delete from t"'

# ReDoS: 이 훅은 PreToolUse 라 느려지면 그 자체가 도구 호출 차단이다. 실측으로 무제한
# lookahead 일 때 250KB SQL 에 9.4초, 620KB 에 60초 멈췄다. 페이로드 생성 비용을 재지
# 않도록 파일로 먼저 만들고 **훅 실행만** 계측한다(상한은 고친 뒤 실측의 5배 이상 여유).
BIG_JSON="$(mktemp)"
python3 -c "
import json
print(json.dumps({'tool_name':'Bash','tool_input':
  {'command':'psql -d db -c \"' + 'alter table t add column c int;'*8000 + '\"'},'cwd':'/tmp'}))" > "$BIG_JSON"
BIG_T0=$(python3 -c 'import time;print(int(time.time()*1000))')
python3 "$DST_SCRIPT" < "$BIG_JSON" >/dev/null 2>&1
BIG_MS=$(( $(python3 -c 'import time;print(int(time.time()*1000))') - BIG_T0 ))
rm -f "$BIG_JSON"
if [ "$BIG_MS" -lt 4000 ]; then PASS=$((PASS+1)); echo "  ok: ReDoS 회귀 — 250KB SQL 훅 실행 ${BIG_MS}ms (<4000, 결함 시 9400ms+)"
else FAIL=$((FAIL+1)); echo "  FAIL: ReDoS 회귀 — 250KB SQL 훅 실행에 ${BIG_MS}ms (상한 4000ms)"; fi

assert_dst_has  "heredoc: 진짜 SQL 은 여전히 잡는다"   "psql -h prod -d billing <<SQL
delete from payments where id=1;
SQL" "테이블=payments"
assert_dst_has "C2: 위치인자 DB명은 읽는다"          'psql billing -c "delete from t"' "db=billing"

echo "== contract_sync_check.py (H-SYNC) =="
SYNC_SCRIPT="$SCRIPTS/contract_sync_check.py"
json_stop() { # session_id, cwd, stop_hook_active
  printf '{"session_id":"%s","cwd":"%s","stop_hook_active":%s}' "$1" "$2" "$3"
}
sync_state() { echo "/tmp/guardrails-sync-$1.json"; }
run_sync() { # session_id, cwd, stop_active, spec_repo
  CAP_OUT="$(json_stop "$1" "$2" "$3" | GUARDRAILS_SPEC_REPO="$4" python3 "$SYNC_SCRIPT" 2>/dev/null)"
  CAP_RC=$?
}
# 케이스마다 새 레포를 만든다 — 상태가 새면 뒤 케이스가 엉뚱한 이유로 통과한다 (A3)
fresh_svc() { local d; d="$(make_repo dev-test)"; mkdir -p "$d/src/main/kotlin"; \
  printf 'class PhotoController\n' > "$d/src/main/kotlin/PhotoController.kt"; echo "$d"; }

SYNC_REPOS=""
SVC_REPO="$(fresh_svc)"; SPEC_REPO="$(make_repo dev-test)"; SYNC_REPOS="$SVC_REPO $SPEC_REPO"
SYNC_S="sync-session-$$"; rm -f "$(sync_state "$SYNC_S")"
CAP_OUT="$(json_stop "$SYNC_S" "$SVC_REPO" false | python3 "$SYNC_SCRIPT" 2>/dev/null)"; CAP_RC=$?
assert_silent "GUARDRAILS_SPEC_REPO 미설정 → 무음" "$CAP_OUT" "$CAP_RC"
run_sync "$SYNC_S" "$SVC_REPO" false "$SPEC_REPO"
assert_has "계약 파일 변경 + 스펙 레포 무변경 → 경고" "$CAP_OUT" "PhotoController.kt"
# A5 회귀: 판정 불가가 아니라 '변경 없음' 경로를 실제로 탄다
assert_has "A5: 경고 문구가 '변경 없음' 판정" "$CAP_OUT" "변경 없음"
run_sync "$SYNC_S" "$SVC_REPO" false "$SPEC_REPO"
assert_silent "동일 변경 집합 재실행 → 중복 발화 없음" "$CAP_OUT" "$CAP_RC"
SYNC_S2="sync-session2-$$"; rm -f "$(sync_state "$SYNC_S2")"
run_sync "$SYNC_S2" "$SVC_REPO" true "$SPEC_REPO"
assert_silent "stop_hook_active=true → 무음" "$CAP_OUT" "$CAP_RC"

# 스펙 레포에 미커밋 변경이 있으면 무음
SVC2="$(fresh_svc)"; SPEC2="$(make_repo dev-test)"; SYNC_REPOS="$SYNC_REPOS $SVC2 $SPEC2"
printf 'openapi: 3.0.0\n' > "$SPEC2/openapi.yaml"
SYNC_S3="sync-session3-$$"; rm -f "$(sync_state "$SYNC_S3")"
run_sync "$SYNC_S3" "$SVC2" false "$SPEC2"
assert_silent "스펙 레포에 미커밋 변경 → 무음" "$CAP_OUT" "$CAP_RC"

# A2 회귀: 스펙 레포에 '커밋됐지만 미푸시'인 변경이 있으면 upstream 미설정이어도 무음
SVC3="$(fresh_svc)"; SPEC3="$(make_repo dev-test)"; SYNC_REPOS="$SYNC_REPOS $SVC3 $SPEC3"
SPEC3_ORIGIN="$(mktemp -d)"; git init -q --bare -b dev-test "$SPEC3_ORIGIN"
git -C "$SPEC3" remote add origin "$SPEC3_ORIGIN"
git -C "$SPEC3" push -q origin dev-test 2>/dev/null   # init 커밋만 push (upstream 미설정 유지)
printf 'openapi: 3.0.0\n' > "$SPEC3/openapi.yaml"
git -C "$SPEC3" add -A && git -C "$SPEC3" -c user.email=t@t -c user.name=t commit -q -m spec
SYNC_S6="sync-session6-$$"; rm -f "$(sync_state "$SYNC_S6")"
run_sync "$SYNC_S6" "$SVC3" false "$SPEC3"
assert_silent "A2: 스펙 레포 커밋됨·미푸시(upstream 미설정) → 무음" "$CAP_OUT" "$CAP_RC"
# 알려진 한계 — 스펙 변경이 이미 push까지 끝난 상태는 구별할 수 없어 여전히 1회 묻는다.
# 우연이 아니라 의도된 동작임을 케이스로 고정한다 (README '알려진 한계' 참조).
git -C "$SPEC3" push -q origin dev-test 2>/dev/null
SYNC_S8="sync-session8-$$"; rm -f "$(sync_state "$SYNC_S8")"
run_sync "$SYNC_S8" "$SVC3" false "$SPEC3"
assert_has "알려진 한계: 스펙 변경이 push까지 끝나면 구별 불가 → 1회 질문" "$CAP_OUT" "변경 없음"

# A1 회귀: upstream 없는 브랜치에 '커밋된' 계약 변경 — 워킹트리는 clean
SVC4="$(make_repo dev-test)"; SPEC4="$(make_repo dev-test)"; SYNC_REPOS="$SYNC_REPOS $SVC4 $SPEC4"
git -C "$SVC4" remote add origin "$SPEC4" 2>/dev/null
git -C "$SVC4" checkout -q -b feature/new-api
mkdir -p "$SVC4/src/api"; printf 'class PhotoController\n' > "$SVC4/src/api/PhotoController.kt"
git -C "$SVC4" add -A && git -C "$SVC4" -c user.email=t@t -c user.name=t commit -q -m "add controller"
SYNC_S7="sync-session7-$$"; rm -f "$(sync_state "$SYNC_S7")"
run_sync "$SYNC_S7" "$SVC4" false "$SPEC4"
assert_has "A1: upstream 없는 브랜치의 커밋된 계약 변경 → 경고" "$CAP_OUT" "PhotoController.kt"

# 비계약 파일만 변경 → 무음 (스펙 레포는 깨끗한 새 것 — 누수 없음)
SVC5="$(make_repo dev-test)"; SPEC5="$(make_repo dev-test)"; SYNC_REPOS="$SYNC_REPOS $SVC5 $SPEC5"
printf 'internal helper\n' > "$SVC5/README-notes.md"
SYNC_S4="sync-session4-$$"; rm -f "$(sync_state "$SYNC_S4")"
run_sync "$SYNC_S4" "$SVC5" false "$SPEC5"
assert_silent "비계약 파일만 변경 → 무음" "$CAP_OUT" "$CAP_RC"
# A3 회귀: 위 케이스가 글롭 때문에 무음인지 증명 — 모든 경로를 계약으로 취급하면 경고해야 한다
CAP_OUT="$(json_stop "sync-a3-$$" "$SVC5" false | GUARDRAILS_SPEC_REPO="$SPEC5" GUARDRAILS_CONTRACT_GLOBS='*' python3 "$SYNC_SCRIPT" 2>/dev/null)"; CAP_RC=$?
assert_has "A3: 글롭을 '*'로 열면 같은 입력이 경고 — 무음이 글롭 덕분임을 증명" "$CAP_OUT" "README-notes.md"
rm -f "/tmp/guardrails-sync-sync-a3-$$.json"

# ── B4: 스펙 레포의 '변경'은 계약 파일 변경이어야 한다 ──────────────────────
# .DS_Store 하나나 무관한 커밋이 가드를 세션 내내 끄면, 억제 조건이 사실상 '레포가
# 조금이라도 지저분한가'가 되어 존재 이유가 사라진다.
SVC7="$(fresh_svc)"; SPEC7="$(make_repo dev-test)"; SYNC_REPOS="$SYNC_REPOS $SVC7 $SPEC7"
printf 'junk\n' > "$SPEC7/.DS_Store"
SYNC_S9="sync-session9-$$"; rm -f "$(sync_state "$SYNC_S9")"
run_sync "$SYNC_S9" "$SVC7" false "$SPEC7"
assert_has "B4: 스펙 레포에 비계약 파일만 더러움 → 경고 유지" "$CAP_OUT" "PhotoController.kt"

SVC8="$(fresh_svc)"; SPEC8="$(make_repo dev-test)"; SYNC_REPOS="$SYNC_REPOS $SVC8 $SPEC8"
printf 'notes\n' > "$SPEC8/NOTES.md"
git -C "$SPEC8" add -A && git -C "$SPEC8" -c user.email=t@t -c user.name=t commit -q -m notes
SPEC8_ORIGIN="$(mktemp -d)"; git init -q --bare -b dev-test "$SPEC8_ORIGIN"
git -C "$SPEC8" remote add origin "$SPEC8_ORIGIN"
SYNC_S10="sync-session10-$$"; rm -f "$(sync_state "$SYNC_S10")"
run_sync "$SYNC_S10" "$SVC8" false "$SPEC8"
assert_has "B4: 스펙 레포의 미푸시 커밋이 비계약 파일뿐 → 경고 유지" "$CAP_OUT" "PhotoController.kt"

SVC9="$(fresh_svc)"; SPEC9="$(make_repo dev-test)"; SYNC_REPOS="$SYNC_REPOS $SVC9 $SPEC9"
printf 'junk\n' > "$SPEC9/.DS_Store"
printf 'openapi: 3.0.0\n' > "$SPEC9/openapi.yaml"
SYNC_S11="sync-session11-$$"; rm -f "$(sync_state "$SYNC_S11")"
run_sync "$SYNC_S11" "$SVC9" false "$SPEC9"
assert_silent "B4: 계약 파일이 섞여 있으면 무음(억제 유지)" "$CAP_OUT" "$CAP_RC"

# 설정 오류: GUARDRAILS_SPEC_REPO가 git repo가 아니면 별도 메시지
SVC6="$(fresh_svc)"; SYNC_REPOS="$SYNC_REPOS $SVC6"
NOTREPO="$(mktemp -d)"
SYNC_S5="sync-session5-$$"; rm -f "$(sync_state "$SYNC_S5")"
run_sync "$SYNC_S5" "$SVC6" false "$NOTREPO"
assert_has "설정 오류(비-git 스펙 경로) → 전용 경고" "$CAP_OUT" "git 저장소가 아니다"

rm -f "$(sync_state "$SYNC_S")" "$(sync_state "$SYNC_S2")" "$(sync_state "$SYNC_S3")" \
      "$(sync_state "$SYNC_S4")" "$(sync_state "$SYNC_S5")" "$(sync_state "$SYNC_S6")" \
      "$(sync_state "$SYNC_S7")" "$(sync_state "$SYNC_S8")"
rm -f "$(ctx_state "$CTX_D5_S")"
rm -rf $SYNC_REPOS "$NOTREPO" "$D5_BASE" "$SPEC3_ORIGIN"

rm -f "$(ctx_state "$CTX_S")" "$(ctx_state "$CTX_OFF_S")" "$(ctx_state "$CTX_TH_S")" "$(ctx_state "$CTX_B_S")"
rm -rf "$CTX_REPO" "$CTX_REPO2" "$CTX_NONGIT" "$CTX_UP" "$CTX_CLONE"
rm -rf "$MAIN_REPO" "$FEAT_REPO" "$DEVELOP_REPO" "$RELEASE_REPO" "$AUDIT_REPO" "$NONGIT" "$BOTH_REPO" "$GH_REPO"

echo
echo "== 자기감사: 실행되지 않은 단언 =="
# bash 는 정의되지 않은 명령을 표준에러에 한 줄 쓰고 계속 진행한다 — PASS 도
# FAIL 도 늘지 않아 스위트는 초록으로 남는다. 근거·판정은 아래 스크립트에 있다.
# 헬퍼 이름을 이 파일에 문자열로 적지 않는다: 케이스 수를 세는 불변식 검사가
# 그 문자열을 케이스 호출로 오인해 집계가 부풀었다(실측 2건).
# rc 를 반드시 본다 — 스크립트가 없거나 죽으면 출력이 비어 감사가 조용히 통과한다.
# 실측: rc 검사 없이 audit-assertions.py 를 지웠을 때 스위트가 213/0 으로 초록이었다.
UNDEF="$(python3 "$(dirname "$SELF_PATH")/audit-assertions.py" "$SELF_PATH" 2>&1)"; UNDEF_RC=$?
[ "$UNDEF_RC" -eq 0 ] || UNDEF="감사 스크립트가 돌지 않았다(rc=$UNDEF_RC): $UNDEF"
assert_silent "자기감사: 모든 최상위 단언이 정의 뒤에서 호출된다" "$UNDEF" 0

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
