#!/usr/bin/env python3
"""PreToolUse(Bash) — 보호 브랜치에 대한 git commit / git push 차단/확인 (H1).

사고 이력: 2026-05-08 api-first repo master 직접 push — 정정(force push)도 권한 거부되어
사용자가 직접 수습. env 브랜치(develop 등) 직접 push는 promote merge conflict의 근본 원인.

정책:
- 현재 브랜치가 하드 보호 브랜치이면 `git commit` 차단(exit 2 + stderr) → feature 브랜치 분기 안내
- push 대상 브랜치가 하드 보호 브랜치이면 `git push` 차단(exit 2 + stderr)
  (refspec·`+force` 접두·`--all`/`--mirror` 처리, 미지정 시 현재 브랜치, `git -C <path>` 존중)
- 하드 차단 기본: master, main  (dev-test는 의도적으로 제외 — 팀 작업 베이스)
- ask 기본: develop, release/*  (실워크플로 배포 트리거 — 하드 차단 대신 사용자 확인만 요청)
  매치 시 exit 2가 아니라 stdout에 PreToolUse ask JSON을 출력하고 exit 0
  (사용자 1클릭 승인/거부; hookSpecificOutput.permissionDecision="ask")
- 하드 차단이 ask보다 우선(브랜치가 두 목록 모두에 매치하면 하드 차단)
- 오버라이드: GUARDRAILS_PROTECTED_BRANCHES(하드), GUARDRAILS_ASK_BRANCHES(ask) —
  둘 다 콤마 구분 문자열, * 와일드카드
- 하드 차단은 사용자가 직접 실행하거나 예외 설정으로 우회 가능

파싱: shlex 토큰화(punctuation_chars) → 연산자(&&, ;, | 등)로 단순 명령 분리 →
명령별 git 서브커맨드 판정. 따옴표 안 텍스트(커밋 메시지 등)는 한 토큰이라 오탐하지 않는다.

D3 수정: `--force-with-lease`는 PUSH_OPTS_WITH_VALUE에서 제외한다. bare 형태
(`--force-with-lease origin feature:main`)에서 이 옵션을 "값 동반" 취급하면 다음
토큰(remote)을 값으로 오인해 refspec 파싱이 붕괴한다 — bare·`=ref` 형태 모두
`startswith("-")` 일반 분기로 자연 처리되므로 별도 등재가 불필요하다.
"""
import fnmatch
import json
import os
import re
import shlex
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _hookio import as_dicts, as_text, read_event, tool_input  # noqa: E402

# E1(실측): 사람이 없는 실행에서 `ask` 는 승인 요청이 아니라 거부가 된다.
HEADLESS_NOTE = (
    "사람이 없는 자율 실행에서는 이 확인이 거부로 처리된다 — 재시도하지 말고 사용자에게 보고하라."
)
DEFAULT_PROTECTED = ["master", "main"]
DEFAULT_ASK = ["develop", "release/*"]

# git 전역 옵션 중 값을 별도 토큰으로 동반하는 것
GIT_GLOBAL_OPTS_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path"}
# push 옵션 중 값을 별도 토큰으로 동반하는 것 (--force-with-lease는 D3 참고 — 의도적으로 제외)
PUSH_OPTS_WITH_VALUE = {"--repo", "--push-option", "-o", "--receive-pack", "--exec"}


def protected_patterns():
    env = os.environ.get("GUARDRAILS_PROTECTED_BRANCHES", "").strip()
    if env:
        return [p.strip() for p in env.split(",") if p.strip()]
    return DEFAULT_PROTECTED


def ask_patterns():
    env = os.environ.get("GUARDRAILS_ASK_BRANCHES", "").strip()
    if env:
        return [p.strip() for p in env.split(",") if p.strip()]
    return DEFAULT_ASK


def is_protected(branch, patterns):
    if not branch:
        return False
    return any(fnmatch.fnmatch(branch, p) for p in patterns)


def run_git(cwd, *args):
    try:
        out = subprocess.run(
            ["git", *args], cwd=cwd, capture_output=True, text=True, timeout=5
        )
        if out.returncode == 0:
            return out.stdout.strip()
    except Exception:
        pass
    return None


def current_branch(cwd):
    return run_git(cwd, "branch", "--show-current")


