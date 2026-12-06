#!/usr/bin/env python3
"""서브에이전트 디스패치 비용 집계기 — transcript 실측에서 agentType별 비용 구조를 낸다.

왜 스크립트인가: 이것은 판단이 아니라 결정적 집계다. 스킬·프롬프트로 만들면
매 호출 컨텍스트에 얹히는데(token-wise 의 존재 이유와 정면 충돌) 모델이 할 일이
하나도 없다. 그래서 도구로 고정한다.

비용 모델(실측 확립): 서브에이전트 1회 디스패치의 비용은
    Σ(각 어시스턴트 턴의 프롬프트 크기)
이다. 프롬프트 크기 = input_tokens + cache_read_input_tokens + cache_creation_input_tokens.
캐시 읽기가 지배하므로 "컨텍스트 크기 × 턴 수" 구조이고, 컨텍스트가 턴마다 자라기
때문에 총비용은 턴 수에 초선형으로 붙는다. 그 지수를 log-log 회귀로 추정해 함께 낸다.

읽기 전용이다. transcript 를 수정하지 않는다.

사용:
    python3 agent-cost.py                          # 전 프로필·전 프로젝트
    python3 agent-cost.py --project '*my-project*'   # 프로젝트 디렉토리명 글롭(반복 가능)
    python3 agent-cost.py --agent-type dev-pipeline:implementer --detail
    python3 agent-cost.py --since 2026-07-20 --json
"""
import argparse
import fnmatch
import glob
import json
import math
import os
import statistics
import sys

RECON = {"Read", "Grep", "Glob"}
SHELL = {"Bash", "PowerShell"}
WRITE = {"Edit", "Write", "NotebookEdit"}


def token_fields(usage):
    """프롬프트 크기와 출력 크기를 뽑는다. 키가 없으면 0 — 예외를 던지지 않는다."""
    if not isinstance(usage, dict):
        return 0, 0
    prompt = (
        (usage.get("input_tokens") or 0)
        + (usage.get("cache_read_input_tokens") or 0)
        + (usage.get("cache_creation_input_tokens") or 0)
    )
    return prompt, (usage.get("output_tokens") or 0)


def scan_dispatch(jsonl_path):
    """한 디스패치의 transcript 에서 턴수·프롬프트합·출력합·도구구성·컨텍스트 곡선을 낸다.

    파싱 불가 줄은 건너뛴다 — transcript 는 우리 소유가 아니고 형식이 바뀔 수 있다.

    한 응답 = 한 턴으로 접는다. 하니스는 하나의 API 응답을 블록별로 쪼개 여러 JSONL
    항목으로 기록하고(thinking 따로, tool_use 마다 따로) `usage` 를 항목마다 그대로
    복제한다. 항목 단위로 세면 같은 과금을 2~3번 더한다 — 실측에서 implementer
    항목 7769개가 실제 응답 4113개였고 중복 합산분이 411M 이었다. 그래서 `message.id`
    로 접는다. `tool_use` 블록은 항목마다 서로 다른 실제 호출이므로 전부 센다(단
    `tool_use.id` 로 중복을 막는다).

    프롬프트 필드는 쪼개진 항목마다 같은 값이 복제되지만 `output_tokens` 는 다르다 —
    마지막 항목이 그 응답의 누계다(실측 예: 한 응답의 항목들이 35·35·262). 그래서
    프롬프트는 첫 항목에서 한 번 취하고 출력은 같은 id 안에서 최대값을 취한다.
    """
    turns = 0
    prompt_sum = 0
    outputs = {}
    ctx = []
    tools = {"recon": 0, "shell": 0, "write": 0, "other": 0}
    tool_names = {}
    seen_msg = set()
    seen_tool = set()
    try:
        fh = open(jsonl_path, errors="ignore")
    except OSError:
        return None
    with fh:
        for lineno, line in enumerate(fh):
            try:
                rec = json.loads(line)
            except (ValueError, TypeError):
                continue
            msg = rec.get("message")
            if not isinstance(msg, dict):
                continue
            prompt, out = token_fields(msg.get("usage"))
            # id 가 없는 항목은 접을 근거가 없다 — 줄 번호로 고유화해 누락시키지 않는다.
            msg_key = msg.get("id") or "__noid_%d" % lineno
            if rec.get("type") == "assistant" and prompt:
                if msg_key not in seen_msg:
                    seen_msg.add(msg_key)
                    turns += 1
                    prompt_sum += prompt
                    ctx.append(prompt)
                outputs[msg_key] = max(outputs.get(msg_key, 0), out)
            content = msg.get("content")
            if isinstance(content, list):
                for block in content:
                    if not isinstance(block, dict) or block.get("type") != "tool_use":
                        continue
                    tool_key = block.get("id")
                    if tool_key:
                        if tool_key in seen_tool:
                            continue
                        seen_tool.add(tool_key)
                    name = block.get("name") or "?"
                    tool_names[name] = tool_names.get(name, 0) + 1
                    if name in RECON:
                        tools["recon"] += 1
                    elif name in SHELL:
                        tools["shell"] += 1
                    elif name in WRITE:
                        tools["write"] += 1
                    else:
                        tools["other"] += 1
    if turns == 0:
        return None
    return {
        "turns": turns,
        "cost": prompt_sum,
        "output": sum(outputs.values()),
        "tools": tools,
        "tool_names": tool_names,
        "first_ctx": ctx[0],
        "peak_ctx": max(ctx),
        "avg_ctx": prompt_sum / turns,
    }


