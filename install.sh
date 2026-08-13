#!/usr/bin/env bash
# 오케스트레이션 셋업 설치 스크립트
#
#   ./install.sh <대상 프로젝트 경로>   프로젝트 레벨 설치 (<대상>/.claude/)
#   ./install.sh --user                로컬 머신 전역 설치 (~/.claude/)
#
# 의존성: bash, python3 (그 외 없음)
#
# 성질:
#   - 멱등: 몇 번을 재실행해도 훅 항목과 CLAUDE.md 섹션이 중복되지 않는다.
#   - 비파괴: 예고 없이 덮어쓰는 파일은 게이트 스크립트 하나뿐(버전 갱신).
#             에이전트 파일은 이미 있으면 건너뛰고, settings.json과 CLAUDE.md는 병합한다.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SRC_GATE="$SCRIPT_DIR/.claude/hooks/orchestration-gate.py"
SRC_SETTINGS="$SCRIPT_DIR/.claude/settings.json"
SRC_AGENTS_DIR="$SCRIPT_DIR/.claude/agents"
SRC_CLAUDE_MD="$SCRIPT_DIR/CLAUDE.md"

AGENTS=(implementer chore-runner explorer)

MARKER_BEGIN='<!-- orchestration-rules:begin -->'
MARKER_END='<!-- orchestration-rules:end -->'

HOOK_MATCHER='Edit|MultiEdit|Write|NotebookEdit'

# ---------------------------------------------------------------- 출력 헬퍼

say() { printf '  %-9s %s\n' "$1" "$2"; }
warn() { printf '  %-9s %s\n' "$1" "$2" >&2; }
die() { printf 'error: %s\n' "$1" >&2; exit 1; }

usage() {
  cat >&2 <<'USAGE'
사용법:
  ./install.sh <대상 프로젝트 경로>    대상 프로젝트에 설치 (<대상>/.claude/)
  ./install.sh --user                 홈 디렉토리에 전역 설치 (~/.claude/)

설치 항목:
  .claude/hooks/orchestration-gate.py   오케스트레이션 게이트 훅 (항상 최신본으로 갱신)
  .claude/agents/{implementer,chore-runner,explorer}.md   (이미 있으면 건너뜀)
  .claude/settings.json                 훅 등록 (기존 설정은 보존, 병합)
  CLAUDE.md                             오케스트레이션 규칙 섹션 (마커로 감싸 병합)
USAGE
}

# ------------------------------------------------------- 인자 파싱 / 대상 결정

if [ $# -eq 0 ]; then
  usage
  exit 1
fi

case "$1" in
  -h|--help)
    usage
    exit 0
    ;;
esac

if [ $# -ne 1 ]; then
  printf 'error: 인자는 하나만 받습니다.\n\n' >&2
  usage
  exit 1
fi

MODE=""
TARGET_ROOT=""
CLAUDE_DIR=""
CLAUDE_MD=""
GATE_CMD_PATH=""

case "$1" in
  --user)
    MODE="user"
    [ -n "${HOME:-}" ] || die "HOME 환경변수가 비어 있습니다."
    [ -d "$HOME" ] || die "HOME이 디렉토리가 아닙니다: $HOME"
    TARGET_ROOT="$(cd "$HOME" && pwd)"
    CLAUDE_DIR="$TARGET_ROOT/.claude"
    CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
    # 홈 설치본은 프로젝트와 무관하게 동작해야 하므로 $HOME 절대경로를 쓴다.
    GATE_CMD_PATH='$HOME/.claude/hooks/orchestration-gate.py'
    ;;
  -*)
    printf 'error: 알 수 없는 옵션입니다: %s\n\n' "$1" >&2
    usage
    exit 1
    ;;
  *)
    MODE="project"
    [ -e "$1" ] || die "대상 경로가 존재하지 않습니다: $1"
    [ -d "$1" ] || die "대상 경로가 디렉토리가 아닙니다: $1"
    TARGET_ROOT="$(cd "$1" && pwd)"
    CLAUDE_DIR="$TARGET_ROOT/.claude"
    CLAUDE_MD="$TARGET_ROOT/CLAUDE.md"
    GATE_CMD_PATH='$CLAUDE_PROJECT_DIR/.claude/hooks/orchestration-gate.py'
    ;;
esac

# 원본 확인
for f in "$SRC_GATE" "$SRC_SETTINGS" "$SRC_CLAUDE_MD"; do
  [ -f "$f" ] || die "원본 파일을 찾을 수 없습니다: $f"
done
for a in "${AGENTS[@]}"; do
  [ -f "$SRC_AGENTS_DIR/$a.md" ] || die "원본 에이전트 파일을 찾을 수 없습니다: $SRC_AGENTS_DIR/$a.md"
