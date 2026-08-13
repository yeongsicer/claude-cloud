#!/usr/bin/env python3
"""오케스트레이션 게이트 — PreToolUse 훅.

메인 에이전트(지휘자)가 한 턴(사용자 프롬프트 1회) 안에 서로 다른 코드 파일을
MAX_DIRECT_EDITS개 넘게 직접 수정하려 하면 차단하고 위임을 지시한다.
서브에이전트의 도구 호출(agent_id/agent_type 존재)은 전부 통과한다 —
위임이 곧 실행 경로다.

계약:
  exit 0  → 통과
  exit 2  → 도구 호출 차단, stderr 메시지가 모델에게 전달됨

끄기: 이 파일과 같은 디렉토리에 gate.disabled 파일을 만들면 게이트가 꺼진다.
      (켜기: 그 파일 삭제)

리셋: --reset 플래그로 실행하면 해당 세션의 카운트를 지운다.
      (UserPromptSubmit 훅용 — prompt_id를 주지 않는 구버전 클라이언트 대비)
"""
import hashlib
import json
import os
import sys
import tempfile

MAX_DIRECT_EDITS = 2

EDIT_TOOLS = {"Edit", "MultiEdit", "Write", "NotebookEdit"}

CODE_EXTENSIONS = {
    ".py", ".js", ".jsx", ".ts", ".tsx", ".mjs", ".cjs", ".vue", ".svelte",
    ".go", ".rs", ".java", ".kt", ".kts", ".swift", ".scala", ".dart",
    ".c", ".h", ".cc", ".cpp", ".cxx", ".hpp", ".cs", ".m", ".mm",
    ".rb", ".php", ".pl", ".lua", ".r", ".jl", ".ex", ".exs", ".erl",
    ".sh", ".bash", ".zsh", ".ps1", ".sql", ".ipynb",
}

BLOCK_MESSAGE = (
    "오케스트레이션 게이트: 이 턴에서 이미 코드 파일 {n}개({files})를 직접 수정했습니다. "
    "지휘자는 계획·분배·검토만 담당합니다. 나머지 구현은 Task 도구로 "
    "implementer 서브에이전트에 위임하세요. "
    "(Orchestration gate: direct-edit limit reached — delegate the rest to the "
    "implementer subagent.)"
)


def state_path(session_id):
    digest = hashlib.sha1(session_id.encode("utf-8")).hexdigest()[:16]
    return os.path.join(tempfile.gettempdir(), "claude-orch-gate-%s.json" % digest)


def load_state(path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            state = json.load(f)
        if isinstance(state, dict) and isinstance(state.get("files"), list):
            return state
    except (OSError, ValueError):
        pass
    return {"prompt_id": None, "files": []}


def save_state(path, state):
    try:
        with open(path, "w", encoding="utf-8") as f:
            json.dump(state, f)
    except OSError:
        pass  # 상태 저장 실패로 사용자의 작업을 막지는 않는다


def target_file(tool_name, tool_input):
    if tool_name == "NotebookEdit":
        return tool_input.get("notebook_path") or ""
    return tool_input.get("file_path") or ""


def main():
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0  # 입력을 못 읽으면 절대 막지 않는다 (fail open)

    session_id = str(payload.get("session_id") or "")
    if not session_id:
        return 0

    if "--reset" in sys.argv[1:]:
        try:
            os.remove(state_path(session_id))
        except OSError:
            pass
        return 0

    # 스위치: gate.disabled 파일이 있으면 게이트 꺼짐
    here = os.path.dirname(os.path.abspath(__file__))
    if os.path.exists(os.path.join(here, "gate.disabled")):
        return 0

    # 서브에이전트 컨텍스트면 무조건 통과 — 위임이 실행 경로
    if payload.get("agent_id") or payload.get("agent_type"):
        return 0

    tool_name = payload.get("tool_name") or ""
    if tool_name not in EDIT_TOOLS:
        return 0

    tool_input = payload.get("tool_input") or {}
    if not isinstance(tool_input, dict):
        return 0

    path = target_file(tool_name, tool_input)
    if not path:
        return 0
    ext = os.path.splitext(path)[1].lower()
    if ext not in CODE_EXTENSIONS:
        return 0  # 문서/설정 파일은 지휘자가 직접 다뤄도 됨

    path = os.path.abspath(path)
    spath = state_path(session_id)
    state = load_state(spath)

    # 새 사용자 프롬프트(prompt_id 변경)면 카운트 자동 리셋
    prompt_id = payload.get("prompt_id")
    if prompt_id is not None and state.get("prompt_id") != prompt_id:
        state = {"prompt_id": prompt_id, "files": []}

    if path in state["files"]:
        return 0  # 이미 카운트된 파일의 재수정은 허용

    if len(state["files"]) >= MAX_DIRECT_EDITS:
        names = ", ".join(os.path.basename(p) for p in state["files"])
        sys.stderr.write(BLOCK_MESSAGE.format(n=len(state["files"]), files=names))
        return 2

    state["files"].append(path)
    save_state(spath, state)
    return 0


if __name__ == "__main__":
    sys.exit(main())
