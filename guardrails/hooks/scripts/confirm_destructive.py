#!/usr/bin/env python3
"""PreToolUse(Bash|Write|Edit|MultiEdit) — 파괴적/외부영향 작업의 대상 증명 (H-DST).

사고 이력(usage insights 2026-07~08 실측):
- 남의 한 달 된 프로덕션 webapp(deploy 74f4ad0c)을 대상으로 배포를 진행 → 전체 롤백.
- COALESCE 없는 upsert가 session_file_id를 복구 불가하게 덮어씀.
- k8s replica/resource 축소가 프로덕션 메모리를 limit의 81%까지 밀어올려 롤백 권고로 종료.

이 사고들은 **행위가 아니라 대상이 틀린 것**이다. 배포도 upsert도 축소도 해야 하는
작업이었다. 그래서 차단이 아니라 **대상 식별자를 승인 문구에 박아서 확인**시킨다 —
사용자가 무엇을 승인하는지 보이지 않으면 승인은 무의미하다.

정책:
- ask(사용자 1클릭 확인): kubectl delete/scale/patch/replace/drain/cordon/taint,
  kubectl rollout undo|restart, argocd app delete|rollback, argocd app sync --prune,
  helm uninstall|delete|rollback, SQL 클라이언트를 통한 DELETE/UPDATE/TRUNCATE/DROP/ALTER..DROP,
  그리고 COALESCE 없는 ON CONFLICT ... DO UPDATE SET(Bash·파일 저장 양쪽).
- block(exit 2): kubectl delete --all-namespaces/-A — 에이전트가 개시할 정당한 용례가 없다.
- 제외(의도적): kubectl apply, argocd app sync(--prune 없음) — 정상 배포 경로다.
  여기에 ask를 걸면 확인 프롬프트가 일상이 되어 사용자가 눈감고 승인하게 되고,
  그러면 진짜 위험한 ask도 같이 통과한다. 확인은 희소해야 작동한다.

판정은 **서브커맨드만으로** 결정된다. 대상 문자열 파싱은 승인 문구를 채우는 용도라
파싱이 빗나가도 판정이 뒤집히지 않는다(설명이 부실해질 뿐 오차단은 발생하지 않는다).

kube-context/namespace는 assert_context와 동일하게 kubeconfig 파일에서 직접 읽는다
(kubectl 서브프로세스를 띄우지 않는다).

오버라이드: GUARDRAILS_DESTRUCTIVE_OFF=1 → 비활성
"""
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _hookio import as_dicts, as_text, read_event, tool_input  # noqa: E402
from assert_context import kube_context  # noqa: E402
from protect_branches import (  # noqa: E402
    effective_commands,
    split_control_commands,
    split_simple_commands,
    tokenize,
)

KUBECTL_DESTRUCTIVE = {
    "delete": "리소스 삭제",
    "scale": "replica 수 변경",
    "patch": "리소스 즉시 수정",
    "replace": "리소스 교체",
    "drain": "노드 비우기",
    "cordon": "노드 스케줄 차단",
    "taint": "노드 taint 변경",
}
KUBECTL_ROLLOUT_DESTRUCTIVE = {"undo": "롤아웃 되돌리기", "restart": "롤아웃 재시작"}
# find_verb 가 찾는 동사 집합 — 파괴적 동사 + 하위 동사를 가진 상위 동사.
KUBECTL_VERBS = set(KUBECTL_DESTRUCTIVE) | {"rollout"}
ARGOCD_APP_DESTRUCTIVE = {"delete": "앱 삭제", "rollback": "앱 롤백"}
# sync 는 --prune 이 붙을 때만 파괴적이라 동사 탐색 집합에는 포함하되 라벨은 조건부다.
ARGOCD_APP_VERBS = set(ARGOCD_APP_DESTRUCTIVE) | {"sync"}
HELM_DESTRUCTIVE = {"uninstall": "릴리즈 삭제", "delete": "릴리즈 삭제", "rollback": "릴리즈 롤백"}