done

PRE_TOOL_CMD="python3 \"$GATE_CMD_PATH\""
PROMPT_CMD="python3 \"$GATE_CMD_PATH\" --reset"

printf '오케스트레이션 셋업 설치 (%s 모드)\n' "$MODE"
printf '  대상: %s\n' "$CLAUDE_DIR"

mkdir -p "$CLAUDE_DIR/hooks" "$CLAUDE_DIR/agents"

# ------------------------------------------------------------- 1. 게이트 훅

DST_GATE="$CLAUDE_DIR/hooks/orchestration-gate.py"
if [ "$SRC_GATE" = "$DST_GATE" ]; then
  say "skipped" "$DST_GATE (원본과 같은 파일)"
else
  gate_existed=0
  [ -f "$DST_GATE" ] && gate_existed=1
  cp "$SRC_GATE" "$DST_GATE"
  chmod 755 "$DST_GATE"
  if [ "$gate_existed" -eq 1 ]; then
    say "updated" "$DST_GATE (최신본으로 갱신)"
  else
    say "installed" "$DST_GATE"
  fi
fi

# ------------------------------------------------------------- 2. 에이전트

for a in "${AGENTS[@]}"; do
  src="$SRC_AGENTS_DIR/$a.md"
  dst="$CLAUDE_DIR/agents/$a.md"
  if [ "$src" = "$dst" ]; then
    say "skipped" "$dst (원본과 같은 파일)"
  elif [ -e "$dst" ]; then
    warn "skipped" "$dst (exists — 기존 파일을 보존합니다)"
  else
    cp "$src" "$dst"
    say "installed" "$dst"
  fi
done

# ---------------------------------------------------- 3. settings.json 병합

DST_SETTINGS="$CLAUDE_DIR/settings.json"

# 대상 파일이 없을 때 project 모드는 저장소 원본을 시드로 쓴다.
# (user 모드는 $CLAUDE_PROJECT_DIR 경로가 섞이면 안 되므로 빈 객체에서 시작)
SEED_SETTINGS=""
if [ "$MODE" = "project" ]; then
  SEED_SETTINGS="$SRC_SETTINGS"
fi

if [ "$SRC_SETTINGS" = "$DST_SETTINGS" ]; then
  settings_status="samefile"
else
  set +e
  settings_status="$(python3 - "$DST_SETTINGS" "$SEED_SETTINGS" "$PRE_TOOL_CMD" "$PROMPT_CMD" "$HOOK_MATCHER" <<'PYEOF'
import json
import os
import sys
import tempfile

target, seed, pre_cmd, prompt_cmd, matcher = sys.argv[1:6]
MARK = "orchestration-gate.py"


def load(path, label):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except ValueError as exc:
        sys.stderr.write("error: %s 의 JSON 파싱에 실패했습니다: %s\n" % (label, exc))
        sys.stderr.write("error: 파일을 건드리지 않았습니다. JSON을 고친 뒤 다시 실행하세요.\n")
        sys.exit(1)
    except OSError as exc:
        sys.stderr.write("error: %s 를 읽을 수 없습니다: %s\n" % (label, exc))
        sys.exit(1)


def has_our_hook(entries):
    """엔트리 배열 안 어딘가의 command 문자열에 게이트 스크립트가 들어있는지."""
    found = [False]

    def walk(node):
        if isinstance(node, dict):
            for key, value in node.items():
                if key == "command" and isinstance(value, str) and MARK in value:
                    found[0] = True
                walk(value)
        elif isinstance(node, list):
            for item in node:
                walk(item)

    walk(entries)
    return found[0]


existed = os.path.exists(target)
if existed:
    data = load(target, target)
elif seed and os.path.exists(seed):
    data = load(seed, seed)
else:
    data = {}

if not isinstance(data, dict):
    sys.stderr.write("error: %s 의 최상위 값이 JSON 객체가 아닙니다. 아무것도 쓰지 않았습니다.\n" % target)
    sys.exit(1)

hooks = data.get("hooks")
if hooks is None:
    hooks = {}
    data["hooks"] = hooks
if not isinstance(hooks, dict):
    sys.stderr.write("error: %s 의 \"hooks\" 값이 객체가 아닙니다. 아무것도 쓰지 않았습니다.\n" % target)
    sys.exit(1)

added = []

wanted = [
    ("PreToolUse", {
        "matcher": matcher,
        "hooks": [{"type": "command", "command": pre_cmd}],
    }),
    ("UserPromptSubmit", {
        "hooks": [{"type": "command", "command": prompt_cmd}],
    }),
]