def dispatch_scope(meta_path):
    """디스패치가 어느 경로로 떴는지. 두 regime 이 섞이면 회귀·분산 분해가 무의미해진다.

    subagents/<file>                     → direct   (메인 대화가 Agent 툴로 디스패치)
    subagents/workflows/<wf>/<file>      → workflow (워크플로 스크립트가 agent() 로 스폰)
    """
    marker = os.sep + "subagents" + os.sep
    if marker not in meta_path:
        return "other"
    rel = meta_path.split(marker, 1)[1]
    if "workflows" + os.sep in rel:
        return "workflow"
    if os.sep not in rel:
        return "direct"
    return "other"


def collect(profile_globs, project_globs, since_epoch, want_type, want_scope):
    """meta.json ↔ jsonl 짝을 찾아 agentType별로 모은다."""
    rows = []
    for pg in profile_globs:
        for prof in sorted(glob.glob(os.path.expanduser(pg))):
            proj_root = os.path.join(prof, "projects")
            if not os.path.isdir(proj_root):
                continue
            for proj in sorted(os.listdir(proj_root)):
                if project_globs and not any(
                    fnmatch.fnmatch(proj, g) for g in project_globs
                ):
                    continue
                pattern = os.path.join(proj_root, proj, "**", "*.meta.json")
                for meta_path in glob.glob(pattern, recursive=True):
                    scope = dispatch_scope(meta_path)
                    if scope == "other":
                        continue
                    if want_scope != "all" and scope != want_scope:
                        continue
                    if since_epoch is not None:
                        try:
                            if os.path.getmtime(meta_path) < since_epoch:
                                continue
                        except OSError:
                            continue
                    try:
                        meta = json.load(open(meta_path))
                    except (ValueError, OSError):
                        continue
                    atype = meta.get("agentType") or "(agentType 없음)"
                    if want_type and atype != want_type:
                        continue
                    jsonl_path = meta_path[: -len(".meta.json")] + ".jsonl"
                    if not os.path.exists(jsonl_path):
                        continue
                    d = scan_dispatch(jsonl_path)
                    if d is None:
                        continue
                    d["agent_type"] = atype
                    d["scope"] = scope
                    d["profile"] = os.path.basename(prof)
                    d["project"] = proj
                    d["path"] = jsonl_path
                    rows.append(d)
    return rows