SQL_CLIENTS = {"psql", "mysql", "mariadb", "clickhouse-client"}
# B1: mongosh/mongo 는 SQL 을 내지 않는다. SQL_CLIENTS 에 넣어두면 상수는 커버를
# 주장하는데 판정 패턴이 하나도 걸리지 않아 가드가 증명 가능하게 무력해진다.
MONGO_CLIENTS = {"mongosh", "mongo"}
MONGO_DESTRUCTIVE = [
    (re.compile(r"\bdropDatabase\s*\(", re.I), "dropDatabase()"),
    (re.compile(r"\.drop\s*\(", re.I), "drop()"),
    (re.compile(r"\bdeleteMany\s*\(", re.I), "deleteMany()"),
    (re.compile(r"\bdeleteOne\s*\(", re.I), "deleteOne()"),
    (re.compile(r"\.remove\s*\(", re.I), "remove()"),
    (re.compile(r"\bdropIndexe?s?\s*\(", re.I), "dropIndex()"),
]
SQL_DESTRUCTIVE = [
    (re.compile(r"\bdelete\s+from\b", re.I), "DELETE FROM"),
    (re.compile(r"\btruncate\b", re.I), "TRUNCATE"),
    (re.compile(r"\bdrop\s+(table|database|schema|index|column)\b", re.I), "DROP"),
    (re.compile(r"\bupdate\s+[\w.\"`]+\s+set\b", re.I), "UPDATE ... SET"),
    # 창을 고정하지 않으면 본문 길이에 대해 2차로 폭발한다(실측: 644KB · 60초).
    # 이 훅은 PreToolUse 라 그동안 Bash 호출이 통째로 멈춘다 — 세션이 멎는다.
    # UPSERT_RE 와 같은 상한을 쓴다. ALTER..DROP 은 한 문장 안에 있으므로 손실 없다.
    (re.compile(r"\balter\s+table\b[^;]{0,400}?\bdrop\b", re.I), "ALTER TABLE ... DROP"),
]
UPSERT_RE = re.compile(r"\bon\s+conflict\b[\s\S]{0,400}?\bdo\s+update\s+set\b", re.I)
# 이 훅은 모든 Bash/Write/Edit 앞에 선다. 병리적으로 큰 입력에 시간을 쓰면 그 자체가
# 도구 호출 차단이 된다 — 판정에 필요한 것은 명령의 앞부분이므로 상한을 둔다.
SCAN_LIMIT = 256 * 1024


def clip(text):
    return text if len(text) <= SCAN_LIMIT else text[:SCAN_LIMIT]
# C2: README 는 "대상 식별자를 문구에 박아 ask" 라고 선언하는데 SQL/UPSERT 분기는
# host·db·table 을 하나도 적지 않았다. 승인 문구에서 대상이 안 보이면 승인은 무의미하다.
SQL_HOST_OPTS = ["-h", "--host"]
SQL_DB_OPTS = ["-d", "--dbname", "-D", "--database"]
# G2: `ALTER TABLE x DROP COLUMN y` 의 대상은 x 다. DROP 패턴이 먼저 매치하면
# 컬럼/인덱스 이름을 테이블로 보고한다 — 확신에 차서 틀린 대상을 지목하는 것이
# 대상 표기 기능의 최악 실패다. ALTER 를 DROP 보다 앞에 둔다.
# `only`·`if exists`·`concurrently` 등 한정어도 건너뛴다(Postgres `TRUNCATE ONLY t`).
SQL_QUALIFIER = r"(?:(?:only|table|if\s+exists|concurrently|temporary|temp)\s+)*"
SQL_IDENT = r"([\w.\"`]+)"
SQL_TABLE_RE = [
    re.compile(r"\balter\s+table\s+" + SQL_QUALIFIER + SQL_IDENT, re.I),
    re.compile(r"\bdelete\s+from\s+" + SQL_QUALIFIER + SQL_IDENT, re.I),
    re.compile(r"\btruncate\s+" + SQL_QUALIFIER + SQL_IDENT, re.I),
    re.compile(r"\bdrop\s+(?:table|database|schema|index|column)\s+" + SQL_QUALIFIER + SQL_IDENT, re.I),
    re.compile(r"\bupdate\s+" + SQL_QUALIFIER + SQL_IDENT + r"\s+set\b", re.I),
    re.compile(r"\binsert\s+into\s+" + SQL_QUALIFIER + SQL_IDENT, re.I),
]
MONGO_TARGET_RE = re.compile(r"\bdb\.([\w.]+)\.\w+\s*\(", re.I)
TABLE_QUOTES = "\"`'"
# 위치인자로 DB 이름을 읽을 때 옵션 값을 건너뛰지 않으면 `psql -c "delete from t"` 에서
# `-c` 의 값이 DB 이름으로 잡힌다 — 문구가 확신에 차서 틀린 대상을 지목한다.
# G3/G5: 클라이언트마다 같은 짧은 플래그의 arity 가 다르다(psql `-p`=포트,
# mysql `-p`=값 없는 암호 플래그). 하나로 합치면 값을 잘못 삼켜 SQL 문 자체나
# 암호가 DB 이름으로 보고된다. 클라이언트별로 나눈다 — 미지 클라이언트는 공통분모만.
SQL_OPTS_COMMON = {"-h", "--host", "-u", "--user", "-U", "--username",
                   "-d", "--dbname", "-f", "--file", "-o", "--output"}