def local_branches(cwd):
    out = run_git(cwd, "for-each-ref", "--format=%(refname:short)", "refs/heads")
    return out.splitlines() if out else []


def strip_comment(command):
    """bash 규칙으로 주석을 잘라낸다 — `#` 는 **단어 처음**에서만 주석이다.

    BP-1: shlex 의 기본 commenters 는 단어 중간의 `#` 도 주석 시작으로 본다.
    실측 — `curl -s https://ex.com/docs#install && kubectl delete pods -A` 가
    ['curl','-s','https://ex.com/docs'] 로 잘려 뒤의 `kubectl delete -A` 가
    통째로 안 보인다. tokenize 는 리스트를 돌려주므로 파싱 실패용 fail-safe 도
    발동하지 않는다. `--grep=#42` `--color=#fff` 도 같은 형태다.
    반대로 commenters 를 끄기만 하면 진짜 주석(`echo hi # kubectl delete -A`)이
    명령으로 읽혀 오지목한다. 그래서 인용 상태를 추적하며 직접 자른다.

    자르지 않는 쪽으로 기운다 — 잘못 자르면 뒤 명령이 안 보여 fail-open 이고,
    덜 자르면 무해한 명령을 한 번 더 확인받는 것으로 끝난다.
    """
    quote = None
    boundary = True                      # 직전이 단어 경계인가(문자열 처음·공백·제어 연산자)
    i = 0
    n = len(command)
    while i < n:
        ch = command[i]
        if quote:
            if quote == "'":
                if ch == "'":
                    quote = None
            else:                        # 큰따옴표 안에서는 역슬래시 이스케이프가 유효하다
                if ch == "\\":
                    i += 2
                    continue
                if ch == quote:
                    quote = None
            boundary = False
        elif ch == "\\":
            i += 2
            boundary = False
            continue
        elif ch in "'\"":
            quote = ch
            boundary = False
        elif ch == "#" and boundary:
            return command[:i]
        elif ch.isspace() or ch in ";&|()":
            boundary = True
        else:
            boundary = False
        i += 1
    return command


def tokenize(command):
    """shlex 토큰화. 실패(따옴표 불균형 등) 시 None — 판정 불가는 fail-open.

    주석은 strip_comment 가 bash 규칙으로 먼저 잘라내므로 shlex 의 commenters 는
    끈다 — 켜두면 단어 중간의 `#` 에서도 토큰 스트림이 끊긴다(BP-1).
    """
    try:
        lex = shlex.shlex(strip_comment(command), posix=True, punctuation_chars=True)
        lex.whitespace_split = True
        lex.commenters = ""
        return list(lex)
    except ValueError:
        return None


def split_simple_commands(tokens):
    """연산자 토큰(&&, ||, ;, |, &, 리다이렉트, 괄호)으로 단순 명령 분리."""
    puncts = set("();&|<>")
    commands, cur = [], []
    for tok in tokens:
        if tok and all(ch in puncts for ch in tok):
            if cur:
                commands.append(cur)
            cur = []
        else:
            cur.append(tok)
    if cur:
        commands.append(cur)
    return commands


def split_control_commands(tokens):
    """제어 연산자(&&, ||, ;, |, &, 괄호)로만 분리 — 리다이렉트는 자르지 않는다.

    split_simple_commands 는 `<` `>` `<<` 에서도 자르기 때문에 `psql < dump.sql` 이나
    heredoc 형태에서 **클라이언트와 본문이 서로 다른 조각으로 갈린다**. 명령 동사 판정에는
    그 분리가 맞지만(리다이렉트 뒤는 파일명이지 명령이 아니다), 본문 내용을 봐야 하는
    SQL 판정에는 틀리다. 두 용도에 각각 맞는 분리기를 둔다.
    """
    puncts = set("();&|")
    commands, cur = [], []
    for tok in tokens:
        if tok and all(ch in puncts for ch in tok):
            if cur:
                commands.append(cur)
            cur = []
        else:
            cur.append(tok)
    if cur:
        commands.append(cur)
    return commands


# ── 동사 위치 판정 (H-DST-1 / FIND-1 회귀) ────────────────────────────────────
# 사고: argv[0]만 보면 래퍼 한 단어에 가드가 통째로 무력화된다. 실측된 무음 통과 형태 —
#   `... | xargs kubectl delete` · `for ns in ...; do kubectl delete ns $ns; done`
#   `if true; then kubectl delete pods -A; fi` · `sh -c "kubectl delete pods -A"`
#   `sudo|timeout|env ... kubectl delete ...` · `kubectl exec ... -- kubectl delete pods -A`
# 유일한 하드 차단(delete -A)까지 뚫렸다. 아래 계층이 실제 동사 위치를 찾아낸다.

