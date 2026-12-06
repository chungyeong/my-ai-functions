#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# check-invariants.sh — 이 레포에 대해 항상 참이어야 하는 사실들의 기계 검사
#
# 왜 있나: 이미 문서에 적혀 있던 규칙 5개를 사람이 한 번에 놓쳤다.
#   1) 버전을 3곳 동시에 bump  → `버전 스탬프`
#   2) run-tests.sh 헤더의 케이스 수 → `테스트 케이스 수`
#   3) PARITY 대응표에 신규 스킬 행 누락 → `PARITY 대응표`
#   4) codex install.sh 검증이 스킬 1개만 확인 → `codex 설치·검증 커버리지`
#      (install.sh 본문을 실제로 읽어 설치 구간·검증 구간을 각각 대조한다)
#   5) 코드 경로가 문서에 없음 → `파괴적 동사 표 ↔ docstring·README`
# 전부 나중에 리뷰어가 **손으로** 기계 대조해서 잡았다. 이 스크립트는 그 손 작업을
# 명령으로 옮긴 것이다 — 매번 돌고, 비용은 0이다.
#
# 규칙 (새 불변식은 산문이 아니라 여기에 추가한다):
#   1. 레포에서 파생된 두 값을 비교한다. 기대값을 하드코딩하지 않는다
#      (`test "$n" = 128` 금지 — 실제 개수를 세서 파일이 주장하는 수와 비교한다).
#   2. 실패할 수 있어야 한다. 현실적인 편집으로 빨개지지 않으면 지운다.
#   3. 네트워크·특정 머신·설치된 플러그인·~/.claude*·전역 git 설정에 의존하지 않는다.
#      워킹트리만 본다.
#   4. 빠르다. 파일당 프로세스를 띄우지 않는다. 테스트 스위트를 실행하지 않는다(18초).
#   5. PARITY.md 가 "의도된 타깃 간 차이"로 선언한 차이는 드리프트로 보고하지 않는다 —
#      선언을 런타임에 읽어서 존중한다.
#   6. bash + coreutils + python3 만 쓴다.
#   7. 정상적인 문서 작성(예시 경로·설명 문장·중첩 목록)이 빨개지면 그 체크가 틀린 것이다.
#      오탐은 체크를 무시하게 만들고, 무시된 체크는 없는 체크다.
#
# 사용: bash tests/check-invariants.sh          (레포 루트는 스크립트 위치에서 유도)
#       REPO_ROOT=/path/to/copy bash check-invariants.sh   (테스트용 오버라이드)
# ─────────────────────────────────────────────────────────────────────────────
set -u
export PYTHONUTF8=1

ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
if [ ! -d "$ROOT/.claude-plugin" ]; then
  echo "오류: 레포 루트를 못 찾았습니다 (ROOT=$ROOT). REPO_ROOT 로 지정하세요." >&2
  exit 2
fi
cd "$ROOT" || exit 2

PASS=0; FAIL=0
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT

# 체커는 TSV 레코드를 뱉는다:
#   ok<TAB>이름
#   FAIL<TAB>이름<TAB>무엇이 틀렸는지
#   +<TAB>추가 상세          (직전 FAIL 의 부연)
tally() {
  local kind name detail
  while IFS=$'\t' read -r kind name detail; do
    case "$kind" in
      ok)   PASS=$((PASS+1)); echo "  ok: $name" ;;
      FAIL) FAIL=$((FAIL+1)); echo "  FAIL: $name ($detail)" ;;
      +)    echo "        $name" ;;
      *)    [ -n "${kind:-}" ] && echo "        $kind${name:+ $name}" ;;
    esac
  done
}

# emit <그룹라벨>  — stdin 의 python 소스를 실행하고 레코드를 집계한다.
# rc!=0 이면 무조건 FAIL 을 센다. "이미 레코드를 하나 찍었으면 봐준다"로 하면
# 루프 도중 죽은 체커가 통과로 읽힌다 (PASS 는 늘고 FAIL 은 안 늘어난다).
emit() {
  local rc
  python3 - >"$TMP" 2>&1; rc=$?
  if [ "$rc" -ne 0 ]; then
    FAIL=$((FAIL+1)); echo "  FAIL: $1 (체커 자체가 죽음 — rc=$rc)"
  fi
  tally <"$TMP"
}

# 셸에서 직접 판정하는 체크용
mark() { # ok|FAIL, 이름, 상세
  if [ "$1" = ok ]; then PASS=$((PASS+1)); echo "  ok: $2"
  else FAIL=$((FAIL+1)); echo "  FAIL: $2 ($3)"; fi
}


echo "== 버전·릴리즈 정합 =="

emit "버전 스탬프" <<'PY'
import json, os, re
def out(k, n, d=""): print("%s\t%s\t%s" % (k, n, d))
plugins = sorted(d for d in os.listdir(".")
                 if os.path.isfile(os.path.join(d, ".claude-plugin", "plugin.json")))
if not plugins:
    out("FAIL", "버전 스탬프", "plugin.json 을 가진 플러그인 디렉토리가 하나도 없다")
for p in plugins:
    name = "%s 버전 스탬프 (plugin.json ↔ 관리블록 마커·헌법 헤더)" % p
    want = json.load(open(os.path.join(p, ".claude-plugin", "plugin.json"), encoding="utf-8"))["version"]
    stamps = {}
    # 스탬프 위치는 "그 파일이 있으면 반드시 찍혀 있어야 한다". 파일이 없다고 플러그인
    # 전체를 건너뛰면 (예전 버그) 파일 하나 지우는 것으로 이 체크를 끌 수 있었다.
    ag = os.path.join(p, "codex", "AGENTS.md")
    if os.path.isfile(ag):
        txt = open(ag, encoding="utf-8").read()
        m = re.search(r"^<!-- BEGIN .*? v(\d+\.\d+\.\d+) -->", txt, re.M)
        stamps["%s BEGIN 마커" % ag] = m.group(1) if m else None
        m = re.search(r"^# .*? v(\d+\.\d+\.\d+)", txt, re.M)
        stamps["%s H1 헤더" % ag] = m.group(1) if m else None
    con = os.path.join(p, "hooks", "constitution.md")
    if os.path.isfile(con):
        m = re.search(r"^# .*? v(\d+\.\d+\.\d+)", open(con, encoding="utf-8").read(), re.M)
        stamps["%s 헤더" % con] = m.group(1) if m else None
    if not stamps:
        # 스탬프를 실을 파일 자체가 없는 플러그인. 조용히 사라지지 않도록 명시적으로 기록한다.
        # (그 파일이 있어야 하는지는 `codex 설치·검증 커버리지` 가 설치 스크립트로 판정한다)
        out("ok", "%s 버전 %s — 스탬프 대상 파일 없음(plugin.json 단독)" % (p, want))
        continue
    bad = [(k, v) for k, v in sorted(stamps.items()) if v != want]
    if bad:
        out("FAIL", name, "plugin.json=%s 인데 %s=%s" % (want, bad[0][0], bad[0][1]))
        for k, v in bad[1:]:
            out("+", "%s=%s (plugin.json=%s)" % (k, v, want))
    else:
        out("ok", "%s 버전 스탬프 %s — %d곳 일치" % (p, want, len(stamps) + 1))
PY

emit "CHANGELOG" <<'PY'
import json, os, re
def sv(s): return tuple(int(x) for x in s.split("."))
bad, n = [], 0
for d in sorted(os.listdir(".")):
    pj = os.path.join(d, ".claude-plugin", "plugin.json")
    cl = os.path.join(d, "CHANGELOG.md")
    if not os.path.isfile(pj):
        continue
    if not os.path.isfile(cl):
        bad.append("%s 는 plugin.json 이 있는데 CHANGELOG.md 가 없다" % d); continue
    n += 1
    pv = json.load(open(pj, encoding="utf-8"))["version"]
    rel = re.findall(r"^## \[(\d+\.\d+\.\d+)\]", open(cl, encoding="utf-8").read(), re.M)
    for v in sorted({v for v in rel if rel.count(v) > 1}):
        bad.append("%s: [%s] 섹션이 %d번 중복" % (cl, v, rel.count(v)))
    for a, b in zip(rel, rel[1:]):
        if sv(a) <= sv(b):
            bad.append("%s: 최신순이 아니다 ([%s] 가 [%s] 위에 있다)" % (cl, a, b))
    if rel and sv(rel[0]) > sv(pv):
        bad.append("%s: 최신 릴리즈 [%s] 가 %s 의 version %s 를 앞선다" % (cl, rel[0], pj, pv))
if bad:
    print("FAIL\tCHANGELOG 는 plugin.json 을 앞서지 않는다 (유일·최신순)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tCHANGELOG %d개 — 헤딩 유일·최신순, plugin.json 을 앞서는 것 없음" % n)
PY

emit "codex 설치 스크립트 마커" <<'PY'
import os, re
bad, pairs = [], 0
for d in sorted(os.listdir(".")):
    cx = os.path.join(d, "codex")
    ag = os.path.join(cx, "AGENTS.md")
    if not os.path.isfile(ag):
        continue
    lines = open(ag, encoding="utf-8").read().splitlines()
    begin = next((l for l in lines if l.startswith("<!-- BEGIN ")), None)
    end = next((l for l in lines if l.startswith("<!-- END ")), None)
    if not begin or not end:
        bad.append("%s: managed block BEGIN/END 마커가 없다" % ag); continue
    for fn in sorted(os.listdir(cx)):
        if not fn.endswith((".sh", ".ps1")):
            continue
        path = os.path.join(cx, fn)
        src = open(path, encoding="utf-8").read()
        for lit in sorted(set(re.findall(r"'(<!-- BEGIN [^']*)'", src))):
            pairs += 1
            if not begin.startswith(lit):
                bad.append("%s: BEGIN 리터럴 %r 가 %s 의 %r 의 접두사가 아니다" % (path, lit, ag, begin))
        for lit in sorted(set(re.findall(r"'(<!-- END [^']*)'", src))):
            pairs += 1
            if lit != end:
                bad.append("%s: END 리터럴 %r != %s 의 %r" % (path, lit, ag, end))
if pairs == 0:
    bad.append("codex 설치 스크립트에서 managed block 마커 리터럴을 하나도 못 찾았다")
if bad:
    print("FAIL\tcodex 설치 스크립트의 마커 리터럴 == AGENTS.md 마커\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tcodex 설치 스크립트의 마커 리터럴 %d개 — AGENTS.md 관리블록과 일치" % pairs)
PY

emit "marketplace" <<'PY'
import json, os
mp = json.load(open(".claude-plugin/marketplace.json", encoding="utf-8"))
bad, listed = [], {}
for e in mp.get("plugins", []):
    name, src = e.get("name"), e.get("source", "")
    p = os.path.normpath(src)
    listed[name] = p
    pj = os.path.join(p, ".claude-plugin", "plugin.json")
    if not os.path.isfile(pj):
        bad.append('marketplace 항목 "%s": source %s 에 .claude-plugin/plugin.json 이 없다' % (name, src)); continue
    real = json.load(open(pj, encoding="utf-8")).get("name")
    if real != name:
        bad.append('name 불일치: marketplace "%s" vs %s 의 "%s"' % (name, pj, real))
    if os.path.basename(p) != name:
        bad.append('디렉토리/name 불일치: source %s 인데 plugin name 은 "%s"' % (src, name))
found = {d for d in os.listdir(".") if os.path.isfile(os.path.join(d, ".claude-plugin", "plugin.json"))}
for d in sorted(found - set(listed)):
    bad.append("플러그인 디렉토리 %s/ 가 .claude-plugin/marketplace.json 에 없다" % d)
if bad:
    print("FAIL\tmarketplace.json == 실제 플러그인 디렉토리\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tmarketplace.json 이 플러그인 디렉토리 %d개와 정확히 일대일: %s"
          % (len(found), ", ".join(sorted(found))))
PY

emit "플러그인 로스터" <<'PY'
import json, re
want = {e["name"] for e in json.load(open(".claude-plugin/marketplace.json", encoding="utf-8"))["plugins"]}
import glob, os
R = open("README.md", encoding="utf-8").read()
S = open("install-all.sh", encoding="utf-8").read()
# Codex 포트가 의도적으로 없는 플러그인의 명시 선언. 디스크에서 유도하지 않는다 —
# 디스크에서 유도하면 기존 codex 포트를 지운 것과 "원래 Claude 전용"이 구별되지 않는다.
CLAUDE_ONLY = {"study-pack"}
disk_cx = {p.split("/")[0] for p in glob.glob("*/codex/install.sh")}
cx = want - CLAUDE_ONLY   # Codex 쪽 재기술의 기준
sources = []   # (라벨, 실제 집합, 기준 집합, 기준 이름)
sources.append(("README.md 의 /plugin install 블록",
                set(re.findall(r"/plugin install ([A-Za-z0-9_-]+)@my-ai-functions", R)), want, "marketplace"))
sources.append(("README.md 의 codex install.sh 블록",
                set(re.findall(r"bash ([A-Za-z0-9._-]+)/codex/install\.sh", R)), cx, "marketplace - CLAUDE_ONLY"))
loops = re.findall(r"for plugin in ([A-Za-z0-9_ -]+?)\s*;\s*do", S)
if not loops:
    sources.append(("install-all.sh 의 `for plugin in ...; do` 루프", None, cx, "marketplace - CLAUDE_ONLY"))
for L in loops:
    sources.append(("install-all.sh 의 `for plugin in ...; do` 루프", set(L.split()), cx, "marketplace - CLAUDE_ONLY"))
braces = re.findall(r"/plugin install \{([A-Za-z0-9_,-]+)\}@my-ai-functions", S)
if not braces:
    sources.append(("install-all.sh 마무리 안내의 `/plugin install {..}`", None, want, "marketplace"))
for b in braces:
    sources.append(("install-all.sh 마무리 안내의 `/plugin install {..}`", set(b.split(",")), want, "marketplace"))
bad = []
if CLAUDE_ONLY - want:
    bad.append("CLAUDE_ONLY 가 marketplace 에 없는 플러그인을 선언: %s" % sorted(CLAUDE_ONLY - want))
for d in sorted(CLAUDE_ONLY & want):
    if os.path.isdir(os.path.join(d, "codex")):
        bad.append("CLAUDE_ONLY 플러그인 %s 에 codex/ 디렉토리가 있다" % d)
if not cx:
    bad.append("Codex 포트 대상 플러그인이 하나도 없다")