SQL_OPTS_BY_CLIENT = {
    "psql": SQL_OPTS_COMMON | {"-c", "--command", "-p", "--port", "-v", "--set",
                               "--variable", "-L", "--log-file", "-F", "-R", "-P", "--pset"},
    "mysql": SQL_OPTS_COMMON | {"-e", "--execute", "-D", "--database", "-P", "--port",
                                "-S", "--socket", "--default-character-set"},
    "mariadb": SQL_OPTS_COMMON | {"-e", "--execute", "-D", "--database", "-P", "--port",
                                  "-S", "--socket", "--default-character-set"},
    "clickhouse-client": SQL_OPTS_COMMON | {"-q", "--query", "--password", "--port",
                                            "--database", "--format"},
    "mongosh": SQL_OPTS_COMMON | {"--eval", "--port", "--authenticationDatabase",
                                  "--password", "-p"},
    "mongo": SQL_OPTS_COMMON | {"--eval", "--port", "--authenticationDatabase",
                                "--password", "-p"},
}
SQL_OPTS_WITH_VALUE = SQL_OPTS_COMMON


def sql_executable_text(body, blank_literals=True):
    """SQL 주석을 제거하고 문자열 리터럴 내용을 공백화한 텍스트.

    G6(역방향): 미끼가 승인 문구를 통째로 오도한다 —
      `-- delete from decoy_table\ndrop table real_customers` 는 `DELETE FROM decoy_table`
      로 표시되지만 실제로는 real_customers 를 DROP 한다. 동사도 대상도 둘 다 틀린다.
    주석은 절대 실행되지 않으므로 제거가 안전하다. 리터럴은 내용만 지운다.

    **판정은 이 텍스트에서 먼저 하되, 여기서 아무것도 안 걸리면 원문으로 되돌아간다** —
    `EXECUTE 'drop table x'` 같은 동적 SQL 은 리터럴 안에 있어야만 잡히기 때문이다.
    즉 탐지력은 줄지 않고, 실제 문장이 있을 때 미끼를 지목하지 않게만 된다.
    """
    out = []
    i, n = 0, len(body)
    quote = None
    while i < n:
        ch = body[i]
        if quote:
            if ch == quote:
                quote = None
                out.append(ch)
            elif ch == "\\" and i + 1 < n:
                out.append("  " if blank_literals else body[i:i + 2])
                i += 2
                continue
            else:
                out.append(" " if blank_literals else ch)
            i += 1
            continue
        if ch in ("'", '"'):
            quote = ch
            out.append(ch)
            i += 1
            continue
        # 스캔 대상은 순수 SQL 이 아니라 **셸 명령줄**이다. `--eval`·`--query`·`--database`
        # 같은 플래그가 SQL 주석으로 오인되면 그 뒤 전체가 사라진다(실측: mongo/clickhouse
        # 판정이 통째로 죽었다). SQL 주석은 `--` 뒤에 영숫자가 오지 않는 형태로만 본다.
        # `--delete from t`(공백 없음)는 주석으로 안 보고 넘어가므로 과탐 쪽으로만 틀린다.
        if (ch == "-" and body.startswith("--", i)
                and (i + 2 >= n or not body[i + 2].isalnum())):
            j = body.find("\n", i)
            j = n if j == -1 else j
            out.append(" " * (j - i))
            i = j
            continue
        if ch == "/" and body.startswith("/*", i):
            j = body.find("*/", i + 2)
            j = n if j == -1 else j + 2
            out.append(" " * (j - i))
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def sql_scan_bodies(body):
    """판정에 쓸 텍스트를 우선순위대로.

    ① 주석 제거 + 리터럴 공백화 — 실제로 실행되는 문장만 남는다.
    ② 주석 제거 + 리터럴 유지 — `EXECUTE 'drop table x'` 같은 동적 SQL 은 리터럴
       안에만 있으므로 ① 에서 사라진다. 여기서 다시 본다.
    **주석은 어느 단계에도 들어가지 않는다.** 주석은 실행되지 않으므로 주석만 있는
    명령에 ask 를 띄우면 순수한 오탐이고, 확인은 희소해야 작동한다.
    """
    executable = sql_executable_text(body, blank_literals=True)
    with_literals = sql_executable_text(body, blank_literals=False)
    bodies = [executable]
    if with_literals != executable:
        bodies.append(with_literals)
    return bodies


def sql_target_from_body(body):
    """명령 없이 본문만 있을 때(파일 저장 경로)의 대상 설명."""
    for pattern in SQL_TABLE_RE:
        m = pattern.search(body)
        if m:
            return "테이블=%s" % m.group(1).strip(TABLE_QUOTES)
    return ""