SHELL_KEYWORDS = {
    "do", "done", "then", "else", "elif", "fi", "while", "for", "until", "in",
    "case", "esac", "select", "function", "if", "!", "{", "}", "[[", "]]", "coproc",
}
# 뒤따르는 토큰이 진짜 명령인 래퍼. 값을 동반하는 자체 옵션은 표로 건너뛴다.
WRAPPER_OPTS_WITH_VALUE = {
    "sudo": {"-u", "--user", "-g", "--group", "-p", "--prompt", "-C", "--close-from",
             "-D", "--chdir", "-h", "--host", "-r", "--role", "-t", "--type",
             "-T", "--command-timeout", "-U", "--other-user"},
    "doas": {"-u", "-C"},
    "timeout": {"-s", "--signal", "-k", "--kill-after"},
    "xargs": {"-I", "-i", "-n", "--max-args", "-L", "-P", "--max-procs", "-s",
              "--max-chars", "-E", "-e", "--eof", "-d", "--delimiter",
              "-a", "--arg-file", "--replace", "--process-slot-var"},
    "env": {"-u", "--unset", "-C", "--chdir", "-S", "--split-string"},
    "nice": {"-n", "--adjustment"},
    "ionice": {"-c", "--class", "-n", "--classdata", "-p", "--pid"},
    "stdbuf": {"-i", "--input", "-o", "--output", "-e", "--error"},
    "nohup": set(),
    "setsid": set(),
    "command": set(),
    "builtin": set(),
    "time": set(),
    "exec": set(),
    "script": {"-c"},
}
# 첫 위치인자가 명령이 아니라 값인 래퍼 (timeout 의 지속시간 등)
WRAPPER_LEADING_POSITIONAL = {"timeout"}
SHELL_INTERPRETERS = {"sh", "bash", "zsh", "dash", "ksh", "ash", "busybox"}
DURATION_RE = re.compile(r"^\d+(\.\d+)?[smhd]?$")
XARGS_PLACEHOLDER_RE = re.compile(r"^[{}\[\]%]+$")


def _strip_leading_noise(tokens):
    """선행 셸 키워드·괄호·env 할당(VAR=val)을 제거."""
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if tok in SHELL_KEYWORDS:
            i += 1
            continue
        if "=" in tok and not tok.startswith("-"):
            name = tok.split("=", 1)[0]
            if name.isidentifier():
                i += 1
                continue
        break
    return tokens[i:]


def _skip_wrapper_args(name, args):
    """래퍼 자체의 옵션·값·지속시간·플레이스홀더를 건너뛴 나머지."""
    opts = WRAPPER_OPTS_WITH_VALUE.get(name, set())
    i = 0
    leading_positional = name in WRAPPER_LEADING_POSITIONAL
    while i < len(args):
        tok = args[i]
        if tok == "--":
            i += 1
            continue
        if tok in opts:
            i += 2
            continue
        if tok.startswith("-"):
            i += 1
            continue
        if "=" in tok and tok.split("=", 1)[0].isidentifier():
            i += 1
            continue
        if XARGS_PLACEHOLDER_RE.match(tok):
            i += 1
            continue
        if leading_positional and DURATION_RE.match(tok):
            leading_positional = False
            i += 1
            continue
        break
    return args[i:]