if disk_cx != cx:
    bad.append("디스크 */codex/install.sh = %s, marketplace - CLAUDE_ONLY = %s (빠짐: %s / 잉여: %s)"
               % (sorted(disk_cx), sorted(cx), sorted(cx - disk_cx) or "-", sorted(disk_cx - cx) or "-"))
for label, got, ref, refname in sources:
    if got is None:
        bad.append("%s — 목록 자체를 못 찾았다" % label); continue
    if got != ref:
        bad.append("%s = %s, %s = %s (빠짐: %s / 잉여: %s)"
                   % (label, sorted(got), refname, sorted(ref),
                      sorted(ref - got) or "-", sorted(got - ref) or "-"))
claims = re.findall(r"(\d+)\s*개\s*플러그인(의)?\s*([Cc]odex)?", S)
if not claims:
    bad.append("install-all.sh 에 `N개 플러그인` 주장이 없다")
for n, _, codex in claims:
    ref, refname = (cx, "marketplace - CLAUDE_ONLY") if codex else (want, "marketplace")
    if int(n) != len(ref):
        bad.append("install-all.sh 가 `%s개 플러그인%s` 이라 주장하는데 %s 는 %d개"
                   % (n, " … Codex" if codex else "", refname, len(ref)))
if bad:
    print("FAIL\t플러그인 로스터 재기술 == marketplace.json / marketplace - CLAUDE_ONLY\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t플러그인 로스터 재기술 %d곳 일치 — marketplace %d개(%s), codex 포트 %d개(%s)"
          % (len(sources) + len(claims), len(want), ", ".join(sorted(want)), len(cx), ", ".join(sorted(cx))))
PY


echo "== Codex 듀얼 타깃 패리티 (PARITY.md) =="

emit "공통 dev-pipeline 배포" <<'PYSHARED'
import os
import runpy
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

def normalized(path):
    return path.read_text(encoding="utf-8").encode("utf-8")


root = Path("dev-pipeline")
policy = normalized(root / "hooks/constitution.md")
codex_policy = normalized(root / "codex/AGENTS.md").splitlines(keepends=True)
skill = normalized(root / "skills/dev-pipeline/SKILL.md")
errors = []
if b"".join(codex_policy[1:-1]) != policy:
    errors.append("Codex 정책 본문")
if normalized(root / "codex/skills/dev-pipeline/SKILL.md") != skill:
    errors.append("Codex H 스킬")

with TemporaryDirectory() as temp:
    config = Path(temp) / "antigravity"
    cmd = [sys.executable, str(root / "antigravity/install.py"), "--config-dir", str(config)]
    rule = config / "rules/dev-pipeline.md"
    installed_skill = config / "skills/dev-pipeline/SKILL.md"
    header = b"---\n# Managed by my-ai-functions/dev-pipeline\ntrigger: always_on\n---\n\n"
    for _ in range(2):
        result = subprocess.run(cmd, capture_output=True, text=True)
        if result.returncode:
            errors.append("Antigravity 설치: " + result.stderr.strip())
            break
        if not rule.is_file() or rule.read_bytes() != header + policy:
            errors.append("Antigravity 상시 규칙")
        if not installed_skill.is_file() or installed_skill.read_bytes() != skill:
            errors.append("Antigravity H 스킬")

    rule.unlink(missing_ok=True)
    installed_skill.parent.mkdir(parents=True, exist_ok=True)
    installed_skill.write_bytes(b"# User skill\n")
    result = subprocess.run(cmd, capture_output=True)
    if result.returncode == 0 or rule.exists() or installed_skill.read_bytes() != b"# User skill\n":
        errors.append("Antigravity 사용자 스킬 보존·정책 미활성화")

    install = runpy.run_path(str(root / "antigravity/install.py"))["install"]
    rollback = Path(temp) / "rollback"
    skill_path = rollback / "skills/dev-pipeline/SKILL.md"
    rule_path = rollback / "rules/dev-pipeline.md"
    replace = Path.replace

    def fail_rule(source, target):
        if target == rule_path:
            raise PermissionError("fixture: rule replacement denied")
        return replace(source, target)

    for previous in (None, skill + b"\nPrevious version\n"):
        if previous is not None:
            skill_path.parent.mkdir(parents=True, exist_ok=True)
            skill_path.write_bytes(previous)
        try:
            with patch.object(Path, "replace", fail_rule):
                install(rollback)
        except PermissionError:
            actual = skill_path.read_bytes() if skill_path.is_file() else None
            if actual != previous or rule_path.exists():
                errors.append("Antigravity 정책 교체 실패 후 스킬 복구")
        else:
            errors.append("Antigravity 정책 교체 실패를 보고하지 않음")

    temp = Path(temp)
    agents = temp / "AGENTS.md"
    agents.write_bytes(
        b"# User settings\n\n<!-- BEGIN DEV-PIPELINE GLOBAL POLICY -->\n"
        b"obsolete\n<!-- END DEV-PIPELINE GLOBAL POLICY -->\n\n" + b"".join(codex_policy)
    )
    stub = temp / "codex"
    stub.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    stub.chmod(0o755)
    env = dict(os.environ, PATH=str(temp) + os.pathsep + os.environ["PATH"],
               CODEX_AGENTS_FILE=str(agents), CODEX_SKILLS_DIR=str(temp / "skills"),
               CODEX_PROMPTS_DIR=str(temp / "prompts"))
    cmd = ["bash", str(root / "codex/install.sh")]
    expected = b"# User settings\n\n" + b"".join(codex_policy)
    for _ in range(2):
        result = subprocess.run(cmd, env=env, capture_output=True)
        if result.returncode or normalized(agents) != expected:
            errors.append("Codex 기존 정책 교체·재설치")
            break
    damaged = b"<!-- BEGIN DEV-PIPELINE GLOBAL POLICY -->\n<!-- END dev-pipeline constitution -->\n"
    agents.write_bytes(damaged)
    result = subprocess.run(cmd, env=env, capture_output=True)
    if result.returncode == 0 or agents.read_bytes() != damaged:
        errors.append("Codex 잘못 짝지은 관리 마커")

    override = agents.with_name("AGENTS.override.md")
    override.write_bytes(b"# Override settings\n\n" + damaged.replace(b"END dev-pipeline constitution", b"END DEV-PIPELINE GLOBAL POLICY"))
    agents.write_bytes(b"# Default settings\n\n" + b"".join(codex_policy))
    result = subprocess.run(cmd, env=env, capture_output=True)
    if result.returncode or normalized(override) != b"# Override settings\n\n" + b"".join(codex_policy):
        errors.append("Codex 활성 override 정책 설치")
    result = subprocess.run(["bash", str(root / "codex/uninstall.sh")], env=env, capture_output=True)
    if result.returncode or normalized(override) != b"# Override settings\n" or normalized(agents) != b"# Default settings\n":
        errors.append("Codex 두 지침 파일의 관리 정책 제거")

if errors:
    print("FAIL\t공통 dev-pipeline 배포\t" + ", ".join(errors))
else:
    print("ok\t공통 dev-pipeline 배포 — 세 타깃 정책·H 스킬, Codex 업그레이드 일치")
PYSHARED

emit "PARITY 대응표" <<'PY'
import glob, os, re
P = "dev-pipeline"
t = open("%s/PARITY.md" % P, encoding="utf-8").read()
if "## 대응표" not in t or "## 의도된" not in t:
    print("FAIL\tPARITY 대응표 == 디스크\tPARITY.md 에 `## 대응표` / `## 의도된` 섹션이 없다"); raise SystemExit
table = t.split("## 대응표")[1].split("## 의도된")[0]
listed = {s for s in re.findall(r"`([^`]+)`", table) if "/" in s}
disk = set()
for pat in ["agents/*.md", "skills/*/SKILL.md", "commands/*.md", "hooks/constitution.md",
            "codex/skills/dev-pipeline/roles/*.md", "codex/skills/*/SKILL.md",
            "codex/prompts/*.md", "codex/AGENTS.md"]:
    disk |= {os.path.relpath(p, P) for p in glob.glob("%s/%s" % (P, pat))}
# 방향 1: 미러 대상인데 표에 행이 없다 (신규 스킬 추가 시 행 누락 — 원래 놓친 그 실수)
bad = ["디스크에 있는데 대응표에 행이 없다: %s" % m for m in sorted(disk - listed)]
# 방향 2: 표가 없는 파일을 가리킨다
bad += ["대응표가 가리키는 경로가 없다: %s" % e for e in sorted(listed - disk)
        if not os.path.exists(os.path.join(P, e))]
# 표에 있고 파일도 있는데 위 glob 목록에 없는 경우는 보고하지 않는다 — PARITY.md 는
# 대응 관계를 "선언하는" 문서라 새 종류의 짝을 추가할 수 있어야 한다.
if bad:
    print("FAIL\tPARITY 대응표가 미러 파일 전부를 덮는다\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tPARITY 대응표 == 디스크의 미러 파일 %d개" % len(disk))
PY

emit "미러 전단사" <<'PY'
import glob, os
P = "dev-pipeline"
bad = []
def cmp_sets(a, b, la, lb):
    for n in sorted(a - b): bad.append("%s/%s 에 대응하는 %s 가 없다" % (la, n, lb))
    for n in sorted(b - a): bad.append("%s/%s 에 대응하는 %s 가 없다" % (lb, n, la))
A = {os.path.basename(p) for p in glob.glob("%s/agents/*.md" % P)}
B = {os.path.basename(p) for p in glob.glob("%s/codex/skills/dev-pipeline/roles/*.md" % P)}
cmp_sets(A, B, "agents", "codex/skills/dev-pipeline/roles")
C = {p.split("/")[-2] for p in glob.glob("%s/skills/*/SKILL.md" % P)}
D = {p.split("/")[-2] for p in glob.glob("%s/codex/skills/*/SKILL.md" % P)}
cmp_sets(C, D, "skills", "codex/skills")
E = {os.path.basename(p) for p in glob.glob("%s/commands/*.md" % P)}
F = {os.path.basename(p) for p in glob.glob("%s/codex/prompts/*.md" % P)}
cmp_sets(E, F, "commands", "codex/prompts")
if not (A and C and E):
    bad.append("미러 대상이 비어 있다 (agents=%d skills=%d commands=%d)" % (len(A), len(C), len(E)))
if bad:
    print("FAIL\t두 타깃 미러 전단사 (agents↔roles · skills↔codex skills · commands↔prompts)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t두 타깃 미러 전단사 — 역할 %d · 스킬 %d · 커맨드 %d 양방향" % (len(A), len(C), len(E)))
PY

emit "역할 계약 헤딩" <<'PY'
import glob, os, re
P = "dev-pipeline"
it = open("%s/PARITY.md" % P, encoding="utf-8").read().split("## 의도된")[1]
sub = {}
for line in it.split("\n"):
    if line.startswith("|") and "---" not in line:
        c = [x.strip() for x in line.strip("|").split("|")]
        if len(c) >= 3:
            l = re.findall(r"`([^`]+)`", c[1]); r = re.findall(r"`([^`]+)`", c[2])
            if len(l) == 1 and len(r) == 1 and "*" not in l[0] + r[0]:
                sub[r[0]] = l[0]           # codex 토큰 → claude 토큰 (PARITY 선언)
def norm(s):
    for k, v in sub.items(): s = s.replace(k, v)
    # PARITY 참조 표기 행의 일반형 (표에는 implementer 예시 한 쌍만 적혀 있다)
    return re.sub(r"roles/([a-z0-9][a-z0-9-]*)\.md", r"dev-pipeline:\1", s)
bad, n = [], 0
for p in sorted(glob.glob("%s/agents/*.md" % P)):
    b = os.path.basename(p)
    q = "%s/codex/skills/dev-pipeline/roles/%s" % (P, b)
    if not os.path.exists(q):
        continue
    n += 1
    ca = open(p, encoding="utf-8").read()
    m = re.match(r"^---\n.*?\n---\n", ca, re.S)
    ca = ca[m.end():] if m else ca
    cx = re.sub(r"^#\s*Role:.*\n", "", open(q, encoding="utf-8").read())
    ha = [norm(l.rstrip()) for l in ca.split("\n") if l.startswith("#")]
    hx = [norm(l.rstrip()) for l in cx.split("\n") if l.startswith("#")]
    if ha != hx:
        if len(ha) != len(hx):
            bad.append("%s: 헤딩 개수 claude %d vs codex %d" % (b, len(ha), len(hx)))
        for x, y in zip(ha, hx):
            if x != y:
                bad.append("%s: claude %r vs codex %r (PARITY 선언 치환 적용 후)" % (b, x, y))
if n == 0:
    bad.append("비교할 agents↔roles 짝이 하나도 없다")
if not sub:
    bad.append("PARITY 의도된 차이 표에서 치환 토큰 쌍을 하나도 파싱하지 못했다")
if bad:
    print("FAIL\t역할 계약 헤딩 시퀀스 패리티\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t역할 계약 헤딩 시퀀스 패리티 — %d쌍 (PARITY 선언 치환 %d개 존중)" % (n, len(sub)))
PY

emit "타깃 표기 순수성" <<'PY'
import glob, os, re
P = "dev-pipeline"
it = open("%s/PARITY.md" % P, encoding="utf-8").read().split("## 의도된")[1]
pairs = []
for line in it.split("\n"):
    if line.startswith("|") and "---" not in line:
        c = [x.strip() for x in line.strip("|").split("|")]
        if len(c) >= 3:
            l = re.findall(r"`([^`]+)`", c[1]); r = re.findall(r"`([^`]+)`", c[2])
            if len(l) == 1 and len(r) == 1 and "*" not in l[0] + r[0] and "~" not in r[0]:
                # 참조 표기 행은 아래 일반형 스캔이 역할 전부를 양방향으로 본다.
                # 표에 적힌 implementer 예시 한 쌍만 보면 나머지가 안 보인다.
                if re.fullmatch(r"roles/[a-z0-9-]+\.md", r[0]) or l[0].startswith("dev-pipeline:"):
                    continue
                pairs.append((c[0], l[0], r[0]))
claude = [p for g in ["agents/*.md", "skills/*/SKILL.md", "commands/*.md", "hooks/*.md"]
          for p in glob.glob("%s/%s" % (P, g))]
codex = [p for g in ["codex/AGENTS.md", "codex/prompts/*.md", "codex/skills/*/SKILL.md",
                     "codex/skills/dev-pipeline/roles/*.md"]
         for p in glob.glob("%s/%s" % (P, g))]
roles = {os.path.basename(p)[:-3] for p in glob.glob("%s/codex/skills/dev-pipeline/roles/*.md" % P)}
bad = []
if not pairs:
    bad.append("PARITY 의도된 차이 표에서 (참조 표기 외의) 토큰 쌍을 하나도 파싱하지 못했다")