def sql_target(simple, body):
    """승인 문구에 넣을 대상 설명. 못 뽑으면 안내 문구만 — 판정에는 영향 없다."""
    # G4: 위치인자는 **클라이언트 토큰 이후**에서만 읽는다. `kubectl exec pod -- psql ...`
    # 처럼 래퍼를 거치면 래퍼의 서브커맨드(`exec`)가 DB 이름으로 보고됐다.
    # G3/G5: 옵션 arity 는 클라이언트마다 다르다 — 그 클라이언트의 표를 쓴다.
    parts = []
    idx = next((i for i, t in enumerate(simple)
                if os.path.basename(t) in SQL_CLIENTS | MONGO_CLIENTS), None)
    args = simple[idx + 1:] if idx is not None else simple[1:]
    client = os.path.basename(simple[idx]) if idx is not None else ""
    opts = SQL_OPTS_BY_CLIENT.get(client, SQL_OPTS_COMMON)
    host = opt_value(args, SQL_HOST_OPTS)
    db = opt_value(args, SQL_DB_OPTS)
    if not db:
        # psql/mysql 은 위치인자로 DB 이름을 받는 형태를 허용한다.
        # conninfo URI(`postgres://…`)는 자격증명이 섞이므로 DB 이름으로 쓰지 않는다.
        candidates = [t for t in positionals(args, opts)
                      if "=" not in t and "://" not in t
                      and os.path.basename(t) not in SQL_CLIENTS | MONGO_CLIENTS]
        if candidates:
            db = candidates[0]
    for pattern in SQL_TABLE_RE:
        m = pattern.search(body)
        if m:
            # f-string 표현식 안에 백슬래시·같은 따옴표를 쓰면 Python 3.12 미만에서
            # SyntaxError 다(PEP 701). 훅이 로드에 실패하면 python3 가 rc!=0 로 죽고
            # PreToolUse 는 그걸 차단으로 해석해 **모든 도구 호출이 막힌다** —
            # macOS 시스템 python 은 3.9 다. 표현식을 f-string 밖으로 뺀다.
            table = m.group(1).strip(TABLE_QUOTES)
            parts.append("테이블=%s" % table)
            break
    m = MONGO_TARGET_RE.search(body)
    if m:
        parts.append(f"컬렉션={m.group(1)}")
    head = []
    if host:
        head.append(f"host={host}")
    if db:
        head.append(f"db={db}")
    desc = " · ".join(head + parts)
    return desc or "대상 미상"
COALESCE_RE = re.compile(r"\bcoalesce\s*\(", re.I)

# 값을 별도 토큰으로 동반하는 옵션 — 위치인자(대상) 추출에서 값을 건너뛰기 위한 목록.
KUBECTL_OPTS_WITH_VALUE = {
    "-n", "--namespace", "-f", "--filename", "-l", "--selector", "-o", "--output",
    "--context", "--cluster", "--kubeconfig", "--field-selector", "--grace-period",
    "--timeout", "--replicas", "--type", "-p", "--patch", "--current-replicas",
    "--resource-version", "-c", "--container",
}

# D1 회귀: 동사 앞에 오는 전역 옵션 중 **값을 별도 토큰으로 동반하는 것만** 넣는다.
# 이 목록이 없으면 `kubectl -n delete get pods`(네임스페이스 이름이 delete)를 과탐한다.
# 반대로 **불리언 플래그를 잘못 넣으면 fail-open 이 된다** — find_verb 가 바로 다음
# 토큰을 값으로 건너뛰므로 `kubectl --warnings-as-errors delete pods -A` 에서 동사
# 자체가 사라진다(A1 회귀 케이스). 값을 받는다고 확신하는 것만 등재할 것.
GLOBAL_OPTS_WITH_VALUE = {
    # kubectl
    "-n", "--namespace", "--context", "--cluster", "--kubeconfig", "--user",
    "--as", "--as-group", "--as-uid", "--request-timeout", "--certificate-authority",
    "--client-certificate", "--client-key", "--token", "--cache-dir",
    "--tls-server-name", "-s", "--server", "-v", "--v", "--log-flush-frequency",
    "--profile", "--profile-output",
    # helm
    "--kube-context", "--kube-apiserver", "--kube-as-user", "--kube-as-group",
    "--kube-ca-file", "--kube-token", "--registry-config", "--repository-config",
    "--repository-cache", "--burst-limit", "--qps",
    # argocd
    "--auth-token", "--config", "--controller-name", "--grpc-web-root-path",
    "--server-crt", "--client-crt", "--client-crt-key", "--http-retry-max",
    "--redis-haproxy-name", "--redis-name", "--repo-server-name",
}