def loglog_exponent(rows):
    """비용 ∝ 턴수^k 의 k. 표본이 3개 미만이거나 턴 분산이 0이면 None."""
    pts = [(r["turns"], r["cost"]) for r in rows if r["turns"] > 1 and r["cost"] > 0]
    if len(pts) < 3:
        return None
    xs = [math.log(t) for t, _ in pts]
    ys = [math.log(c) for _, c in pts]
    mx = sum(xs) / len(xs)
    my = sum(ys) / len(ys)
    denom = sum((x - mx) ** 2 for x in xs)
    if denom == 0:
        return None
    return sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / denom


def variance_split(rows):
    """비용 분산이 턴수와 평균컨텍스트 중 어디서 오는지 (log 분산 비). 표본 2개 미만이면 None."""
    pts = [(r["turns"], r["avg_ctx"]) for r in rows if r["turns"] > 1 and r["avg_ctx"] > 0]
    if len(pts) < 2:
        return None
    vt = statistics.variance([math.log(t) for t, _ in pts])
    va = statistics.variance([math.log(a) for _, a in pts])
    if vt + va == 0:
        return None
    return 100 * vt / (vt + va), 100 * va / (vt + va)


def pct(values, q):
    """정렬 후 q 분위(0~1). 빈 목록은 0."""
    if not values:
        return 0
    s = sorted(values)
    idx = min(len(s) - 1, max(0, int(round(q * (len(s) - 1)))))
    return s[idx]


def group(rows):
    out = {}
    for r in rows:
        out.setdefault(r["agent_type"], []).append(r)
    return out


def render(rows, detail):
    if not rows:
        print("디스패치 0건 — 범위를 넓혀라(--profiles · --project · --since 확인)")
        return
    groups = group(rows)
    total_cost = sum(r["cost"] for r in rows)
    scopes = sorted({r["scope"] for r in rows})
    print("scope: %s  (direct=메인 디스패치 · workflow=워크플로 호스팅)" % "+".join(scopes))
    if len(scopes) > 1:
        print("!! 두 regime 이 섞였다 — 아래 회귀 지수·분산 분해는 해석하지 마라")
    print(
        "%-38s %4s %5s %5s %5s %5s %9s %9s %16s %7s %5s %9s"
        % ("agentType", "n", "턴중위", "평균", "p90", "최대", "총비용", "회당",
           "정찰/쉘/산출", "피크ctx", "k", "턴59%감소시")
    )
    print("-" * 140)
    for atype, rs in sorted(groups.items(), key=lambda kv: -sum(r["cost"] for r in kv[1])):
        turns = [r["turns"] for r in rs]
        cost = sum(r["cost"] for r in rs)
        ke = loglog_exponent(rs)
        print(
            "%-38s %4d %6d %5.0f %5d %5d %8.1fM %8.2fM %16s %6.0fk %5s %9s"
            % (
                atype[:38],
                len(rs),
                statistics.median(turns),
                sum(turns) / len(turns),
                pct(turns, 0.9),
                max(turns),
                cost / 1e6,
                cost / len(rs) / 1e6,
                "%d / %d / %d"
                % (
                    sum(r["tools"]["recon"] for r in rs),
                    sum(r["tools"]["shell"] for r in rs),
                    sum(r["tools"]["write"] for r in rs),
                ),
                statistics.median([r["peak_ctx"] for r in rs]) / 1000,
                "-" if ke is None else "%.2f" % ke,
                "-" if ke is None else "-%.0f%%" % (100 * (1 - 0.8 ** ke)),
            )
        )
    print("-" * 140)
    print("총 %d 디스패치 · 총 %.1fM 토큰" % (len(rows), total_cost / 1e6))
    if total_cost:
        share = sorted(
            ((a, sum(r["cost"] for r in rs)) for a, rs in groups.items()),
            key=lambda kv: -kv[1],
        )
        print(
            "비중: "
            + " · ".join("%s %.0f%%" % (a, 100 * c / total_cost) for a, c in share[:5])
        )
    if len(groups) > 1:
        print(
            "k = 비용 ∝ 턴수^k (agentType별 회귀). 타입을 섞은 전체 k 는 컨텍스트 기저가"
            " 달라 희석되므로 내지 않는다 — 특정 타입은 --agent-type 으로 좁혀라."
        )
    else:
        k = loglog_exponent(rows)
        if k is None:
            print("비용 ∝ 턴수^k : 표본 부족(유효 표본 3건 미만)")
        else:
            print(
                "비용 ∝ 턴수^%.2f  → 턴 −20%%면 비용 −%.0f%% · −50%%면 −%.0f%%"
                % (k, 100 * (1 - 0.8 ** k), 100 * (1 - 0.5 ** k))
            )
    vs = variance_split(rows)
    if vs is None:
        print("분산 분해 : 표본 부족")
    else:
        print("비용 분산 기여 : 턴수 %.0f%% · 컨텍스트 %.0f%%" % vs)
    names = {}
    for r in rows:
        for n, c in r["tool_names"].items():
            names[n] = names.get(n, 0) + c
    if names:
        top = sorted(names.items(), key=lambda kv: -kv[1])[:6]
        print("도구 호출 : " + " · ".join("%s %d" % (n, c) for n, c in top))
    if detail:
        print("\n디스패치별 (비용 내림차순)")
        print("%5s %7s %8s %7s %-30s %s" % ("턴", "비용", "평균ctx", "피크", "agentType", "project"))
        for r in sorted(rows, key=lambda x: -x["cost"])[:25]:
            print(
                "%5d %6.1fM %7.0fk %6.0fk %-30s %s"
                % (
                    r["turns"],
                    r["cost"] / 1e6,
                    r["avg_ctx"] / 1000,
                    r["peak_ctx"] / 1000,
                    r["agent_type"][:30],
                    r["project"][-34:],
                )
            )