if not roles:
    bad.append("codex roles/*.md 가 없다 — 참조 표기 스캔 대상이 없다")
def scan(files, tok, label, row):
    for f in sorted(files):
        for i, l in enumerate(open(f, encoding="utf-8"), 1):
            if tok in l:
                bad.append("%s:%d 는 %s 파일인데 `%s` 를 쓴다 (PARITY 행: %s)"
                           % (os.path.relpath(f, P), i, label, tok, row))
for row, ctok, xtok in pairs:
    scan(codex, ctok, "Codex", row)
    scan(claude, xtok, "Claude", row)
# 참조 표기 행의 일반형 — 양방향 모두 역할 전부에 대해 본다
for f in sorted(codex):
    for i, l in enumerate(open(f, encoding="utf-8"), 1):
        for nm in re.findall(r"dev-pipeline:([a-z0-9][a-z0-9-]*)", l):
            bad.append("%s:%d 가 `dev-pipeline:%s` 를 쓴다 — Codex 는 `roles/<name>.md` 파일 경로 표기 (PARITY 참조 표기 행)"
                       % (os.path.relpath(f, P), i, nm))
for f in sorted(claude):
    for i, l in enumerate(open(f, encoding="utf-8"), 1):
        for nm in re.findall(r"roles/([a-z0-9][a-z0-9-]*)\.md", l):
            if nm in roles:
                bad.append("%s:%d 가 `roles/%s.md` 를 쓴다 — Claude 는 `dev-pipeline:<name>` 네임스페이스 표기 (PARITY 참조 표기 행)"
                           % (os.path.relpath(f, P), i, nm))
if bad:
    print("FAIL\t타깃별 표기 순수성 (PARITY 의도된 차이 존중)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t타깃별 표기 순수성 — PARITY 토큰 쌍 %d개 + 역할 참조 표기 %d개, 양방향 오염 0"
          % (len(pairs), len(roles)))
PY

emit "스킬 frontmatter" <<'PY'
import glob, os, re
P = "dev-pipeline"
def fm(p):
    L = open(p, encoding="utf-8").read().split("\n")
    if not L or L[0].strip() != "---": return None
    try: end = L[1:].index("---") + 1
    except ValueError: return None
    d, k = {}, None
    for ln in L[1:end]:
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)$", ln)
        if m: k = m.group(1); d[k] = m.group(2).strip()
        elif k and ln[:1] in (" ", "\t"): d[k] = (d[k] + " " + ln.strip()).strip()
    return d
bad, n = [], 0
for p in sorted(glob.glob("%s/skills/*/SKILL.md" % P)):
    name = p.split("/")[-2]
    q = "%s/codex/skills/%s/SKILL.md" % (P, name)
    try:
        b = fm(q)
    except FileNotFoundError:
        continue
    a = fm(p); n += 1
    if a is None or b is None:
        bad.append("%s: YAML frontmatter 없음 (claude=%s codex=%s)" % (name, a is not None, b is not None))
        continue
    # 두 하니스의 frontmatter 스키마가 같지 않다 — 한쪽 전용 키는 허용하고,
    # 양쪽에 다 선언된 키의 값만 대조한다. name·description 은 양쪽 필수.
    for k in ("name", "description"):
        if not a.get(k) or not b.get(k):
            bad.append("%s: '%s' 키가 한쪽에 없다 (claude=%r codex=%r)" % (name, k, a.get(k), b.get(k)))
    for k in sorted(set(a) & set(b)):
        if a[k] != b[k]:
            bad.append("%s: frontmatter `%s` 불일치 — claude %r vs codex %r"
                       % (name, k, a[k][:110], b[k][:110]))
if n == 0:
    bad.append("비교할 skills↔codex/skills 짝이 없다")
if bad:
    print("FAIL\t스킬 frontmatter 공통 키 값 동일 (name·description 필수)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t스킬 frontmatter 공통 키 값 동일 — %d쌍" % n)
PY

emit "파이프라인 페이즈 헤딩" <<'PY'
P = "dev-pipeline"
def h(p): return [l.rstrip() for l in open(p, encoding="utf-8") if l.startswith("## ")]
a = h("%s/skills/dev-pipeline/SKILL.md" % P)
b = h("%s/codex/skills/dev-pipeline/SKILL.md" % P)
bad = []
if not a or not b:
    bad.append("SKILL.md 한쪽에 `## ` 헤딩이 없다 (claude=%d codex=%d)" % (len(a), len(b)))
elif a != b:
    for x in a:
        if x not in b: bad.append("Claude 쪽에만 있는 페이즈: %s" % x)
    for x in b:
        if x not in a: bad.append("Codex 쪽에만 있는 페이즈: %s" % x)
    if sorted(a) == sorted(b): bad.append("집합은 같은데 순서가 다르다")
if bad:
    print("FAIL\tdev-pipeline SKILL.md 페이즈 헤딩 시퀀스 동일\t%s" % bad[0])
    for x in bad[1:]: print("+\t%s" % x)
else:
    print("ok\tdev-pipeline SKILL.md 페이즈 헤딩 시퀀스 동일 — %d개" % len(a))
PY

emit "codex 설치·검증 커버리지" <<'PY'
# codex/*.sh · *.ps1 의 **본문을 읽어** 두 구간을 각각 대조한다:
#   설치 구간  = 파일 처음 ~ `codex debug prompt-input` 직전
#   검증 구간  = `codex debug prompt-input` ~ 끝  (없으면 검증 없음 — 요구하지 않는다)
# 각 구간이 다루는 스킬/프롬프트 집합을 디스크와 비교한다.
#   와일드카드(`skills/`*/)  → 전부 커버
#   리터럴(`skills/dev-pipeline`, `dev-pipeline/SKILL.md`) → 그 이름만 커버
# 원래 놓친 실수("검증이 스킬 1개만 확인")는 검증 구간이 리터럴 1개만 갖는 형태다.
import glob, os, re
bad, checked = [], 0

OUTPUT_CMD = re.compile(r"^\s*(echo|printf|Write-Host|Write-Warning|Write-Error)\b")
def code_lines(text):
    """주석과 출력문을 뺀 실행 라인만. 안내 메시지가 커버리지로 세어지면
    `echo "... {cp,adv-review}.md"` 한 줄이 실제로 지우지 않는 파일까지 덮은 것처럼 보인다."""
    return "\n".join(l for l in text.split("\n")
                     if not l.strip().startswith("#") and not OUTPUT_CMD.match(l))

def regions(text):
    lines = text.split("\n")
    vi = next((i for i, l in enumerate(lines) if "codex debug prompt-input" in l), None)
    if vi is None:
        return [("본문", "\n".join(lines))]
    return [("설치 구간", "\n".join(lines[:vi])), ("검증 구간", "\n".join(lines[vi:]))]

def enumerated_vars(text, subdir):
    """`skills`/`prompts` 디렉토리를 **동적으로 열거**해 담은 변수 이름들.

    bash 의 `for d in "$SRC_DIR/skills/"*/` 는 리터럴 글롭이라 아래 와일드카드
    정규식이 바로 잡지만, PowerShell 의 `Get-ChildItem -Directory (Join-Path
    $SrcDir 'skills')` 에는 `*` 가 없다. 그 형태를 리터럴 0개로 읽으면 올바른
    수정(하드코딩 → 전체 순회)이 오히려 빨개진다.
    변수를 추적하는 이유: 설치 구간에서 열거해 담고 검증 구간에서 그 변수를 도는
    형태가 정상이기 때문이다. 원래 잡으려던 결함(검증부가 리터럴 하나만 확인)은
    그런 변수가 아예 없으므로 여전히 걸린다.
    """
    out = set()
    for m in re.finditer(r"\$(\w+)\s*=[^\n]*Get-ChildItem[^\n]*%s" % re.escape(subdir), text):
        out.add(m.group(1))
    for m in re.finditer(r"(\w+)=\([^\n]*%s[^\n]*\*" % re.escape(subdir), text):
        out.add(m.group(1))
    return out


def uses_enumeration(region, text, subdir):
    return any(re.search(r"\$%s\b" % re.escape(v), region)
               for v in enumerated_vars(text, subdir))


def covered_skills(region, names, text=""):
    if (re.search(r"skills['\"]?[\\/]['\"]?\s*\*", region)
            or uses_enumeration(region, text, "skills")):
        return set(names)
    got = set()
    for n in names:
        e = re.escape(n)
        if (re.search(r"skills['\"]?[\\/]['\"]?%s(?![A-Za-z0-9_-])" % e, region)
                or re.search(r"SKILLS_ROOT[^\n]{0,16}[\\/]%s(?![A-Za-z0-9_-])" % e, region)
                or re.search(r"%s[^A-Za-z0-9\n]{0,10}SKILL\\?\.md" % e, region)):
            got.add(n)
    return got

def covered_prompts(region, names, text=""):
    if (re.search(r"prompts['\"]?[\\/]['\"]?\s*\*", region)
            or uses_enumeration(region, text, "prompts")):
        return set(names)
    got = set()
    for m in re.finditer(r"(?:PROMPTS_DIR\}?|prompts)['\"]?[\\/]\{?([A-Za-z0-9_,.-]+)\}?", region):
        tok = m.group(1)
        if "," in tok:
            got |= {"%s.md" % x for x in tok.split(",")}
        else:
            got.add(tok if tok.endswith(".md") else "%s.md" % tok)
    return got & set(names)

def src_refs(text, ps1):
    if ps1:
        return re.findall(r"Join-Path\s+\$SrcDir\s+'([^']+)'", text)
    return re.findall(r"\$\{?SRC_DIR\}?/([^\"'\s;)]+)", text)

plugins = sorted(d for d in os.listdir(".") if os.path.isdir(os.path.join(d, "codex")))
if not plugins:
    bad.append("*/codex/ 디렉토리가 하나도 없다")
for p in plugins:
    cx = os.path.join(p, "codex")
    skills = sorted(q.split("/")[-2] for q in glob.glob("%s/skills/*/SKILL.md" % cx))
    prompts = sorted(os.path.basename(q) for q in glob.glob("%s/prompts/*.md" % cx))
    scripts = sorted(f for f in os.listdir(cx) if f.endswith((".sh", ".ps1")))
    if not scripts:
        bad.append("%s/ 에 설치 스크립트(.sh/.ps1)가 없다" % cx); continue
    for fn in scripts:
        path = os.path.join(cx, fn)
        raw = open(path, encoding="utf-8").read()
        body = code_lines(raw)
        checked += 1
        for label, region in regions(body):
            if skills:
                got = covered_skills(region, skills, body)
                if got != set(skills):
                    bad.append("%s [%s]: 다루는 스킬 %s — codex/skills/ 에는 %s (누락: %s)"
                               % (path, label, sorted(got), skills, sorted(set(skills) - got)))
            if prompts and label != "검증 구간":
                got = covered_prompts(region, prompts, body)
                if got != set(prompts):
                    bad.append("%s [%s]: 다루는 프롬프트 %s — codex/prompts/ 에는 %s (누락: %s)"
                               % (path, label, sorted(got), prompts, sorted(set(prompts) - got)))
        for ref in sorted(set(src_refs(raw, fn.endswith(".ps1")))):
            tgt = os.path.normpath(os.path.join(cx, ref.replace("\\", "/")))
            if "*" in tgt:
                if not glob.glob(tgt): bad.append("%s 가 %s 를 읽는데 매칭되는 파일이 없다" % (path, tgt))
            elif not os.path.exists(tgt):
                bad.append("%s 가 %s 를 읽는데 그 경로가 없다" % (path, tgt))
if checked == 0:
    bad.append("읽은 codex 설치 스크립트가 0개다")
if bad:
    print("FAIL\tcodex 설치 스크립트의 설치·검증 구간 == 디스크 산출물\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tcodex 설치 스크립트 %d개 — 설치·검증 구간이 스킬·프롬프트 전부 커버, 소스 경로 전부 존재" % checked)
PY


echo "== 문서 ↔ 코드 상호참조 =="

emit "hooks.json 페이로드" <<'PY'
import glob, os, re
bad, refs_n = [], 0
files = sorted(glob.glob("*/hooks/hooks.json"))
if not files:
    bad.append("*/hooks/hooks.json 이 하나도 없다")
for p in files:
    plug = os.path.dirname(os.path.dirname(p))
    txt = open(p, encoding="utf-8").read()
    refs = set(re.findall(r"\$\{CLAUDE_PLUGIN_ROOT\}/([A-Za-z0-9_./-]+)", txt))
    if not refs:
        bad.append("%s: ${CLAUDE_PLUGIN_ROOT} 페이로드 참조가 없다" % p)
    refs_n += len(refs)
    for r in sorted(refs):
        if not os.path.exists(os.path.join(plug, r)):
            bad.append("%s: ${CLAUDE_PLUGIN_ROOT}/%s 를 부르는데 %s/%s 가 없다" % (p, r, plug, r))
    sdir = os.path.join(plug, "hooks", "scripts")
    if os.path.isdir(sdir):
        used = {r.split("hooks/scripts/", 1)[1] for r in refs if "hooks/scripts/" in r}
        # `_` 접두는 훅이 아니라 공유 모듈 — hooks.json 이 걸지 않는 것이 정상이다.
        onfile = {f for f in os.listdir(sdir)
                  if f.endswith((".py", ".sh")) and not f.startswith("_")}
        for o in sorted(onfile - used):
            bad.append("%s/%s 가 있는데 %s 의 어느 항목도 호출하지 않는다" % (sdir, o, p))
if bad:
    print("FAIL\thooks.json 페이로드 경로 양방향 (없는 스크립트 · 고아 스크립트)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\thooks.json 페이로드 %d개 — 전부 존재하고 고아 훅 스크립트 없음" % refs_n)
PY

emit "guardrails 환경변수 표" <<'PY'
import ast, glob, re
doc = set(re.findall(r"^\|\s*`(GUARDRAILS_[A-Z_]+)`\s*\|",
                     open("guardrails/README.md", encoding="utf-8").read(), re.M))
read = set()
for py in sorted(glob.glob("guardrails/hooks/scripts/*.py")):
    for n in ast.walk(ast.parse(open(py, encoding="utf-8").read())):
        if (isinstance(n, ast.Subscript) and isinstance(n.value, ast.Attribute)
                and n.value.attr == "environ" and isinstance(n.slice, ast.Constant)
                and isinstance(n.slice.value, str)):
            read.add(n.slice.value)
        if isinstance(n, ast.Call):
            for a in n.args:
                if (isinstance(a, ast.Constant) and isinstance(a.value, str)
                        and re.fullmatch(r"GUARDRAILS_[A-Z_]+", a.value)):
                    read.add(a.value)