def opt_value(args, names):
    """`--name value` / `--name=value` 양쪽 형태에서 값 추출."""
    for i, tok in enumerate(args):
        for name in names:
            if tok == name and i + 1 < len(args):
                return args[i + 1]
            if tok.startswith(name + "="):
                return tok.split("=", 1)[1]
    return None


def positionals(args, opts_with_value):
    out = []
    skip = False
    for tok in args:
        if skip:
            skip = False
            continue
        if tok in opts_with_value:
            skip = True
            continue
        if tok.startswith("-"):
            continue
        out.append(tok)
    return out


HEADLESS_NOTE = (
    "사람이 없는 자율 실행에서는 이 확인이 거부로 처리된다 — 재시도하지 말고 사용자에게 보고하라."
)
FALSEY = ("false", "0", "no", "none", "")


def has_flag(args, names):
    """A3(H-DST-6): `--flag=false` 를 '설정됨'으로 읽으면 거짓 하드차단이 난다.
    값이 붙은 형태는 값을 실제로 해석한다."""
    for tok in args:
        for n in names:
            if tok == n:
                return True
            if tok.startswith(n + "="):
                return tok.split("=", 1)[1].strip().lower() not in FALSEY
    return False


def is_dry_run(args):
    for tok in args:
        if tok == "--dry-run":
            return True
        if tok.startswith("--dry-run="):
            return tok.split("=", 1)[1].strip() not in ("none", "false", "")
    return False


def command_name(simple):
    """단순 명령에서 선행 env 할당을 건너뛴 실행 파일 이름."""
    i = 0
    while i < len(simple) and "=" in simple[i] and not simple[i].startswith("-"):
        if simple[i].split("=", 1)[0].isidentifier():
            i += 1
        else:
            break
    if i >= len(simple):
        return None, []
    return os.path.basename(simple[i]), simple[i + 1:]


def find_verb(args, verbs, opts_with_value=GLOBAL_OPTS_WITH_VALUE):
    """**알려진 동사 집합**에서 첫 동사와 그 이후 토큰을 찾는다. 없으면 ("", []).

    A1(H-DST-2): 이전 구현은 "옵션을 건너뛴 첫 위치인자"였고, 그러려면 값을 동반하는
    전역 옵션을 **전부 열거**해야 맞는다. CLI 는 플래그를 계속 추가하므로 그 목록은
    반드시 뒤처지고, 뒤처지는 순간 미지 플래그의 값이 동사로 오인돼 판정이 통째로
    사라진다(`kubectl --username admin delete pods -A` 무음 통과 — 하드차단까지 우회).

    동사 쪽을 찾으면 그 실패 모드가 사라진다. 남는 어긋남은 "미지 플래그의 값이
    우연히 동사 이름과 같은 경우"뿐이고, 그때 결과는 ask(과탐)이지 무음이 아니다 —
    fail-open 이 fail-safe 로 바뀐다. 등재된 값 동반 옵션은 계속 건너뛰므로
    `kubectl -n delete get pods`(네임스페이스 이름이 delete)는 과탐하지 않는다.
    """
    skip = False
    for i, tok in enumerate(args):
        if skip:
            skip = False
            continue
        if tok in opts_with_value:
            skip = True
            continue
        if tok in verbs:
            return tok, args[i + 1:]
    return "", []


def command_positions(simple):
    """세그먼트 안에서 **명령으로 실행될 수 있는 토큰**만. heredoc 본문·인자·리다이렉트
    대상은 제외한다. effective_commands 가 벗겨낸 각 후보의 argv[0] 이 그 집합이다."""
    out = []
    for cand in effective_commands(simple):
        name, _ = command_name(cand)
        if name:
            out.append(name)
    # `kubectl exec pod -- psql -c ...` 처럼 `--` 뒤 구간도 effective_commands 가 후보로 준다.
    return out


def env_kubeconfig(simple):
    """단순 명령의 `KUBECONFIG=...` 인라인 할당 값. `env KUBECONFIG=... cmd` 도 같은
    토큰으로 들어오므로 한 번에 잡힌다(할당 토큰은 effective_commands 가 벗겨낸다)."""
    for tok in simple:
        if tok.startswith("KUBECONFIG="):
            return tok.split("=", 1)[1]
    return None


def kube_scope(args, kubeconfig=None):
    """(context, namespace) — 명령 인자 우선, 없으면 해당 kubeconfig의 current-context."""
    context = (opt_value(args, ["--context"])
               or kube_context(opt_value(args, ["--kubeconfig"]) or kubeconfig)
               or "?")
    if has_flag(args, ["-A", "--all-namespaces"]):
        namespace = "전체 네임스페이스"
    else:
        namespace = opt_value(args, ["-n", "--namespace"]) or "(기본 네임스페이스)"
    return context, namespace