def main(argv):
    ap = argparse.ArgumentParser(description="서브에이전트 디스패치 비용 집계 (읽기 전용)")
    ap.add_argument("--profiles", action="append", default=None,
                    help="프로필 글롭 (기본 ~/.claude*). 반복 가능")
    ap.add_argument("--project", action="append", default=None,
                    help="프로젝트 디렉토리명 글롭. 반복 가능. 생략 시 전부")
    ap.add_argument("--agent-type", default=None, help="이 agentType 만")
    ap.add_argument("--scope", choices=("direct", "workflow", "all"), default="direct",
                    help="direct=메인 대화 디스패치(기본) · workflow=워크플로 호스팅 · all=합산."
                         " 두 regime 은 비용 구조가 다르므로 all 의 회귀·분산 분해는 해석하지 마라")
    ap.add_argument("--since", default=None, help="YYYY-MM-DD — meta.json mtime 기준")
    ap.add_argument("--detail", action="store_true", help="디스패치별 상위 25건")
    ap.add_argument("--json", action="store_true", help="집계를 JSON 으로")
    args = ap.parse_args(argv)

    since_epoch = None
    if args.since:
        import datetime
        try:
            since_epoch = datetime.datetime.strptime(args.since, "%Y-%m-%d").timestamp()
        except ValueError:
            print("--since 형식은 YYYY-MM-DD 다: %s" % args.since, file=sys.stderr)
            return 2

    rows = collect(
        args.profiles or ["~/.claude*"],
        args.project,
        since_epoch,
        args.agent_type,
        args.scope,
    )

    if args.json:
        groups = group(rows)
        payload = {
            "dispatches": len(rows),
            "total_cost": sum(r["cost"] for r in rows),
            "exponent": loglog_exponent(rows),
            "variance_split": variance_split(rows),
            "by_agent_type": {
                a: {
                    "n": len(rs),
                    "cost": sum(r["cost"] for r in rs),
                    "output": sum(r["output"] for r in rs),
                    "turns_median": statistics.median([r["turns"] for r in rs]),
                    "turns_max": max(r["turns"] for r in rs),
                    "recon": sum(r["tools"]["recon"] for r in rs),
                    "shell": sum(r["tools"]["shell"] for r in rs),
                    "write": sum(r["tools"]["write"] for r in rs),
                }
                for a, rs in groups.items()
            },
        }
        print(json.dumps(payload, ensure_ascii=False, indent=1, sort_keys=True))
    else:
        render(rows, args.detail)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