read = {v for v in read if v.startswith("GUARDRAILS_")}
bad = ["표에 있는데 어느 훅도 읽지 않는다: %s" % v for v in sorted(doc - read)]
bad += ["훅이 읽는데 README 환경변수 표에 없다: %s" % v for v in sorted(read - doc)]
if not doc:
    bad.append("guardrails/README.md 에 GUARDRAILS_* 환경변수 표가 없다")
if bad:
    print("FAIL\tguardrails README 환경변수 표 == 훅이 실제로 읽는 변수\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tguardrails 환경변수 %d개 — README 표 == hooks/scripts/*.py 의 읽기" % len(doc))
PY

emit "파괴적 동사 표" <<'PY'
# 코드가 실제로 처리하는 동사 표(*_DESTRUCTIVE)가 모듈 docstring 의 정책 문단과
# guardrails/README.md 훅 표 행에 전부 적혀 있는지. "코드 경로는 있는데 문서에 없음"
# (helm delete 사례)이 이 형태다. 양쪽 다 레포에서 파생한다.
import ast, glob, os, re
rm = open("guardrails/README.md", encoding="utf-8").read()
rows = {}
for line in rm.split("\n"):
    m = re.match(r"^\|\s*`([A-Za-z0-9_]+)\.py`", line.strip())
    if m: rows[m.group(1)] = line
bad, ntok, nfile = [], 0, 0
for py in sorted(glob.glob("guardrails/hooks/scripts/*.py")):
    stem = os.path.basename(py)[:-3]
    tree = ast.parse(open(py, encoding="utf-8").read())
    doc = (ast.get_docstring(tree) or "").lower()
    toks = set()
    for node in tree.body:
        if not isinstance(node, ast.Assign) or not isinstance(node.value, ast.Dict):
            continue
        for t in node.targets:
            if isinstance(t, ast.Name) and t.id.endswith("_DESTRUCTIVE"):
                for k in node.value.keys:
                    if isinstance(k, ast.Constant) and isinstance(k.value, str):
                        toks.add(k.value)
    if not toks:
        continue
    nfile += 1; ntok += len(toks)
    row = rows.get(stem, "").lower()
    if not row:
        bad.append("%s: README 훅 구성 표에 행이 없어 동작 표면을 대조할 수 없다" % py); continue
    for tok in sorted(toks):
        t = tok.lower()
        if t not in doc:
            bad.append("%s: 코드가 처리하는 `%s` 가 모듈 docstring 정책 문단에 없다" % (py, tok))
        if t not in row:
            bad.append("%s: 코드가 처리하는 `%s` 가 guardrails/README.md 훅 표 행에 없다" % (py, tok))
if nfile == 0:
    bad.append("`*_DESTRUCTIVE` 동사 표를 하나도 못 찾았다 — 이 체크가 지키던 코드 경로가 사라졌다")
if bad:
    print("FAIL\t훅이 처리하는 동사 == docstring 정책 == README 표 행\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t훅 %d개의 파괴적 동사 %d개 — docstring·README 표에 전부 명시" % (nfile, ntok))
PY

emit "에이전트·역할 참조" <<'PY'
import glob, os, re
P = "dev-pipeline"
agents = {os.path.basename(p)[:-3] for p in glob.glob("%s/agents/*.md" % P)}
skills = {p.split("/")[-2] for p in glob.glob("%s/skills/*/SKILL.md" % P)}
cmds = {os.path.basename(p)[:-3] for p in glob.glob("%s/commands/*.md" % P)}
roles = {os.path.basename(p)[:-3] for p in glob.glob("%s/codex/skills/dev-pipeline/roles/*.md" % P)}
# `dev-pipeline:X` 는 설치 후 네임스페이스다 — 에이전트·스킬·커맨드 셋 다 이 이름으로 등록된다.
installed = agents | skills | cmds
# CHANGELOG · docs/ · specs/ 는 추록(append-only) 기록이라 과거 이름을 보존하는 것이 정상 — 제외
def live(f):
    parts = f.split(os.sep)
    return not (".git" in parts or "docs" in parts or "specs" in parts
                or os.path.basename(f) == "CHANGELOG.md")
ns, rr = {}, {}
for f in sorted(glob.glob("**/*", recursive=True)):
    if not os.path.isfile(f) or not f.endswith((".md", ".json", ".sh", ".ps1")) or not live(f):
        continue
    t = open(f, encoding="utf-8", errors="replace").read()
    for n in re.findall(r"dev-pipeline:([a-z0-9][a-z0-9-]*)", t): ns.setdefault(n, []).append(f)
    for n in re.findall(r"roles/([a-z0-9][a-z0-9-]*)\.md", t): rr.setdefault(n, []).append(f)
bad = ["`dev-pipeline:%s` 를 참조하는데 agents/%s.md 도 skills/%s/ 도 commands/%s.md 도 없다 (%s)"
       % (n, n, n, n, w[0]) for n, w in sorted(ns.items()) if n not in installed]
bad += ["`roles/%s.md` 를 참조하는데 그런 파일이 없다 (%s)" % (n, w[0])
        for n, w in sorted(rr.items()) if n not in roles]
bad += ["agents/%s.md 가 있는데 `dev-pipeline:%s` 로 참조하는 곳이 없다" % (n, n)
        for n in sorted(agents - set(ns))]
bad += ["codex roles/%s.md 가 있는데 참조하는 곳이 없다" % n for n in sorted(roles - set(rr))]
if bad:
    print("FAIL\t에이전트·스킬·커맨드·역할 참조가 전부 해석된다 (양방향)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t참조 해석 — 에이전트 %d · 역할 %d · 스킬 %d · 커맨드 %d, 양방향 전부 연결"
          % (len(agents), len(roles), len(skills), len(cmds)))
PY

emit "모델·effort 핀 재기술" <<'PY'
# 에이전트 frontmatter 의 model/effort 핀을 문서가 다시 적는 곳:
#   - dev-pipeline/README.md 구성 트리   `  <agent>   #   <model>·<effort> · ...`
#   - dev-pipeline/commands/adv-review.md `dev-pipeline:<agent>` (<model>·<effort>)
# 핀을 바꾸고 문서를 안 고치면 빨개진다. README 트리는 에이전트 전부를 적어야 한다.
# (4.0.0 이전에는 헌법의 라우팅 표가 이 대조의 한쪽이었다 — 헌법에서 표를 뺐다.)
import glob, os, re
README = "dev-pipeline/README.md"
ADV = "dev-pipeline/commands/adv-review.md"
def fm(p):
    L = open(p, encoding="utf-8").read().split("\n")
    end = L[1:].index("---") + 1
    d = {}
    for ln in L[1:end]:
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)$", ln)
        if m: d[m.group(1)] = m.group(2).strip()
    return d
cells = []
L = open(README, encoding="utf-8").read().split("\n")
try:
    i = next(k for k, l in enumerate(L) if re.match(r"^agents/\s", l))
except StopIteration:
    i = None
tree = set()
if i is not None:
    for l in L[i + 1:]:
        m = re.match(r"^  (\S+)\s+#\s*(.*)$", l)
        if not m: break
        name = re.sub(r"\(\.md\)$", "", m.group(1))
        # 모델 토큰은 별칭(opus)과 full ID(claude-opus-5-5) 둘 다 — README 가 full ID 핀을 안내한다.
        pin = re.match(r"([a-z0-9][a-z0-9.-]*)·([a-z]+)(?:\s|$)", m.group(2))
        if pin:
            cells.append((README, name, pin.group(1), pin.group(2))); tree.add(name)
for name, model, eff in re.findall(r"`dev-pipeline:([a-z0-9-]+)`\s*\(([a-z0-9][a-z0-9.-]*)·([a-z]+)\)",
                                   open(ADV, encoding="utf-8").read()):
    cells.append((ADV, name, model, eff))
bad = []
if not tree:
    bad.append("%s 구성 트리에서 `<agent> # <model>·<effort>` 줄을 하나도 못 읽었다" % README)
for src, name, model, eff in cells:
    f = "dev-pipeline/agents/%s.md" % name
    if not os.path.exists(f):
        bad.append("%s 가 '%s' 의 핀을 적는데 %s 가 없다" % (src, name, f)); continue
    d = fm(f)
    if (d.get("model"), d.get("effort")) != (model, eff):
        bad.append("%s: %s 는 %s·%s 라 적는데 %s frontmatter 는 %s/%s"
                   % (name, src, model, eff, f, d.get("model"), d.get("effort")))
onfile = {os.path.basename(p)[:-3] for p in glob.glob("dev-pipeline/agents/*.md")}
for m in sorted(onfile - tree):
    bad.append("agents/%s.md 의 model·effort 가 %s 구성 트리에 없다" % (m, README))
if bad:
    print("FAIL\t문서의 model·effort 표기 == 에이전트 frontmatter\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t문서의 model·effort 표기 %d곳 == 에이전트 %d개의 frontmatter 핀" % (len(cells), len(onfile)))
PY

emit "guardrails 훅 인벤토리" <<'PY'
import json, os, re
# `_` 접두 파일은 훅이 아니라 훅들이 공유하는 모듈이다 — hooks.json 이 걸지 않는 것이
# 정상이고, 걸면 오히려 잘못이다. run-tests.sh 의 배선 체크와 같은 규약을 쓴다.
disk = {f[:-3] for f in os.listdir("guardrails/hooks/scripts")
        if f.endswith(".py") and not f.startswith("_")}
hj = open("guardrails/hooks/hooks.json", encoding="utf-8").read()
wired = set(re.findall(r"hooks/scripts/([A-Za-z0-9_]+)\.py", hj))
rm = open("guardrails/README.md", encoding="utf-8").read()
tbl = set(re.findall(r"^\|\s*`([A-Za-z0-9_]+)\.py`", rm, re.M))
bad = []
if not disk: bad.append("guardrails/hooks/scripts 에 훅 스크립트가 없다")
for n in sorted(disk - wired): bad.append("%s.py 가 디스크에 있는데 hooks.json 이 안 건다" % n)
for n in sorted(wired - disk): bad.append("hooks.json 이 %s.py 를 거는데 파일이 없다" % n)
for n in sorted(disk - tbl):   bad.append("%s.py 가 README 훅 구성 표에 없다" % n)
for n in sorted(tbl - disk):   bad.append("README 훅 구성 표에 %s.py 가 있는데 파일이 없다" % n)
if bad:
    print("FAIL\tguardrails 훅 3자 대조 (디스크 · hooks.json · README 표)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tguardrails 훅 %d개 — 디스크 == hooks.json == README 훅 구성 표" % len(disk))
PY

emit "guardrails 훅 이벤트" <<'PY'
import json, re
d = json.load(open("guardrails/hooks/hooks.json", encoding="utf-8"))
wired = {}
for ev, entries in d.get("hooks", {}).items():
    for e in entries:
        for h in e.get("hooks", []):
            for s in re.findall(r"hooks/scripts/([A-Za-z0-9_]+)\.py", str(h.get("command", ""))):
                wired.setdefault(s, set()).add(ev)
doc = {}
for line in open("guardrails/README.md", encoding="utf-8"):
    if not line.lstrip().startswith("|"):
        continue
    cells = re.split(r"(?<!\\)\|", line.strip())
    if len(cells) < 4:
        continue
    m = re.match(r"\s*`([A-Za-z0-9_]+)\.py`", cells[1])
    if not m:
        continue
    ev = re.match(r"\s*([A-Za-z]+)", cells[2])
    doc[m.group(1)] = ev.group(1) if ev else None
bad = []
if not doc: bad.append("guardrails/README.md 훅 구성 표에서 이벤트 열을 못 읽었다")
for s, ev in sorted(doc.items()):
    if s not in wired:
        bad.append("README 표의 %s.py 를 hooks.json 이 걸지 않는다" % s); continue
    if ev not in wired[s]:
        bad.append("%s.py: README 표는 %s 인데 hooks.json 은 %s" % (s, ev, ",".join(sorted(wired[s]))))
for s in sorted(set(wired) - set(doc)):
    bad.append("hooks.json 이 %s.py 를 %s 에 거는데 README 표에 행이 없다" % (s, ",".join(sorted(wired[s]))))
if bad:
    print("FAIL\tguardrails README 표의 이벤트 == hooks.json 이벤트\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tguardrails 훅 %d개의 이벤트 — README 표 == hooks.json" % len(doc))
PY

emit "마크다운 상대경로" <<'PY'
# 두 종류를 다르게 다룬다.
#  - 마크다운 링크 [텍스트](경로): 항상 존재해야 한다. 링크는 이동 수단이라 예시일 수 없다.
#    상위 디렉토리 존재 여부로 봐주지 않는다 — 디렉토리를 통째로 rename 하면 그때
#    모든 링크가 조용히 초록이 되던 구멍이 그 봐주기였다.
#  - 백틱 `경로`: 산문에서 "이렇게 만들면 된다"는 **예시 경로**로도 쓰인다
#    (`skills/my-runbook/SKILL.md`). 부모 디렉토리가 실재할 때만 깨진 참조로 본다.
#  - 코드펜스(``` / ~~~) 안은 둘 다 건너뛴다 — 독자가 자기 레포에 칠 내용이다.
import os, re
TICK = re.compile(r"`([^`\n]+)`")
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
FENCE = re.compile(r"^\s*(```|~~~)")
EXTS = (".md", ".py", ".sh", ".json", ".ps1", ".yaml", ".yml")
BADCH = set(" \t<>{}*?$|\"'!,")
bad, nlink, ntick = [], 0, 0
mds = []
for dp, dn, fn in os.walk("."):
    dn[:] = [d for d in dn if d not in (".git", "__pycache__", "node_modules")]
    mds += [os.path.join(dp, f) for f in fn if f.endswith(".md")]