def analyze_kubectl(args, kubeconfig=None):
    """(사유, 대상설명, 하드차단여부) 또는 None."""
    if is_dry_run(args):
        return None
    sub, rest = find_verb(args, KUBECTL_VERBS)
    if not sub:
        return None

    if sub == "rollout":
        action, action_rest = find_verb(rest, KUBECTL_ROLLOUT_DESTRUCTIVE)
        label = KUBECTL_ROLLOUT_DESTRUCTIVE.get(action)
        if not label:
            return None
        targets = positionals(action_rest, KUBECTL_OPTS_WITH_VALUE)
    else:
        label = KUBECTL_DESTRUCTIVE.get(sub)
        if not label:
            return None
        targets = positionals(rest, KUBECTL_OPTS_WITH_VALUE)

    context, namespace = kube_scope(args, kubeconfig)
    target = " ".join(targets) if targets else (
        opt_value(args, ["-f", "--filename"]) or opt_value(args, ["-l", "--selector"]) or "?"
    )
    if has_flag(args, ["--all"]) and "전체" not in target:
        target += " (--all)"

    hard = sub == "delete" and has_flag(args, ["-A", "--all-namespaces"])
    desc = f"context={context} · namespace={namespace} · 대상={target}"
    return f"kubectl {label}", desc, hard


def analyze_argocd(args):
    if is_dry_run(args):
        return None
    sub, rest = find_verb(args, {"app"})
    if not sub:
        return None
    action, action_rest = find_verb(rest, ARGOCD_APP_VERBS)
    label = ARGOCD_APP_DESTRUCTIVE.get(action)
    if not label and action == "sync" and has_flag(rest, ["--prune"]):
        label = "앱 동기화(--prune — 미선언 리소스 삭제)"
    if not label:
        return None
    apps = positionals(action_rest, {"--server", "--grpc-web-root-path", "--revision", "--to-revision"})
    server = opt_value(rest, ["--server"]) or "(기본 서버)"
    target = " ".join(apps) if apps else "?"
    return f"argocd {label}", f"server={server} · app={target}", False


def analyze_helm(args, kubeconfig=None):
    if is_dry_run(args):
        return None
    sub, rest = find_verb(args, HELM_DESTRUCTIVE)
    label = HELM_DESTRUCTIVE.get(sub)
    if not label:
        return None
    releases = positionals(rest, {"-n", "--namespace", "--kube-context", "--timeout"})
    context = (opt_value(args, ["--kube-context"])
               or kube_context(opt_value(args, ["--kubeconfig"]) or kubeconfig)
               or "?")
    namespace = opt_value(args, ["-n", "--namespace"]) or "(기본 네임스페이스)"
    target = " ".join(releases) if releases else "?"
    return f"helm {label}", f"context={context} · namespace={namespace} · release={target}", False