for event, entry in wanted:
    entries = hooks.get(event)
    if entries is None:
        entries = []
        hooks[event] = entries
    if not isinstance(entries, list):
        sys.stderr.write(
            "error: %s 의 hooks.%s 값이 배열이 아닙니다. 아무것도 쓰지 않았습니다.\n" % (target, event)
        )
        sys.exit(1)
    if not has_our_hook(entries):
        entries.append(entry)
        added.append(event)

rendered = json.dumps(data, indent=2, ensure_ascii=False) + "\n"

changed = True
if existed:
    try:
        with open(target, "r", encoding="utf-8") as f:
            changed = f.read() != rendered
    except OSError:
        changed = True

if changed:
    directory = os.path.dirname(os.path.abspath(target)) or "."
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".settings.json.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(rendered)
        os.replace(tmp, target)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise

if not existed:
    print("created")
elif added:
    print("merged:" + ",".join(added))
else:
    print("unchanged")
PYEOF
)"
  settings_rc=$?
  set -e
  [ "$settings_rc" -eq 0 ] || exit 1
fi

case "$settings_status" in
  samefile)   say "skipped" "$DST_SETTINGS (원본과 같은 파일)" ;;
  created)    say "installed" "$DST_SETTINGS (PreToolUse + UserPromptSubmit 훅 등록)" ;;
  unchanged)  say "unchanged" "$DST_SETTINGS (훅이 이미 등록되어 있음)" ;;
  merged:*)   say "merged" "$DST_SETTINGS (${settings_status#merged:} 훅 추가, 기존 설정 보존)" ;;
  *)          die "settings.json 처리 결과를 알 수 없습니다: $settings_status" ;;
esac

# ------------------------------------------------------- 4. CLAUDE.md 병합

if [ "$SRC_CLAUDE_MD" = "$CLAUDE_MD" ]; then
  claudemd_status="samefile"
else
  set +e
  claudemd_status="$(python3 - "$CLAUDE_MD" "$SRC_CLAUDE_MD" "$MARKER_BEGIN" "$MARKER_END" <<'PYEOF'
import os
import sys
import tempfile

target, source, begin, end = sys.argv[1:5]

try:
    with open(source, "r", encoding="utf-8") as f:
        section = f.read()
except OSError as exc:
    sys.stderr.write("error: %s 를 읽을 수 없습니다: %s\n" % (source, exc))
    sys.exit(1)

block = "%s\n%s\n%s\n" % (begin, section.strip("\n"), end)

existed = os.path.exists(target)
if existed:
    try:
        with open(target, "r", encoding="utf-8") as f:
            original = f.read()
    except OSError as exc:
        sys.stderr.write("error: %s 를 읽을 수 없습니다: %s\n" % (target, exc))
        sys.exit(1)

    start = original.find(begin)
    if start == -1:
        # 마커가 없으면 파일 끝에 덧붙인다 (기존 내용은 그대로 보존).
        head = original if original.endswith("\n") or original == "" else original + "\n"
        if head and not head.endswith("\n\n"):
            head += "\n"
        updated = head + block
        status = "merged"
    else:
        stop = original.find(end, start + len(begin))
        if stop == -1:
            sys.stderr.write(
                "error: %s 에 시작 마커는 있는데 종료 마커(%s)가 없습니다.\n" % (target, end)
            )
            sys.stderr.write("error: 파일을 건드리지 않았습니다. 마커를 정리한 뒤 다시 실행하세요.\n")
            sys.exit(1)
        stop += len(end)
        updated = original[:start] + block.rstrip("\n") + original[stop:]
        status = "unchanged" if updated == original else "updated"
else:
    updated = block
    status = "created"

if not existed or updated != original:
    directory = os.path.dirname(os.path.abspath(target)) or "."
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".CLAUDE.md.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(updated)
        os.replace(tmp, target)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise

print(status)
PYEOF
)"
  claudemd_rc=$?
  set -e
  [ "$claudemd_rc" -eq 0 ] || exit 1
fi

case "$claudemd_status" in
  samefile)  say "skipped" "$CLAUDE_MD (원본과 같은 파일)" ;;
  created)   say "installed" "$CLAUDE_MD (오케스트레이션 규칙 섹션)" ;;
  merged)    say "merged" "$CLAUDE_MD (오케스트레이션 규칙 섹션 추가, 기존 내용 보존)" ;;
  updated)   say "updated" "$CLAUDE_MD (오케스트레이션 규칙 섹션을 최신 내용으로 교체)" ;;
  unchanged) say "unchanged" "$CLAUDE_MD (섹션이 이미 최신 상태)" ;;
  *)         die "CLAUDE.md 처리 결과를 알 수 없습니다: $claudemd_status" ;;
esac

printf '완료. 게이트 끄기: touch "%s/hooks/gate.disabled"\n' "$CLAUDE_DIR"