for md in sorted(mds):
    r = os.path.relpath(md, ".")
    parts = r.split(os.sep)
    # 추록 기록(CHANGELOG · docs/ · specs/)은 당시 상태의 기록이라 제외한다.
    # PARITY.md 는 전용 대응표 체크가 이미 경로 존재를 본다 — 중복 보고 방지.
    if (os.path.basename(r) == "CHANGELOG.md" or "docs" in parts or "specs" in parts
            or r == os.path.join("dev-pipeline", "PARITY.md")):
        continue
    here = os.path.dirname(md)
    infence = False
    seen = set()
    for ln, line in enumerate(open(md, encoding="utf-8", errors="replace"), 1):
        if FENCE.match(line):
            infence = not infence; continue
        if infence:
            continue
        for m in LINK.finditer(line):
            s = m.group(1).strip()
            if not s or s[0] in "/~#" or "://" in s or s.startswith("mailto:"):
                continue
            core = re.sub(r"#.*$", "", s).rstrip("/")
            if not core:
                continue
            nlink += 1
            if not (os.path.exists(os.path.join(here, core)) or os.path.exists(core)):
                bad.append("%s:%d 링크 [..](%s) 의 대상이 없다" % (r, ln, s))
        for m in TICK.finditer(line):
            s = m.group(1).strip()
            if s in seen:
                continue
            seen.add(s)
            if not s or s[0] in "/~#" or "://" in s or any(c in BADCH for c in s):
                continue
            core = re.sub(r"^\./", "", re.sub(r":\d+(-\d+)?$", "", s).rstrip("/"))
            # 슬래시 없는 맨 파일명(`plugin.json`, `CLAUDE.md`)은 경로 참조가 아니라
            # 일반 명사로 쓰인다 — 레포 경로로 해석하지 않는다.
            if "/" not in core:
                continue
            if core.split("/")[0].startswith("."):
                continue
            anc = [here, "."]
            if any(os.path.exists(os.path.join(a, core)) for a in anc):
                ntick += 1
            elif any(os.path.isdir(os.path.join(a, os.path.dirname(core) or ".")) for a in anc):
                bad.append("%s:%d `%s` 가 가리키는 경로가 없다 (부모 디렉토리는 존재)" % (r, ln, s)); ntick += 1
if nlink == 0 and ntick == 0:
    bad.append("검사한 상대경로 참조가 0건 — 스캐너가 아무것도 못 잡았다")
if bad:
    print("FAIL\t현행 마크다운의 레포 상대경로가 전부 존재한다\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t현행 마크다운 — 링크 %d건 · 백틱 경로 %d건 전부 존재" % (nlink, ntick))
PY


echo "== 문서가 스스로 주장하는 개수·열거 =="

emit "테스트 케이스 수" <<'PY'
import re

INLINE_LOOP = re.compile(r"^\s*(for|while|until)\s+(.*?);\s*do\b(.*)\bdone\s*;?\s*$")
OPEN_LOOP = re.compile(r"^\s*(for|while|until)\s+(.*?)\s*;?\s*do\s*$")

def loop_mult(kind, head):
    """`for x in a b c` → 3. while/until, `$(..)`·글롭 전개는 정적으로 못 센다 → None."""
    if kind != "for":
        return None
    w = re.match(r"^[A-Za-z_][A-Za-z0-9_]*\s+in\s+(.*)$", head)
    if not w:
        return None
    words = w.group(1).split()
    if words and all(not re.search(r"[$*?`\"'()]", x) for x in words):
        return len(words)
    return None