def analyze_sql(command, tokens):
    """SQL 클라이언트가 포함된 **제어 구간 안에서만** 파괴적 SQL을 찾는다.

    토큰 전체를 본다 — `kubectl exec ... -- psql -c 'delete from x'` 형태에서도 잡아야 한다.

    D3: 명령 문자열 전체를 대상으로 검색하면 `psql -c "select ..." && truncate -s 0 log`
    처럼 뒤따르는 무관한 명령(coreutils truncate)까지 SQL로 오인한다. 오탐 ask는
    사용자를 눈감고 승인하게 만들어 진짜 위험한 ask까지 통과시킨다.

    FN-1(감사 발견): 구간 분리에 split_simple_commands 를 쓰면 리다이렉트에서도 잘려
    `psql -h prod << SQL … delete from … SQL` 과 `mysql db < dump.sql` 의 본문이 클라이언트와
    분리돼 전부 무음 통과했다. 에이전트가 실제로 SQL을 넣는 방식이 바로 이것이다.
    → 구간 분리는 제어 연산자로만(split_control_commands), 그리고 heredoc(`<<`)이 있으면
      본문이 `;` 로 다시 잘리므로 그 명령에 한해 전체 문자열을 검사한다.
    """
    for simple in split_control_commands(tokens):
        # 클라이언트 판정은 **명령 위치**에서만 한다. heredoc 본문은 같은 세그먼트로
        # 토큰화되므로, 본문이 psql 을 단어로 언급하기만 해도 SQL 호출로 오인된다 —
        # `cat <<EOF > runbook.md` 안의 산문이 파괴적 ask 를 띄웠다(실측).
        clients = {os.path.basename(t) for t in command_positions(simple)}
        # 스캔 문자열에서만 홀로 선 `--` 를 뺀다. 셸의 인자 구분자인데 조인하면 SQL 라인
        # 주석과 구별되지 않아 `kubectl exec pod -- psql -c "truncate t"` 의 뒤 절반이
        # 통째로 주석 처리됐다(실측). 토큰 자체는 남겨야 effective_commands 가 `--` 뒤
        # 구간을 명령 후보로 잡는다 — 그래서 여기서만 뺀다.
        segment = " ".join(t for t in simple if t != "--")

        # A2(NEW-HEREDOC-FP): heredoc 본문은 `;` 로 다시 잘리므로 그 구간만은 통째로
        # 검사해야 한다. 다만 **명령 문자열 전체**를 스캔하면 SQL 클라이언트와 무관한
        # heredoc(`cat <<EOF ... truncate ...`)까지 삼켜 읽기 전용 명령을 파괴적으로
        # 오판한다 — 검사 범위를 클라이언트가 있는 그 구간으로 한정한다.
        if clients & SQL_CLIENTS:
            body = clip(command if "<<" in simple else segment)
            hint = ("heredoc 본문 — " if "<<" in simple else "") + \
                "대상 DB/테이블을 읽기 전용 조회로 먼저 확인"
            for scan in sql_scan_bodies(body):
                for pattern, label in SQL_DESTRUCTIVE:
                    if pattern.search(scan):
                        return (f"SQL {label}",
                                f"{sql_target(simple, scan)} — {hint}", False)

        # G1: UPSERT 도 **같은 세그먼트 안에서** 판정한다. 이전 구현은 host/db 를 첫
        # SQL 세그먼트에서 읽고 ON CONFLICT 는 명령 전체에서 찾아, 체인된 두 번째
        # 명령의 upsert 에 첫 번째 명령의 db 를 붙였다 — 승인 문구가 확신에 차서
        # 틀린 DB 를 지목한다(`psql -d staging …&& psql -d prod …ON CONFLICT` → db=staging).
        if clients & SQL_CLIENTS:
            for scan in sql_scan_bodies(body):
                v = analyze_upsert(scan, sql_target(simple, scan))
                if v:
                    return v

        # B1: Mongo 셸은 SQL 을 내지 않으므로 별도 패턴으로 판정한다.
        if clients & MONGO_CLIENTS:
            body = clip(command if "<<" in simple else segment)
            for scan in sql_scan_bodies(body):
                for pattern, label in MONGO_DESTRUCTIVE:
                    if pattern.search(scan):
                        return (f"Mongo {label}",
                                f"{sql_target(simple, scan)} — "
                                "대상 DB/컬렉션을 읽기 전용 조회로 먼저 확인", False)
    return None


def analyze_upsert(text, target=None):
    """COALESCE 검사를 **해당 DO UPDATE SET 절 안으로 한정**한다.

    D2: 텍스트 전체에서 COALESCE를 찾으면 파일 앞쪽의 무관한 `SELECT COALESCE(a,b)`
    한 줄이 뒤따르는 위험한 upsert의 ask를 통째로 죽인다. 마이그레이션 파일·리포지토리
    코드처럼 한 파일에 여러 쿼리가 있는 것이 정상이므로 이 오억제가 기본 동작이 된다.
    """
    for m in UPSERT_RE.finditer(clip(text)):
        end = text.find(";", m.end())
        clause = text[m.end():end if end != -1 else len(text)]
        if not COALESCE_RE.search(clause):
            prefix = f"{target} — " if target else ""
            return (
                "COALESCE 없는 UPSERT",
                prefix + "DO UPDATE SET이 기존 컬럼을 덮어쓴다 — 이번 INSERT에 없는 "
                "컬럼이 NULL로 밀리지 않는지 확인 (session_file_id 소실 사고 이력)",
                False,
            )
    return None


def ask(reason, detail):
    # E1(실측): 사람이 없는 실행에서 `ask` 는 승인 요청이 아니라 **거부**가 된다
    # (permission_denials 에 기록되고 도구 호출이 차단된다). 그 상태에서 에이전트가
    # 문구를 "명령이 에러를 냈다"로 오독해 엉뚱한 복구를 시도하는 것을 관측했다.
    # 정책 차단임을 문구 안에 못박아 재시도가 아니라 보고로 가게 한다.
    payload = {
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "ask",
            "permissionDecisionReason": (
                f"[guardrails] {reason} — {detail}\n"
                f"{HEADLESS_NOTE}"
            ),
        }
    }
    print(json.dumps(payload, ensure_ascii=False))
    sys.exit(0)


def block(reason, detail):
    sys.stderr.write(
        f"[guardrails] {reason} — 차단.\n{detail}\n"
        f"대상을 명시적으로 좁혀서 다시 실행하거나 사용자에게 직접 실행을 요청하세요.\n"
    )
    sys.exit(2)