def effective_commands(simple, _depth=0):
    """단순 명령 하나에서 **실제로 실행되는 명령** 후보들을 뽑는다.

    셸 키워드·env 할당을 벗기고, 래퍼(sudo/timeout/xargs/env/nice/nohup …)를 통과하고,
    `sh -c "..."` 페이로드를 다시 토큰화하고, `--` 뒤 구간을 별도 후보로 추가한다.
    판정 불가(따옴표 불균형 등)는 조용히 건너뛴다 — 이 계층은 후보를 넓히기만 한다.

    알려진 한계: 여기 표에 없는 래퍼는 통과하지 못한다. 미지 래퍼를 토큰 스캔으로
    잡으려 하면 `echo kubectl delete pods -A` 같은 출력문까지 걸려 하드 차단이 오발한다.
    """
    if _depth > 4 or not simple:
        return []
    stripped = _strip_leading_noise(simple)
    if not stripped:
        return []

    out = [stripped]
    name = os.path.basename(stripped[0])
    rest = stripped[1:]

    if name in SHELL_INTERPRETERS:
        for i, tok in enumerate(rest):
            if tok.startswith("-") and "c" in tok.lstrip("-") and i + 1 < len(rest):
                inner = tokenize(rest[i + 1])
                if inner:
                    for sub in split_simple_commands(inner):
                        out.extend(effective_commands(sub, _depth + 1))
                break
    elif name in WRAPPER_OPTS_WITH_VALUE:
        inner = _skip_wrapper_args(name, rest)
        if inner and inner != stripped:
            out.extend(effective_commands(inner, _depth + 1))

    # `--` 뒤 구간: `kubectl exec pod -- kubectl delete pods -A` 처럼 별도 명령이 온다.
    if "--" in stripped:
        tail = stripped[stripped.index("--") + 1:]
        if tail:
            out.extend(effective_commands(tail, _depth + 1))

    seen, uniq = set(), []
    for cand in out:
        key = tuple(cand)
        if key not in seen:
            seen.add(key)
            uniq.append(cand)
    return uniq


def checkout_new_branch(subcommand, args):
    """`checkout -b/-B <br>`·`switch -c/-C <br>` (명시적 신규 브랜치) → 새 브랜치 이름 반환, 아니면 None."""
    new_opts = {"checkout": ("-b", "-B"), "switch": ("-c", "-C")}.get(subcommand)
    if not new_opts:
        return None
    for i, tok in enumerate(args):
        if tok in new_opts and i + 1 < len(args):
            return args[i + 1]
    return None


def checkout_target_branch(args):
    """`checkout`/`switch`의 단일 위치인자(pathspec 구분 없이) 추출. 옵션 제외 위치인자가
    정확히 하나면 그 값을, 아니면(0개 또는 2개 이상 — pathspec 다중 등) None을 반환."""
    positional = []
    skip_next = False
    for tok in args:
        if skip_next:
            skip_next = False
            continue
        if tok == "--":
            continue
        if tok.startswith("-"):
            # -b/-B/-c/-C 등 값 동반 옵션은 이미 checkout_new_branch에서 처리 대상 —
            # 여기 도달했다는 것은 신규 브랜치 생성이 아니므로 값 스킵 불필요한 단순 플래그로 취급
            continue
        positional.append(tok)
    return positional[0] if len(positional) == 1 else None


def parse_git_invocation(tokens):
    """단순 명령에서 (subcommand, subcommand 이후 토큰, -C 경로 오버라이드) 추출.
    git 명령이 아니면 None.

    선행 셸 키워드·env 할당은 _strip_leading_noise 가 벗긴다. 래퍼(`sudo git push …`)와
    `sh -c` 형태는 호출부에서 effective_commands 가 후보로 펼쳐 이 함수에 넘긴다.
    """
    tokens = _strip_leading_noise(tokens)
    if not tokens or os.path.basename(tokens[0]) != "git":
        return None
    i = 1
    cwd_override = None
    while i < len(tokens):
        tok = tokens[i]
        if tok in GIT_GLOBAL_OPTS_WITH_VALUE:
            if tok == "-C" and i + 1 < len(tokens):
                cwd_override = tokens[i + 1]
            i += 2
            continue
        if tok.startswith("-"):
            i += 1
            continue
        return tok, tokens[i + 1:], cwd_override
    return None


def push_analysis(args):
    """push 인자 → (targets, push_all). targets 빈 리스트 = 현재 브랜치 폴백."""
    push_all = False
    positional = []
    skip_next = False
    for tok in args:
        if skip_next:
            skip_next = False
            continue
        if tok in ("--all", "--branches", "--mirror"):
            push_all = True
            continue
        if tok in PUSH_OPTS_WITH_VALUE:
            skip_next = True
            continue
        if tok.startswith("-"):
            continue
        positional.append(tok)
    targets = []
    for spec in positional[1:]:  # positional[0] = remote
        dst = spec.split(":", 1)[1] if ":" in spec else spec
        dst = dst.lstrip("+").replace("refs/heads/", "")
        if dst and dst != "HEAD":
            targets.append(dst)
    return targets, push_all