def sections(path):
    """PASS/FAIL 을 내는 헬퍼의 호출 횟수를 섹션별로 정적 집계 (스위트를 돌리지 않는다 — 18초).

    반환 top 은 (줄번호, 원본줄, 배수, 세어야 할 텍스트) 리스트. 배수는 그 줄을 감싸는
    for 루프의 반복 수이며(`for x in a b c; do` → 3, 한 줄 루프 포함), 정적으로 못 세는
    루프(while, `$(...)`·글롭 전개) 안이면 None — 호출부는 이를 FAIL 로 보고한다."""
    L = open(path, encoding="utf-8").read().split("\n")
    bodies, top = {}, []
    inf, name, buf = False, None, []
    stack = []
    for i, l in enumerate(L):
        s = l.strip()
        if inf:
            buf.append(l)
            if s.endswith("}"):
                bodies[name] = "\n".join(buf); inf = False; name = None
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{", l)
        if m:
            name = m.group(1)
            if s.endswith("}"): bodies[name] = l; name = None
            else: buf = [l]; inf = True
            continue
        base = 1
        for x in stack:
            if x is None: base = None; break
            base *= x
        mi = INLINE_LOOP.match(l)
        if mi:                                  # 한 줄짜리 완결 루프
            k = loop_mult(mi.group(1), mi.group(2))
            mult = None if (base is None or k is None) else base * k
            top.append((i + 1, l, mult, mi.group(3)))
            continue
        top.append((i + 1, l, base, l))
        mo = OPEN_LOOP.match(l)
        if mo:
            stack.append(loop_mult(mo.group(1), mo.group(2)))
        elif re.match(r"^\s*done\b", l) and stack:
            stack.pop()
    em = {n for n, b in bodies.items() if "PASS=$((PASS+1))" in b}
    ch = True
    while ch:
        ch = False
        for n, b in bodies.items():
            if n not in em and any(re.search(r"\b%s\b" % x, b) for x in em):
                em.add(n); ch = True
    pat = re.compile(r"\b(?:%s)\b" % "|".join(sorted(em, key=len, reverse=True)))
    return L, top, pat

# ── guardrails: run-tests.sh 헤더 주석의 섹션별 내역 + 합계 ──────────────────
bad = []
P = "guardrails/tests/run-tests.sh"
L, top, pat = sections(P)
real, order, sec = {}, [], None
for i, l, mult, ctext in top:
    m = re.match(r'^echo "== (.+) =="', l)
    if m:
        sec = m.group(1)
        if sec not in real: real[sec] = 0; order.append(sec)
        continue
    if l.strip().startswith("#"):
        continue
    k = len(pat.findall(ctext)) + ctext.count('echo "  ok:')
    if k:
        if mult is None:
            bad.append("%s:%d 의 케이스 호출이 정적으로 셀 수 없는 루프 안에 있다 — 헤더 주장을 기계 검증할 수 없다" % (P, i))
            mult = 1
        if sec not in real: real[sec] = 0; order.append(sec)
        real[sec] += k * mult
hdr = " ".join(l.lstrip("#").strip() for l in L[1:] if l.startswith("#"))
m = re.search(r"\(([^()]*?=\s*\d+)\)", hdr)
if not m:
    bad.append("%s 헤더 주석에서 `(... = N)` 내역 주장을 못 찾았다" % P)
else:
    body, tot = m.group(1).rsplit("=", 1)
    claim_total = int(tot)
    terms = [t.strip() for t in body.split("/") if t.strip()]
    csum = 0
    for t in terms:
        mm = re.match(r"^(.*?)\s+(\d+)$", t)
        if not mm:
            bad.append("%s 헤더: 파싱 불가 항목 %r" % (P, t)); continue
        label, k = mm.group(1), int(mm.group(2)); csum += k
        hits = [s for s in order if all(pp in s for pp in label.split("+") if pp)]
        if len(hits) != 1:
            bad.append("%s 헤더: 항목 %r 이 섹션 %d개와 매칭" % (P, label, len(hits))); continue
        if real[hits[0]] != k:
            bad.append("%s 헤더: %s 는 %d이라 하는데 실제 케이스는 %d (섹션 `%s`)"
                       % (P, label, k, real[hits[0]], hits[0]))
    if len(terms) != len(order):
        bad.append("%s 헤더는 섹션 %d개를 열거하는데 스크립트에는 %d개 (%s)"
                   % (P, len(terms), len(order), order))
    if csum != claim_total:
        bad.append("%s 헤더 항목 합 %d != 헤더 총계 %d" % (P, csum, claim_total))
    if sum(real.values()) != claim_total:
        bad.append("%s 실제 총 케이스 %d != 헤더 총계 %d" % (P, sum(real.values()), claim_total))
if bad:
    print("FAIL\tguardrails run-tests.sh 헤더 주석 == 실제 케이스 수\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tguardrails run-tests.sh 헤더 %d = %s"
          % (sum(real.values()), " + ".join("%s %d" % (s, real[s]) for s in order)))

# ── guardrails/README.md 의 `N cases (Claude 훅 A + git-hooks B)` ────────────
bad = []
gh = [s for s in order if "git-hooks" in s]
if len(gh) != 1:
    bad.append("git-hooks 섹션이 정확히 하나가 아니다: %s" % gh)
else:
    rgh = real[gh[0]]; rtot = sum(real.values()); rcl = rtot - rgh
    txt = open("guardrails/README.md", encoding="utf-8").read()
    m = re.search(r"(\d+)\s*cases\s*\(\s*Claude\s*훅\s*(\d+)\s*\+\s*git-hooks\s*(\d+)\s*\)", txt)
    if not m:
        bad.append("guardrails/README.md 에서 테스트 케이스 수 주장을 못 찾았다")
    else:
        ct, cc, cg = (int(x) for x in m.groups())
        if cc + cg != ct: bad.append("README 주장이 자체 모순: %d + %d != %d" % (cc, cg, ct))
        if ct != rtot:    bad.append("총계: README %d, 실제 %d" % (ct, rtot))
        if cg != rgh:     bad.append("git-hooks: README %d, 실제 %d" % (cg, rgh))
        if cc != rcl:     bad.append("Claude 훅: README %d, 실제 %d" % (cc, rcl))
if bad:
    print("FAIL\tguardrails/README.md 테스트 케이스 수 주장\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tguardrails/README.md — %d cases (Claude 훅 %d + git-hooks %d) 실측 일치" % (ct, cc, cg))

# ── token-wise/README.md 의 헤드라인 + 섹션별 불릿 ───────────────────────────
bad = []
TP = "token-wise/tests/run-tests.sh"
L2, top2, pat2 = sections(TP)
marks = [i for i, l, _, _ in top2 if re.match(r"^# ──", l)]
buckets, nudge, rtot2 = {}, 0, 0
for i, l, mult, ctext in top2:
    if l.strip().startswith("#"):
        continue
    hits = pat2.findall(ctext); inline = ctext.count('echo "  ok:')
    k = len(hits) + inline
    if not k:
        continue
    if mult is None:
        bad.append("%s:%d 의 케이스 호출이 정적으로 셀 수 없는 루프 안에 있다 — README 주장을 기계 검증할 수 없다" % (TP, i))
        mult = 1
    k *= mult
    rtot2 += k
    if "check_nudge" in hits: nudge += k; key = "nudge"
    elif inline: key = "inline"
    else: key = "seg%d" % max([mm for mm in marks if mm < i], default=0)
    buckets[key] = buckets.get(key, 0) + k
real_sections = sorted(buckets.values())
R = open("token-wise/README.md", encoding="utf-8").read()
m = re.search(r"(\d+)\s*케이스\s*—\s*(.+)", R)
if not m:
    bad.append("token-wise/README.md 에서 `N케이스 — ...` 주장을 못 찾았다")
else:
    c_total = int(m.group(1))
    terms = {}
    okparse = True
    for t in m.group(2).split("+"):
        mm = re.match(r"^\s*(.+?)\s+(\d+)\s*$", t)
        if not mm:
            bad.append("token-wise/README.md 내역 항목 파싱 불가: %r" % t); okparse = False; continue
        terms[mm.group(1).strip()] = int(mm.group(2))
    bullets = dict((a.strip(), int(b)) for a, b in re.findall(r"^-\s+\*\*(.+?)\s+(\d+)\*\*\s*—", R, re.M))
    if okparse:
        if sum(terms.values()) != c_total:
            bad.append("내역 합 %d != 헤드라인 %d" % (sum(terms.values()), c_total))
        if c_total != rtot2:
            bad.append("헤드라인 %d != 실제 케이스 수 %d" % (c_total, rtot2))
        if bullets != terms:
            bad.append("섹션별 불릿 %s != 헤드라인 내역 %s" % (bullets, terms))
        nk = [k for k in terms if "넛지" in k]
        if len(nk) != 1:
            bad.append("내역에 `넛지` 항목이 유일하지 않다: %s" % list(terms))
        elif terms[nk[0]] != nudge:
            bad.append("넛지 훅: README %d, 실제 check_nudge 호출 %d" % (terms[nk[0]], nudge))
        if sorted(terms.values()) != real_sections:
            bad.append("섹션별 수치 %s != 실제 구획별 케이스 수 %s" % (sorted(terms.values()), real_sections))
if bad:
    print("FAIL\ttoken-wise/README.md 테스트 케이스 수 주장\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\ttoken-wise/README.md — %d케이스, 내역 %s 실측 일치" % (c_total, sorted(terms.values())))
PY

emit "훅 N종 열거" <<'PY'
import json, re
srcs = [("README.md", open("README.md", encoding="utf-8").read())]
mp = json.load(open(".claude-plugin/marketplace.json", encoding="utf-8"))
for p in mp["plugins"]:
    srcs.append((".claude-plugin/marketplace.json[%s]" % p["name"], p.get("description", "")))
pj = json.load(open("guardrails/.claude-plugin/plugin.json", encoding="utf-8"))
srcs.append(("guardrails/.claude-plugin/plugin.json", pj.get("description", "")))

def items_of(raw):
    """열거를 항목으로 쪼갠다.
    - 문장 종료는 `. `(마침표+공백) 또는 문자열 끝의 마침표. 토큰 안의 점(.env)은 종료가 아니다.
    - 구분자는 괄호 깊이 0 의 콤마만. 항목 설명 괄호 안의 콤마는 구분자가 아니다."""
    m = re.search(r"\.(\s|$)", raw)
    if m: raw = raw[:m.start()]
    items, buf, depth = [], "", 0
    for ch in raw:
        if ch in "([{（": depth += 1
        elif ch in ")]}）": depth = max(0, depth - 1)
        if ch == "," and depth == 0:
            items.append(buf); buf = ""
        else:
            buf += ch
    items.append(buf)
    return [x.strip() for x in items if x.strip()]

pat = re.compile(r"훅\s*(\d+)\s*종\s*:\s*([^\n]*)")
found, bad = [], []
for name, txt in srcs:
    for m in pat.finditer(txt):
        n = int(m.group(1))
        items = items_of(m.group(2))
        found.append((name, n, items))
        if n != len(items):
            bad.append("%s: `%d종` 이라 하는데 %d개를 열거한다 (%s)" % (name, n, len(items), items))
if not found:
    bad.append('`훅 N종: ...` 주장이 하나도 없다 — 이 체크가 지키던 주장이 사라졌다')
elif len({n for _, n, _ in found}) != 1:
    bad.append("파일 간 `훅 N종` 이 불일치: %s" % [(a, b) for a, b, _ in found])
if bad:
    print("FAIL\t`훅 N종` 주장 == 실제 열거 개수 (3곳 동일)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t`훅 %d종` 주장 %d곳 — 전부 %d개 열거" % (found[0][1], len(found), len(found[0][2])))
PY

emit "dev-pipeline 개수 주장" <<'PY'
import glob, json, os, re
agents = {f[:-3] for f in os.listdir("dev-pipeline/agents") if f.endswith(".md")}
roles = {f[:-3] for f in os.listdir("dev-pipeline/codex/skills/dev-pipeline/roles") if f.endswith(".md")}
cl = {d for d in os.listdir("dev-pipeline/skills")
      if os.path.isfile(os.path.join("dev-pipeline/skills", d, "SKILL.md"))}
cx = {d for d in os.listdir("dev-pipeline/codex/skills")
      if os.path.isfile(os.path.join("dev-pipeline/codex/skills", d, "SKILL.md"))}
R = open("dev-pipeline/README.md", encoding="utf-8").read()
D = json.load(open("dev-pipeline/.claude-plugin/plugin.json", encoding="utf-8")).get("description", "")
bad = []
claims = [
    (r"agents/\s+#\s*Claude용\s*(\d+)\s*개", "README `agents/ # Claude용 N개 역할`", R, len(agents), "agents/*.md"),
    (r"roles/\s*계약\s*(\d+)\s*개", "README `roles/ 계약 N개`", R, len(roles), "codex .../roles/*.md"),
    (r"(\d+)\s+role agents", "plugin.json `N role agents`", D, len(agents), "agents/*.md"),
]
for pat, label, src, real, what in claims:
    m = re.search(pat, src)
    if not m:
        bad.append("%s 주장을 못 찾았다" % label); continue
    if int(m.group(1)) != real:
        bad.append("%s = %s 인데 %s 는 %d개" % (label, m.group(1), what, real))
m = re.search(r"codex/\s+#[^\n]*?스킬\s*(\d+)\s*개", R)
if not m:
    bad.append("README `codex/ # ... 스킬 N개` 주장을 못 찾았다")
else:
    n = int(m.group(1))
    if n != len(cx): bad.append("README `스킬 %d개` != codex/skills/ %d개 (%s)" % (n, len(cx), sorted(cx)))
    if n != len(cl): bad.append("README `스킬 %d개` != skills/ %d개 (%s)" % (n, len(cl), sorted(cl)))
if len(agents) != len(roles):
    bad.append("agents %d개 vs codex roles %d개" % (len(agents), len(roles)))
if bad:
    print("FAIL\tdev-pipeline 역할·스킬 개수 주장 (README·plugin.json)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tdev-pipeline 개수 주장 — 역할 %d · 역할계약 %d · 스킬 %d, 4곳 전부 일치"
          % (len(agents), len(roles), len(cl)))
PY

emit "dev-pipeline README 열거" <<'PY'
import os, re
L = open("dev-pipeline/README.md", encoding="utf-8").read().split("\n")
disk = {f[:-3] for f in os.listdir("dev-pipeline/agents") if f.endswith(".md")}
skdisk = {d for d in os.listdir("dev-pipeline/skills")
          if os.path.isfile(os.path.join("dev-pipeline/skills", d, "SKILL.md"))}
bad = []
try:
    i = next(k for k, l in enumerate(L) if re.match(r"^agents/\s", l))
except StopIteration:
    i = None
    bad.append("dev-pipeline/README.md 트리에 `agents/` 줄이 없다")
if i is not None:
    listed = []
    for l in L[i + 1:]:
        m = re.match(r"^  (\S+)\s+#", l)
        if not m: break
        listed.append(re.sub(r"\(\.md\)$", "", m.group(1)))
    if len(listed) != len(set(listed)):
        bad.append("README 트리에 중복 이름: %s" % listed)
    for n in sorted(set(listed) - disk): bad.append("README 트리가 `%s` 를 적는데 agents/%s.md 가 없다" % (n, n))
    for n in sorted(disk - set(listed)): bad.append("agents/%s.md 가 README 트리에 없다" % n)
tree = set(re.findall(r"^skills/([A-Za-z0-9._-]+)/SKILL\.md", "\n".join(L), re.M))
for n in sorted(tree - skdisk): bad.append("README 트리가 skills/%s/SKILL.md 를 적는데 없다" % n)
for n in sorted(skdisk - tree): bad.append("skills/%s/SKILL.md 가 README 트리에 없다" % n)
braces = re.findall(r"\.claude/agents/\{([^}]+)\}\.md", "\n".join(L))
if not braces:
    bad.append("README 에 `.claude/agents/{...}.md` 제거 로스터가 없다")
for b in braces:
    named = set(b.split(","))
    for n in sorted(disk - named): bad.append("README 제거 로스터에 에이전트 `%s` 가 빠졌다" % n)
    for n in sorted(named - disk): bad.append("README 제거 로스터에 `%s` 가 있는데 agents/%s.md 가 없다" % (n, n))
if bad:
    print("FAIL\tdev-pipeline README 열거 (구성 트리 · 제거 로스터) == 디스크\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tdev-pipeline README 열거 — 트리 에이전트 %d · 스킬 %d · 제거 로스터 %d곳 모두 디스크와 일치"
          % (len(disk), len(skdisk), len(braces)))
PY

emit "docs 인벤토리" <<'PY'
import glob, os, re, sys
if not os.path.isdir("docs"):
    print("ok\tdocs 인벤토리 — docs/ 없음(공개본), 검사 대상 아님"); sys.exit(0)
D = open("docs/README.md", encoding="utf-8").read()
R = open("README.md", encoding="utf-8").read()
bad = []
globs = re.findall(r"^-\s+`([A-Za-z0-9_]+)\*\.md`\s*\((\d+)\)", D, re.M)
# 글롭 항목뿐 아니라 단일 파일 항목(`이름.md` (1))도 인벤토리다. 글롭만 세면
# 파일 하나를 이름으로 올린 정상 문서가 "합계 불일치"로 빨개진다(오탐).
literals = re.findall(r"^-\s+`([A-Za-z0-9_.\-]+\.md)`\s*\((\d+)\)", D, re.M)
if not globs:
    bad.append("docs/README.md 에 '`prefix_*.md` (N)' 주장이 없다")
for pref, n in globs:
    real = len(glob.glob("docs/analysis/%s*.md" % pref))
    if int(n) != real:
        bad.append("docs/README.md `%s*.md` 는 %s 라 하는데 docs/analysis 에는 %d개" % (pref, n, real))
for name, n in literals:
    if not os.path.isfile("docs/analysis/%s" % name):
        bad.append("docs/README.md 가 없는 파일을 올림: docs/analysis/%s" % name)
    elif int(n) != 1:
        bad.append("단일 파일 항목의 개수는 1이어야 한다: %s (%s)" % (name, n))
ca = sum(int(n) for _, n in globs) + sum(int(n) for _, n in literals)
ra = len(glob.glob("docs/analysis/*.md"))
if globs and ca != ra:
    bad.append("docs/README.md glob 주장 합 %d != docs/analysis 파일 %d개" % (ca, ra))
rows = re.findall(r"^\|\s*\[[^\]]+\]\(reports/[^)]+\)", D, re.M)
rr = len(glob.glob("docs/reports/*.md"))
if len(rows) != rr:
    bad.append("docs/README.md reports 표 행 %d개 != docs/reports 파일 %d개" % (len(rows), rr))
m = re.search(r"리포트\s*(\d+)\s*건\s*\+\s*원천 분석\s*(\d+)\s*건", R)
if not m:
    bad.append("README.md 에 `리포트 N건 + 원천 분석 N건` 주장이 없다")
else:
    cr, cana = int(m.group(1)), int(m.group(2))
    if cr != rr:   bad.append("README.md 는 리포트 %d건이라 하는데 docs/reports 는 %d개" % (cr, rr))
    if cana != ra: bad.append("README.md 는 원천 분석 %d건이라 하는데 docs/analysis 는 %d개" % (cana, ra))
if bad:
    print("FAIL\tdocs 인벤토리 개수 (glob · reports 표 · 루트 README)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tdocs 인벤토리 — reports %d · analysis %d, glob/표/루트 README 전부 일치" % (rr, ra))
PY

emit "N개 헤딩" <<'PY'
# `## ... N개` 헤딩 바로 뒤 블록의 항목 수. 두 가지를 고쳤다:
#  - 뒤에 목록/표가 없으면(산문으로 풀어쓴 헤딩) 검증 대상이 아니다 — 실패로 세지 않는다.
#    "검증 불가"를 결함으로 보고하면 정상 문서가 빨개진다.
#  - 목록은 **같은 들여쓰기 레벨의 항목만** 센다. 하위 불릿은 항목이 아니다.
import glob, re
ITEM = re.compile(r"^(\s*)([-*]|\d+\.)\s+\S")
def block_size(L, i):
    j = i + 1
    while j < len(L) and not L[j].strip(): j += 1
    if j >= len(L): return None
    if L[j].lstrip().startswith("|"):
        k = j
        while k < len(L) and L[k].lstrip().startswith("|"): k += 1
        return (k - j) - 2          # 헤더 행 + --- 구분선 제외
    m = ITEM.match(L[j])
    if not m: return None
    base, k, n = len(m.group(1)), j, 0
    while k < len(L):
        mm = ITEM.match(L[k])
        if mm:
            ind = len(mm.group(1))
            if ind == base: n += 1
            elif ind < base: break
            k += 1; continue
        if not L[k].strip():
            nxt = k + 1
            while nxt < len(L) and not L[nxt].strip(): nxt += 1
            m2 = ITEM.match(L[nxt]) if nxt < len(L) else None
            if m2 and len(m2.group(1)) >= base: k = nxt; continue
            break
        if L[k][:1] in (" ", "\t"): k += 1; continue   # 항목에 딸린 들여쓴 본문
        break
    return n
bad, found, verified = [], 0, 0
for p in ["README.md"] + sorted(glob.glob("*/README.md")):
    L = open(p, encoding="utf-8").read().split("\n")
    for i, l in enumerate(L):
        m = re.match(r"^#{2,6}\s+.*?(\d+)\s*개(?:\s|$|—)", l)
        if not m: continue
        found += 1
        n = int(m.group(1)); size = block_size(L, i)
        if size is None:
            continue                # 목록/표가 아니면 이 체크의 관할이 아니다
        verified += 1
        if size != n:
            bad.append("%s:%d %r — 헤딩은 %d개라 하는데 뒤 블록은 %d개" % (p, i + 1, l.strip(), n, size))
if not found:
    bad.append("`## ... N개` 헤딩이 하나도 없다 — 이 체크가 지키던 주장이 사라졌다")
elif not verified:
    bad.append("`## ... N개` 헤딩 %d개가 전부 목록/표를 달고 있지 않다 — 대조할 대상이 없다" % found)
if bad:
    print("FAIL\t`## ... N개` 헤딩 == 바로 뒤 블록의 항목 수\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t`## ... N개` 헤딩 %d개 중 목록/표를 단 %d개 — 항목 수 일치" % (found, verified))
PY

emit "리뷰어 렌즈 수" <<'PY'
# 괄호 안이 "렌즈 열거"인지 판정한다. `correctness` 가 들어간 아무 괄호나 열거로 보면
# "(correctness 리뷰어는 테스트 파일을 보지 않는다)" 같은 설명문이 열거로 오인된다.
# 열거의 형태: 구분자로 갈라 2개 이상, 각 항목이 공백 없는 소문자 슬러그.
import re
FILES = ["README.md", ".claude-plugin/marketplace.json", "dev-pipeline/README.md",
         "dev-pipeline/.claude-plugin/plugin.json", "dev-pipeline/skills/dev-pipeline/SKILL.md",
         "dev-pipeline/codex/skills/dev-pipeline/SKILL.md",
         "dev-pipeline/commands/adv-review.md", "dev-pipeline/codex/prompts/adv-review.md"]
WORD = {"two": 2, "three": 3, "four": 4, "five": 5}
SLUG = re.compile(r"[a-z][a-z-]*$")
lists, nums, bad = [], [], []
for p in FILES:
    t = open(p, encoding="utf-8").read()
    for g in re.findall(r"\(([^()]*correctness[^()]*)\)", t):
        g = g.split("—")[-1].split(":")[-1]
        items = tuple(sorted(x.strip() for x in re.split(r"[/,·]", g) if x.strip()))
        if len(items) < 2 or not all(SLUG.fullmatch(x) for x in items):
            continue                       # 열거가 아니라 설명 문장
        lists.append((p, items))
    for m in re.finditer(r"(\w+)\s+parallel reviewers", t):
        w = m.group(1).lower()
        nums.append((p, WORD.get(w, int(w) if w.isdigit() else None)))
    for m in re.finditer(r"리뷰어\s*(\d+)\s*종", t): nums.append((p, int(m.group(1))))
    for m in re.finditer(r"기본\s*(\d+)\s*[—-]\s*correctness", t): nums.append((p, int(m.group(1))))
if not lists: bad.append("리뷰어 렌즈 열거를 하나도 못 찾았다")
if not nums:  bad.append("리뷰어 개수 주장을 하나도 못 찾았다")
if lists and len({i for _, i in lists}) != 1:
    for p, i in lists: bad.append("렌즈 열거 불일치: %s → %s" % (p, list(i)))
if lists:
    size = len(lists[0][1])
    for p, n in nums:
        if n is None: bad.append("%s: 리뷰어 개수 단어를 파싱 못 했다" % p)
        elif n != size:
            bad.append("%s: 리뷰어 %d명이라 주장하는데 열거는 %d개 %s" % (p, n, size, list(lists[0][1])))
if bad:
    print("FAIL\t리뷰어 렌즈 개수 주장 == 열거 (8개 문서)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t리뷰어 렌즈 — 열거 %d곳 + 수치 주장 %d곳 전부 %d개 %s"
          % (len(lists), len(nums), len(lists[0][1]), list(lists[0][1])))
PY

emit "페이즈 범위 주장" <<'PY'
import re
SKILLS = ["dev-pipeline/skills/dev-pipeline/SKILL.md",
          "dev-pipeline/codex/skills/dev-pipeline/SKILL.md"]
CLAIMS = ["dev-pipeline/README.md", "dev-pipeline/PARITY.md"]
bad, real = [], {}
for p in SKILLS:
    real[p] = {float(m) for m in re.findall(r"^##\s+(\d+(?:\.\d+)?)[.\s]",
                                            open(p, encoding="utf-8").read(), re.M)}
    if not real[p]: bad.append("%s 에 번호 붙은 페이즈 헤딩이 없다" % p)
# `0~7 + 1.5 계획리뷰` 또는 `0~7 + 1.5 계획리뷰 · 2.5 ...` — 소수 페이즈는 1개 이상.
# 꼬리는 닫는 괄호·표 구분자·긴 줄표(부연 설명 시작)·줄 끝에서 끊는다. 버전 문자열(3.0.0)의 일부는 페이즈로 읽지 않는다.
pat = re.compile(r"(\d+)\s*[~–—-]\s*(\d+)\s*\+\s*(\d+\.\d+[^)|\n—]*)")
DEC = re.compile(r"(?<![\d.])\d+\.\d+(?![\d.])")
claims = []
for p in CLAIMS:
    before = len(claims)
    for m in pat.finditer(open(p, encoding="utf-8").read()):
        lo, hi = int(m.group(1)), int(m.group(2))
        claims.append((p, m.group(0).strip(),
                       set(range(lo, hi + 1)) | {float(x) for x in DEC.findall(m.group(3))}))
    if len(claims) == before:
        bad.append("%s 에 `0~7 + 1.5 ...` 형태의 페이즈 범위 주장이 없다 (표기를 바꾸면 대조에서 빠진다)" % p)
for p, txt, cs in claims:
    cs = {float(x) for x in cs}
    for sp, rs in real.items():
        if cs != rs:
            bad.append("%s 의 %r → %s ; %s 의 실제 페이즈는 %s"
                       % (p, txt, sorted(cs), sp, sorted(rs)))
if bad:
    print("FAIL\t선언된 페이즈 범위 == 두 SKILL.md 의 실제 페이즈 집합\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t페이즈 범위 주장 %d곳 == 양 타깃 SKILL.md 의 페이즈 %s" % (len(claims), sorted(claims[0][2])))
PY


echo "== 플러그인 산출물 구조 =="

emit "에이전트 frontmatter" <<'PY'
import glob, os, re
# effort 허용값 선언은 README 튜닝 노브 절에 있다 (4.0.0 이전에는 헌법에 있었다).
C = "dev-pipeline/README.md"
# `|` 가 있는 선언만 enum 이다 — `effort: xhigh` 같은 예시 한 개를 enum 으로 읽지 않는다.
m = re.search(r"`effort:\s*([a-z]+(?:\|[a-z]+)+)`", open(C, encoding="utf-8").read())
bad = []
EFFORT = set(m.group(1).split("|")) if m else set()
if not EFFORT:
    bad.append("%s 에 `effort: a|b|c` enum 선언이 없다 (비교 기준이 없음)" % C)
def fm(p):
    L = open(p, encoding="utf-8").read().split("\n")
    if not L or L[0].strip() != "---": return None, "여는 --- 가 없다"
    try: end = L[1:].index("---") + 1
    except ValueError: return None, "닫는 --- 가 없다"
    d, k = {}, None
    for ln in L[1:end]:
        mm = re.match(r"^([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)$", ln)
        if mm: k = mm.group(1); d[k] = mm.group(2).strip()
        elif k and ln[:1] in (" ", "\t"):
            s = ln.strip()
            if s.startswith("- "):        # YAML 블록 리스트 → 콤마 표기로 정규화
                d[k] = (d[k] + ", " if d[k] else "") + s[2:].strip()
            else:
                d[k] = (d[k] + " " + s).strip()
    return d, None
files = sorted(glob.glob("dev-pipeline/agents/*.md") + glob.glob("token-wise/agents/*.md"))
if not files: bad.append("에이전트 정의 파일이 하나도 없다")
for p in files:
    stem = os.path.basename(p)[:-3]
    d, err = fm(p)
    if err: bad.append("%s: %s" % (p, err)); continue
    for k in ("name", "description", "tools", "model"):
        if not d.get(k): bad.append("%s: '%s' 키가 비었거나 없다" % (p, k))
    if d.get("name") != stem:
        bad.append("%s: name '%s' != 파일명 '%s'" % (p, d.get("name"), stem))
    e = d.get("effort")
    if EFFORT and e is not None and e not in EFFORT:
        bad.append("%s: effort '%s' 가 %s 선언 enum %s 밖" % (p, e, C, sorted(EFFORT)))
    if p.startswith("dev-pipeline/agents") and e is None:
        bad.append("%s: dev-pipeline 에이전트인데 effort 핀이 없다 (%s 가 요구)" % (p, C))
if bad:
    print("FAIL\t에이전트 frontmatter 구조 (name==파일명 · 필수 키 · effort enum)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t에이전트 %d개 frontmatter — name==파일명, 필수 키, effort ∈ %s" % (len(files), sorted(EFFORT)))
PY

emit "read-only 에이전트 도구" <<'PY'
# read-only 선언은 **frontmatter description(계약 선언문)** 에서만 읽는다.
# 본문 아무 데나 있는 "read-only" 를 근거로 삼으면, 구현자 계약이 "이 마운트는
# read-only 다" 라고 적는 순간 구현자가 read-only 리뷰어로 분류돼 Edit/Write 를
# 가졌다고 빨개진다. tools 는 `A, B` 표기와 YAML 블록 리스트 둘 다 파싱한다 —
# 블록 리스트를 못 읽으면 이 체크는 조용히 무력화된다.
import glob, re
WRITE = {"Write", "Edit", "MultiEdit", "NotebookEdit"}
RO = re.compile(r"read-only|never edits? (any )?files?|never edit any file", re.I)
def fm(p):
    L = open(p, encoding="utf-8").read().split("\n")
    if not L or L[0].strip() != "---": return None, "frontmatter 여는 --- 가 없다"
    try: end = L[1:].index("---") + 1
    except ValueError: return None, "frontmatter 가 안 닫힘"
    d, k = {}, None
    for ln in L[1:end]:
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)$", ln)
        if m: k = m.group(1); d[k] = m.group(2).strip()
        elif k and ln[:1] in (" ", "\t"):
            s = ln.strip()
            if s.startswith("- "): d[k] = (d[k] + ", " if d[k] else "") + s[2:].strip()
            else: d[k] = (d[k] + " " + s).strip()
    return d, None