# A4(H-DST-1 잔여): shlex 는 bash 가 받아들이는 ANSI-C 인용($'it\'s')에서 실패한다.
# 실패를 무조건 fail-open 으로 두면 실제 명령이 하드차단 동사를 싣고 통과한다.
# 파싱 불가 상태에서 판정할 수 있는 것은 단 하나 — 명령 위치의 `kubectl ... delete ...`
# 에 전체 네임스페이스 플래그가 붙은 형태다. 인용부 안의 문장이 오판되지 않도록
# 명령 시작 위치(문자열 처음 또는 제어 연산자 직후)로 한정한다.
HARD_FALLBACK_RE = re.compile(
    r"(?:\A|[;&|\n])\s*(?:[A-Za-z_]\w*=\S*\s+)*(?:sudo\s+|env\s+\S+\s+)*"
    r"(?:\S*/)?kubectl\b[^;&|\n]*\bdelete\b[^;&|\n]*"
    r"(?:\s-A(?![\w-])|\s--all-namespaces(?:=(?!false|0|no|none)\S*)?(?![\w-]))")


def check_bash(command):
    tokens = tokenize(command)
    if tokens is None:
        if HARD_FALLBACK_RE.search(command):
            block("kubectl 리소스 삭제(전체 네임스페이스)",
                  "명령을 토큰화할 수 없어(따옴표 불균형) 대상을 특정하지 못했다 — "
                  "인용을 정리해 다시 실행하거나 사용자에게 직접 실행을 요청하세요.")
        sys.exit(0)

    # B2(H-DST-5): UPSERT 검사는 Bash 경로에서 SQL 클라이언트 게이트가 없어
    # 읽기 전용 grep 과 커밋 메시지가 승인 프롬프트를 띄웠다. analyze_sql 은
    # 이미 게이트돼 있다 — 같은 기준을 적용한다(파일 저장 경로는 내용 자체가
    # SQL 이므로 게이트하지 않는다).
    # B2(H-DST-5)·G1: SQL·UPSERT 판정은 전부 analyze_sql 안에서 세그먼트 단위로 한다.
    # 클라이언트 게이트가 거기 있으므로 읽기 전용 grep·커밋 메시지는 걸리지 않고,
    # 대상 문구와 판정 근거가 같은 세그먼트에서 나온다.
    verdicts = []
    v = analyze_sql(command, tokens)
    if v:
        verdicts.append(v)

    # 단순 명령마다 래퍼·셸 키워드·`sh -c`·`--` 를 벗겨 실제 동사 후보를 전부 검사한다.
    for simple in split_simple_commands(tokens):
        kubeconfig = env_kubeconfig(simple)
        for candidate in effective_commands(simple):
            name, args = command_name(candidate)
            if name == "kubectl":
                v = analyze_kubectl(args, kubeconfig)
            elif name == "argocd":
                v = analyze_argocd(args)
            elif name == "helm":
                v = analyze_helm(args, kubeconfig)
            else:
                continue
            if v:
                verdicts.append(v)

    if not verdicts:
        sys.exit(0)

    # H-DST-4: 하드 차단이 ask보다 우선한다. 먼저 매치된 soft 판정이 뒤의 hard 판정을
    # 가리면 `... && kubectl delete pods -A` 가 1클릭 승인으로 강등된다.
    for reason, detail, hard in verdicts:
        if hard:
            block(reason, detail)
    reason, detail, _ = verdicts[0]
    ask(reason, detail)


def check_file_write(tool_name, tool_input):
    if tool_name == "Write":
        texts = [as_text(tool_input.get("content"))]
    elif tool_name == "Edit":
        texts = [as_text(tool_input.get("new_string"))]
    elif tool_name == "MultiEdit":
        texts = [as_text(e.get("new_string")) for e in as_dicts(tool_input.get("edits"))]
    else:
        return

    for text in texts:
        # DP-7: 파일 경로도 본문에서 테이블을 뽑는다 — README 가 "대상을 문구에 박는다"고
        # 선언하는데 이 경로만 파일명만 적으면 그 선언이 절반만 참이 된다.
        verdict = analyze_upsert(clip(text), sql_target_from_body(clip(text)))
        if verdict:
            reason, detail, _ = verdict
            ask(reason, f"{detail} — {tool_input.get('file_path', '?')}")


def main():
    if os.environ.get("GUARDRAILS_DESTRUCTIVE_OFF", "").strip() == "1":
        sys.exit(0)

    data = read_event()
    tool_name = as_text(data.get("tool_name"))
    payload = tool_input(data)

    if tool_name == "Bash":
        check_bash(as_text(payload.get("command")))
    else:
        check_file_write(tool_name, payload)

    sys.exit(0)


if __name__ == "__main__":
    main()