def block(message):
    sys.stderr.write(message)
    sys.exit(2)


def ask(branch):
    payload = {
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "ask",
            "permissionDecisionReason": (
                f"[guardrails] '{branch}'는 배포 트리거 브랜치입니다 — 의도된 push/commit인지 확인\n"
                f"{HEADLESS_NOTE}"
            ),
        }
    }
    print(json.dumps(payload, ensure_ascii=False))
    sys.exit(0)


def main():
    data = read_event()
    if as_text(data.get("tool_name")) != "Bash":
        sys.exit(0)
    command = as_text(tool_input(data).get("command"))
    if "git" not in command:
        sys.exit(0)
    base_cwd = as_text(data.get("cwd")) or os.getcwd()
    patterns = protected_patterns()
    ask_pats = ask_patterns()

    tokens = tokenize(command)
    if tokens is None:
        sys.exit(0)

    # F3: 복합 명령 순회 중 브랜치 컨텍스트 — effective cwd(-C 오버라이드 or 기본)별로 keying.
    # 컨텍스트가 없는(None) cwd는 기존 라이브 판정(current_branch)으로 폴백.
    branch_context = {}

    candidates = []
    for simple in split_simple_commands(tokens):
        candidates.extend(effective_commands(simple))

    for simple in candidates:
        parsed = parse_git_invocation(simple)
        if not parsed:
            continue
        subcommand, args, cwd_override = parsed
        cwd = os.path.join(base_cwd, cwd_override) if cwd_override else base_cwd

        if subcommand in ("checkout", "switch"):
            new_branch = checkout_new_branch(subcommand, args)
            if new_branch is not None:
                branch_context[cwd] = new_branch
            else:
                target = checkout_target_branch(args)
                if target and (is_protected(target, patterns) or is_protected(target, ask_pats)):
                    branch_context[cwd] = target
                else:
                    branch_context[cwd] = None
            continue

        if subcommand == "commit":
            branch = branch_context.get(cwd) or current_branch(cwd)
            if is_protected(branch, patterns):
                block(
                    f"[guardrails] 현재 브랜치 '{branch}'는 보호 브랜치입니다 — 직접 commit 금지.\n"
                    f"feature 브랜치를 먼저 만드세요: git checkout -b <feature-branch>\n"
                    f"의도된 작업이라면 사용자에게 직접 실행을 요청하세요. "
                    f"(예외: GUARDRAILS_PROTECTED_BRANCHES 환경변수)\n"
                )
            elif is_protected(branch, ask_pats):
                ask(branch)

        elif subcommand == "push":
            targets, push_all = push_analysis(args)
            if push_all:
                hits = [b for b in local_branches(cwd) if is_protected(b, patterns)]
                if hits:
                    block(
                        f"[guardrails] 'push --all/--mirror'는 보호 브랜치({', '.join(hits)})를 포함합니다 — 차단.\n"
                        f"브랜치를 명시해 push하거나 사용자에게 직접 실행을 요청하세요.\n"
                    )
                ask_hits = [b for b in local_branches(cwd) if is_protected(b, ask_pats)]
                if ask_hits:
                    ask(", ".join(ask_hits))
                continue
            if not targets:
                b = current_branch(cwd)
                targets = [b] if b else []
            for target in targets:
                if is_protected(target, patterns):
                    block(
                        f"[guardrails] '{target}'는 보호 브랜치입니다 — 직접 push 금지.\n"
                        f"push/배포/merge는 사용자 승인 사항입니다. 사용자에게 직접 실행을 요청하세요. "
                        f"(예외: GUARDRAILS_PROTECTED_BRANCHES 환경변수)\n"
                    )
            for target in targets:
                if is_protected(target, ask_pats):
                    ask(target)
            # 타깃이 셸 변수/치환이면 브랜치명을 해석할 수 없다. 무음은 fail-open —
            # `git push origin $BRANCH` 의 $BRANCH 가 main 일 수 있다. 판정 불가는
            # 통과가 아니라 확인이다(A1 에서 세운 fail-safe 원칙과 같은 방향).
            for target in targets:
                if "$" in target or "`" in target:
                    ask(f"{target} (셸 변수 — 브랜치명 해석 불가)")

    sys.exit(0)


if __name__ == "__main__":
    main()