bad, n, total = [], 0, 0
for p in sorted(glob.glob("dev-pipeline/agents/*.md") + glob.glob("token-wise/agents/*.md")):
    total += 1
    d, err = fm(p)
    if err: bad.append("%s: %s" % (p, err)); continue
    if not RO.search(d.get("description", "")): continue
    n += 1
    raw = d.get("tools")
    if raw is None or not raw.strip():
        bad.append("%s: read-only 선언인데 tools 키를 읽지 못했다 (없거나 빈 값)" % p); continue
    hit = sorted({t.strip() for t in raw.split(",")} & WRITE)
    if hit:
        bad.append("%s: description 이 read-only 라 선언하는데 tools 가 %s 를 준다" % (p, hit))
if total == 0:
    bad.append("에이전트 정의 파일이 하나도 없다")
elif n == 0:
    bad.append("description 에 read-only 를 선언한 에이전트가 하나도 없다 — 스캐너가 못 잡았다")
if bad:
    print("FAIL\tread-only 선언 에이전트는 쓰기 도구를 갖지 않는다\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tread-only 에이전트 %d개(전체 %d) — 쓰기 도구 grant 0" % (n, total))
PY

emit "SKILL.md name" <<'PY'
import os, re
bad, n = [], 0
for dp, dn, fn in os.walk("."):
    dn[:] = [d for d in dn if d not in (".git", "__pycache__", "node_modules")]
    if "SKILL.md" not in fn: continue
    p = os.path.join(dp, "SKILL.md"); n += 1
    L = open(p, encoding="utf-8").read().split("\n")
    if not L or L[0].strip() != "---": bad.append("%s: frontmatter 없음" % p); continue
    try: end = L[1:].index("---") + 1
    except ValueError: bad.append("%s: frontmatter 가 안 닫힘" % p); continue
    d, k = {}, None
    for ln in L[1:end]:
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)$", ln)
        if m: k = m.group(1); d[k] = m.group(2).strip()
        elif k and ln[:1] in (" ", "\t"): d[k] += " " + ln.strip()
    if not d.get("description"): bad.append("%s: description 이 비었거나 없다" % p)
    want = os.path.basename(os.path.abspath(dp))
    if d.get("name") != want:
        bad.append("%s: name '%s' != 디렉토리명 '%s'" % (p, d.get("name"), want))
if not n: bad.append("SKILL.md 가 하나도 없다")
if bad:
    print("FAIL\tSKILL.md 의 name == 디렉토리명 (+ description 존재)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\tSKILL.md %d개 — name == 디렉토리명, description 존재" % n)
PY

emit "JSON 파싱" <<'PY'
import json, os
bad, n = [], 0
for dp, dn, fn in os.walk("."):
    dn[:] = [d for d in dn if d not in (".git", "__pycache__", "node_modules")]
    for f in fn:
        if not f.endswith(".json"): continue
        p = os.path.join(dp, f); n += 1
        try: json.load(open(p, encoding="utf-8"))
        except Exception as e: bad.append("%s: %s" % (p, e))
if not n: bad.append(".json 파일이 하나도 없다")
if bad:
    print("FAIL\t모든 .json 이 파싱된다\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t.json %d개 전부 파싱" % n)
PY

emit "hooks.json 구조" <<'PY'
import glob, json
bad, n = [], 0
files = sorted(glob.glob("*/hooks/hooks.json"))
if not files: bad.append("*/hooks/hooks.json 이 없다")
for p in files:
    d = json.load(open(p, encoding="utf-8"))
    h = d.get("hooks")
    if not isinstance(h, dict) or not h:
        bad.append("%s: 'hooks' 객체가 없거나 비었다" % p); continue
    for ev, entries in h.items():
        n += 1
        if not isinstance(entries, list) or not entries:
            bad.append("%s: '%s' 가 비어 있지 않은 리스트가 아니다" % (p, ev)); continue
        for e in entries:
            if "matcher" in e and (not isinstance(e["matcher"], str) or not e["matcher"].strip()):
                bad.append("%s: '%s' 의 matcher 가 비어 있지 않은 문자열이 아니다" % (p, ev))
            hs = e.get("hooks")
            if not isinstance(hs, list) or not hs:
                bad.append("%s: '%s' 항목에 hooks[] 가 없다" % (p, ev)); continue
            for x in hs:
                if not str(x.get("type", "")).strip():
                    bad.append("%s: '%s' 훅에 type 이 없다" % (p, ev))
                if x.get("type") == "command" and not str(x.get("command", "")).strip():
                    bad.append("%s: '%s' 의 command 훅에 command 문자열이 비었다" % (p, ev))
if bad:
    print("FAIL\thooks.json 구조 (이벤트 블록 · hooks[] · command)\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\thooks.json %d개 · 이벤트 블록 %d개 구조 정상" % (len(files), n))
PY

emit "python 컴파일" <<'PY'
import os, py_compile, tempfile
bad, n = [], 0
out = tempfile.mkdtemp()
for dp, dn, fn in os.walk("."):
    dn[:] = [d for d in dn if d not in (".git", "__pycache__", "node_modules")]
    for f in fn:
        if not f.endswith(".py"): continue
        p = os.path.join(dp, f); n += 1
        try: py_compile.compile(p, cfile=os.path.join(out, "o.pyc"), doraise=True)
        except Exception as e: bad.append("%s: %s" % (p, e))
if not n: bad.append(".py 파일이 하나도 없다")
if bad:
    print("FAIL\t모든 .py 가 컴파일된다\t%s" % bad[0])
    for b in bad[1:]: print("+\t%s" % b)
else:
    print("ok\t.py %d개 전부 컴파일" % n)
PY

# 셸 스크립트 파싱 (bash -n) — *.sh + 확장자 없는 git 훅
shbad=""; shn=0
while IFS= read -r f; do
  shn=$((shn+1))
  err="$(bash -n "$f" 2>&1)" || shbad="${shbad}${shbad:+; }$f: ${err%%$'\n'*}"
done < <(find . -path ./.git -prune -o \( -name '*.sh' -o -path './guardrails/git-hooks/*' \) -type f -print | sort)
if [ "$shn" -eq 0 ]; then
  mark FAIL "모든 셸 스크립트가 bash -n 을 통과한다" "셸 스크립트를 하나도 못 찾았다"
elif [ -n "$shbad" ]; then
  mark FAIL "모든 셸 스크립트가 bash -n 을 통과한다" "$shbad"
else
  mark ok "셸 스크립트 ${shn}개 전부 bash -n 통과" ""
fi

# .gitignore 가 매칭하는 파일이 인덱스에 추적돼 있으면 플러그인 페이로드에 실려 나간다.
# --exclude-per-directory=.gitignore 는 워킹트리의 .gitignore 만 본다 —
# --exclude-standard 는 core.excludesFile(~/.config/git/ignore)과 .git/info/exclude 까지
# 먹어서 같은 트리가 머신마다 다른 판정을 냈다 (규칙 3 위반).
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  mark FAIL ".gitignore 대상이 추적되지 않는다" "git 워킹트리가 아니라 인덱스를 볼 수 없다"
else
  ignored="$(git -c core.excludesFile=/dev/null ls-files --cached --ignored --exclude-per-directory=.gitignore 2>/dev/null)"
  if [ -n "$ignored" ]; then
    mark FAIL ".gitignore 대상이 추적되지 않는다" "인덱스에 추적 중: $(printf '%s' "$ignored" | tr '\n' ' ')"
  else
    mark ok ".gitignore 가 매칭하는 추적 파일 없음" ""
  fi
fi

echo "== 계약 계층 (에이전트 ↔ 파이프라인 ↔ 근거) =="

emit "파이썬 스크립트가 최저 지원 버전에서 컴파일된다" <<'PY'
# 실제 사고: f-string 표현식 안의 백슬래시(PEP 701)는 3.12+ 전용 문법이라 macOS 시스템
# 파이썬(3.9)에서 SyntaxError 였다. 훅이 로드에 실패하면 python3 가 rc!=0 로 죽고
# PreToolUse 는 그걸 **차단**으로 해석한다 — 모든 Bash/Write/Edit 이 막혀 세션이 통째로
# 못 쓰게 된다. 폭발 반경이 가장 큰 클래스라 문법 하나만 보는 체크를 따로 둔다.
#
# 판정은 "이 머신에 있는 가장 낮은 python3" 로 실제 컴파일해서 한다. 버전을 하드코딩하지
# 않는다(규칙 1·3) — 낮은 인터프리터가 없으면 소스 스캔으로 강등하고 그 사실을 밝힌다.
import glob, os, re, subprocess, sys
bad = []
# 훅이 폭발 반경 1위지만, 사용자가 직접 돌리는 도구도 같은 문법 함정에 빠진다.
# 비용이 0 이므로 레포의 모든 파이썬을 본다.
scripts = sorted(glob.glob("*/hooks/scripts/*.py") + glob.glob("*/tools/*.py"))
if not scripts:
    bad.append("파이썬 스크립트를 하나도 찾지 못했다")

cands = []
for c in ("/usr/bin/python3", "/usr/local/bin/python3", "/opt/homebrew/bin/python3"):
    if os.path.isfile(c):
        cands.append(c)
def ver(exe):
    try:
        out = subprocess.run([exe, "-c", "import sys;print('%d.%d' % sys.version_info[:2])"],
                             capture_output=True, text=True, timeout=10)
        return tuple(int(x) for x in out.stdout.strip().split(".")) if out.returncode == 0 else None
    except Exception:
        return None
here = tuple(sys.version_info[:2])
lowest, lowest_v = None, here
for c in cands:
    v = ver(c)
    if v and v < lowest_v:
        lowest, lowest_v = c, v

if lowest:
    for f in scripts:
        r = subprocess.run([lowest, "-m", "py_compile", f], capture_output=True, text=True, timeout=30)
        if r.returncode != 0:
            first = (r.stderr.strip().split("\n") or [""])[-1]
            bad.append("%s 가 python %d.%d 에서 컴파일 실패: %s" % (f, lowest_v[0], lowest_v[1], first[:120]))
    label = "python %d.%d 실컴파일" % lowest_v
else:
    # 낮은 인터프리터가 없는 머신 — 3.12+ 전용 문법을 소스에서 직접 찾는다.
    for f in scripts:
        for i, line in enumerate(open(f, encoding="utf-8").read().split("\n"), 1):
            for m in re.finditer(r'f(["\'])', line):
                q, depth, expr = m.group(1), 0, ""
                for ch in line[m.end():]:
                    if ch == "{":
                        depth += 1; continue
                    if ch == "}":
                        depth -= 1; continue
                    if depth > 0:
                        expr += ch
                if "\\" in expr or q in expr:
                    bad.append("%s:%d f-string 표현식에 백슬래시/동일 따옴표 — 3.12 미만 SyntaxError" % (f, i))
    label = "소스 스캔(낮은 인터프리터 없음)"

if bad:
    print("FAIL\t파이썬 스크립트 최저 버전 컴파일\t%s" % bad[0])
    for b in bad[1:]:
        print("+\t%s" % b)
else:
    print("ok\t파이썬 스크립트 %d개 — %s 통과" % (len(scripts), label))
PY

emit "역할 계약이 요구하는 입력을 디스패치 페이즈가 준다" <<'PY'
# C3 사고: plan-auditor 의 check D 는 "implementer 와 reviewer 의 보고" 를 대조하라고
# 요구하는데, 페이즈 5 페이로드에는 reviewer 보고만 있었다 — 요구된 검사의 절반이
# 명세대로는 실행 불가였다. 역할 이름은 닫힌 집합이라 기계 판정이 된다.
import glob, os, re
bad, checked = [], 0
agents = {os.path.basename(f)[:-3] for f in glob.glob("dev-pipeline/agents/*.md")}
SKILLS = {
    "claude": "dev-pipeline/skills/dev-pipeline/SKILL.md",
    "codex": "dev-pipeline/codex/skills/dev-pipeline/SKILL.md",
}
# 역할 계약이 "입력으로 받는다"고 선언한 다른 역할의 산출물
INPUT_RE = re.compile(r"^(?:You receive|Input payload|.*Input payload)[:：](.*)$", re.M | re.I)
for contract in sorted(glob.glob("dev-pipeline/agents/*.md")):
    name = os.path.basename(contract)[:-3]
    text = open(contract, encoding="utf-8").read()
    # 계약이 이름을 대는 다른 역할들 (자기 자신 제외)
    needs = {a for a in agents if a != name and re.search(r"\b%s\b" % re.escape(a), text)}
    # 보고를 입력으로 요구하는 경우만 — "<role>'s report" / "<role> reports" 형태
    # "the implementer's and reviewer's reports" 처럼 사이에 다른 역할이 끼는 형태가
    # 실제 문장이다. 이름 뒤 짧은 창 안에 report(s) 가 오면 입력 요구로 본다.
    needs = {a for a in needs
             if re.search(r"%s[^.\n]{0,60}\breports?\b" % re.escape(a), text, re.I)}
    if not needs:
        continue
    for target, skill in SKILLS.items():
        if not os.path.isfile(skill):
            bad.append("%s 가 없다" % skill); continue
        sk = open(skill, encoding="utf-8").read()
        # 그 역할을 디스패치하는 줄(= 페이로드를 적는 줄)
        lines = [ln for ln in sk.split("\n")
                 if re.search(r"\b%s\b" % re.escape(name), ln)
                 and re.search(r"payload|Dispatch|Spawn", ln, re.I)]
        if not lines:
            continue
        checked += 1
        # 페이로드 선언부만 본다. 줄 전체를 보면 뒤따르는 설명문에 이름이 한 번만 나와도
        # 통과해 버린다 — 실제로 그 형태로 변이 테스트를 통과시켰다.
        payload = " ".join(re.split(r"(?<=[.。])\s", ln.split("Payload:", 1)[-1], maxsplit=1)[0] for ln in lines)
        for need in sorted(needs):
            if not re.search(r"\b%s\b" % re.escape(need), payload, re.I):
                bad.append("%s[%s]: %s 계약이 '%s 보고'를 입력으로 요구하는데 디스패치 페이로드에 없다"
                           % (skill, target, name, need))
if checked == 0:
    bad.append("입력 요구를 선언한 역할 계약을 하나도 찾지 못했다 (체크가 무의미해졌다)")
if bad:
    print("FAIL\t역할 계약 입력 == 디스패치 페이로드\t%s" % bad[0])
    for b in bad[1:]:
        print("+\t%s" % b)
else:
    print("ok\t역할 계약이 요구하는 타 역할 보고 %d건 — 디스패치 페이로드가 전부 공급" % checked)
PY

emit "역할 계약이 강제하는 보고 필드를 소비하는 곳이 있다" <<'PY'
# 자기보고 규칙이 장식이 되는 전형: 필드를 내라고 강제해 놓고 아무도 안 읽는다.
# 최소한 "그 필드를 요구한 쪽 말고 다른 파일이 그 이름을 언급한다"는 것은 기계 판정이 된다.
import glob, os, re
bad, checked = [], 0
FIELD_RE = re.compile(r"^([A-Z][A-Z /-]{3,})\s*:", re.M)
NOISE = {"TASK", "SDD", "TESTS", "OWNED FILES", "CONVENTIONS", "ROLE", "STATUS",
         "FILES", "NOTES", "LENS", "FROZEN SIGNATURES"}
# F1(실측): 소비자 목록에 codex **역할 계약 미러**가 섞여 있으면, 양쪽에 같이 쓴 필드는
# 자기 쌍둥이가 "소비"한 것으로 읽혀 체크가 영구히 초록이 된다. PARITY 가 미러링을
# 의무화하므로 실제 결함(장식 필드 신설)은 항상 양쪽에 써지고 → 절대 안 잡힌다.
# 소비자는 파이프라인·커맨드·헌법이어야 하며 역할 계약은 소비자가 아니다.
consumers = []
for pat in ("dev-pipeline/skills/**/*.md", "dev-pipeline/commands/*.md",
            "dev-pipeline/hooks/*.md", "dev-pipeline/codex/skills/**/*.md",
            "dev-pipeline/codex/prompts/*.md", "dev-pipeline/codex/AGENTS.md"):
    consumers.extend(glob.glob(pat, recursive=True))
consumers = [f for f in consumers if "/roles/" not in f]
corpus = {f: open(f, encoding="utf-8").read() for f in consumers if os.path.isfile(f)}
if not corpus:
    bad.append("소비자 파일을 하나도 못 찾았다")
for contract in sorted(glob.glob("dev-pipeline/agents/*.md")):
    text = open(contract, encoding="utf-8").read()
    blocks = re.findall(r"```\n(.*?)```", text, re.S)
    fields = set()
    for b in blocks:
        for m in FIELD_RE.finditer(b):
            f = m.group(1).strip()
            if f not in NOISE and len(f) >= 5:
                fields.add(f)
    for f in sorted(fields):
        checked += 1
        # 파이프라인 산문은 소문자로 부른다("conformance PASS", "CONFIRMED findings").
        # 대소문자를 구분하면 실제로 소비되는 필드를 장식으로 오판한다.
        if not any(f.lower() in body.lower() for body in corpus.values()):
            bad.append("%s 가 보고 필드 '%s' 를 강제하는데 파이프라인·커맨드 어디서도 언급되지 않는다"
                       % (contract, f))
if checked == 0:
    bad.append("역할 계약에서 보고 필드를 하나도 추출하지 못했다 (체크가 무의미해졌다)")
if bad:
    print("FAIL\t보고 필드 == 소비처 존재\t%s" % bad[0])
    for b in bad[1:]:
        print("+\t%s" % b)
else:
    print("ok\t역할 계약의 강제 보고 필드 %d개 — 전부 소비처가 있다" % checked)
PY

emit "페이즈 상호참조가 해석된다" <<'PY'
# /adv-review 에 단계를 하나 끼워 넣었을 때 뒤 단계 번호가 전부 밀렸다. 문서 안의
# "phase N" / "페이즈 N" 참조가 실재하는 페이즈를 가리키는지 기계로 확인한다.
import glob, os, re
bad, checked = [], 0
TARGETS = {
    "dev-pipeline/skills/dev-pipeline/SKILL.md": "dev-pipeline/skills/dev-pipeline/SKILL.md",
    "dev-pipeline/codex/skills/dev-pipeline/SKILL.md": "dev-pipeline/codex/skills/dev-pipeline/SKILL.md",
}
# 역할 계약은 어느 타깃 SKILL 을 가리키는지 파일 위치로 정한다
for f in glob.glob("dev-pipeline/agents/*.md"):
    TARGETS[f] = "dev-pipeline/skills/dev-pipeline/SKILL.md"
for f in glob.glob("dev-pipeline/codex/skills/dev-pipeline/roles/*.md"):
    TARGETS[f] = "dev-pipeline/codex/skills/dev-pipeline/SKILL.md"
phases_cache = {}
def phases_of(skill):
    if skill not in phases_cache:
        txt = open(skill, encoding="utf-8").read()
        phases_cache[skill] = {m.group(1) for m in re.finditer(r"^##\s*([0-9]+(?:\.[0-9]+)?)\.?\s", txt, re.M)}
    return phases_cache[skill]
REF_RE = re.compile(r"(?:phase|페이즈)\s*([0-9]+(?:\.[0-9]+)?)", re.I)
for src, skill in sorted(TARGETS.items()):
    if not os.path.isfile(src) or not os.path.isfile(skill):
        bad.append("%s 또는 %s 가 없다" % (src, skill)); continue
    known = phases_of(skill)
    if not known:
        bad.append("%s 에서 페이즈 헤딩을 하나도 못 읽었다" % skill); continue
    for m in REF_RE.finditer(open(src, encoding="utf-8").read()):
        checked += 1
        if m.group(1) not in known:
            bad.append("%s 가 존재하지 않는 페이즈 %s 를 참조한다 (%s 의 페이즈: %s)"
                       % (src, m.group(1), skill, ",".join(sorted(known))))
if checked == 0:
    bad.append("페이즈 참조를 하나도 찾지 못했다 (체크가 무의미해졌다)")
if bad:
    print("FAIL\t페이즈 상호참조 해석\t%s" % bad[0])
    for b in bad[1:]:
        print("+\t%s" % b)
else:
    print("ok\t페이즈 참조 %d건 전부 실재 페이즈를 가리킨다" % checked)
PY

emit "측정을 주장하는 문장이 인용처를 갖는다" <<'PY'
# C8 사고: "Measured on 6 design agents: 51 claims…" 처럼 수치를 단 주장이 docs/ 어디에도
# 없었다. 레포 자신의 규칙(인용처를 못 찾는 주장은 초안이 아니라 환각)을 스스로에게 적용한다.
import glob, os, re
bad, checked = [], 0
CLAIM_RE = re.compile(r"^.*(?:\bMeasured\b|측정 근거|실측).*$", re.M)
PATH_RE = re.compile(r"`([A-Za-z0-9_./\-]+\.(?:md|py|sh|json))`|\]\(([^)]+\.md)\)")
# 측정 '결과'의 형태만 대상으로 한다: 비율(n/m) · 퍼센트 · "n of m".
# "≥ HIGH 1건 / 총 3건" 같은 **지시문의 임계값**을 측정 주장으로 오인하면 오탐이 된다.
NUM_RE = re.compile(r"\b\d+\s*/\s*\d+\b|\b\d+(?:\.\d+)?\s*%|\b\d+\s+of\s+\d+\b")
files = []
# README 를 포함한다 — 4.0.0 에서 측정 근거 문단을 헌법·스킬에서 README 로 옮겼다.
for pat in ("dev-pipeline/agents/*.md", "dev-pipeline/skills/**/*.md",
            "dev-pipeline/hooks/*.md", "dev-pipeline/codex/**/*.md",
            "dev-pipeline/README.md", "guardrails/hooks/scripts/*.py"):
    files.extend(glob.glob(pat, recursive=True))
for f in sorted(set(files)):
    if not os.path.isfile(f):
        continue
    base = os.path.dirname(f)
    for line in CLAIM_RE.findall(open(f, encoding="utf-8").read()):
        if not NUM_RE.search(line):
            continue          # 수치 없는 서술은 대상 아님
        checked += 1
        cites = [g for m in PATH_RE.finditer(line) for g in m.groups() if g]
        if not cites:
            bad.append("%s: 수치를 든 측정 주장에 인용처가 없다 — %s"
                       % (f, line.strip()[:110]))
            continue
        for c in cites:
            cand = c if os.path.isabs(c) else os.path.normpath(os.path.join(base, c))
            if not os.path.exists(cand) and not os.path.exists(c):
                bad.append("%s: 인용한 경로가 없다 — %s" % (f, c))
if checked == 0:
    bad.append("수치를 든 측정 주장을 하나도 찾지 못했다 (체크가 무의미해졌다)")
if bad:
    print("FAIL\t측정 주장 == 인용처 실재\t%s" % bad[0])
    for b in bad[1:]:
        print("+\t%s" % b)
else:
    print("ok\t수치를 든 측정 주장 %d건 — 전부 실재하는 인용처를 갖는다" % checked)
PY

echo
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
