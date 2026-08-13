#!/usr/bin/env bash
# orchestration-gate.py 단위 테스트 — 가짜 훅 입력을 stdin으로 넣어 exit code를 검증한다.
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="$HERE/orchestration-gate.py"
SID="test-$$-$(date +%s)"
PASS=0
FAIL=0

# payload <tool> <file> <prompt_id> [agent_id]
payload() {
  local tool="$1" file="$2" pid="$3" agent="${4:-}"
  if [ -n "$agent" ]; then
    printf '{"session_id":"%s","prompt_id":"%s","tool_name":"%s","tool_input":{"file_path":"%s"},"agent_id":"%s","agent_type":"implementer"}' "$SID" "$pid" "$tool" "$file" "$agent"
  else
    printf '{"session_id":"%s","prompt_id":"%s","tool_name":"%s","tool_input":{"file_path":"%s"}}' "$SID" "$pid" "$tool" "$file"
  fi
}

# check <이름> <기대exit> <stdin-json> [추가인자]
check() {
  local name="$1" expected="$2" input="$3"; shift 3
  local stderr_out actual
  stderr_out="$(printf '%s' "$input" | python3 "$GATE" "$@" 2>&1 >/dev/null)"
  actual=$?
  if [ "$actual" -eq "$expected" ]; then
    PASS=$((PASS+1)); echo "PASS  $name"
  else
    FAIL=$((FAIL+1)); echo "FAIL  $name (expected exit $expected, got $actual) stderr: $stderr_out"
  fi
}

rm -f "$HERE/gate.disabled"

check "1번째 코드 파일 → 허용"            0 "$(payload Edit  /w/a.py  p1)"
check "2번째 코드 파일 → 허용"            0 "$(payload Write /w/b.ts  p1)"
check "3번째 코드 파일 → 차단(exit 2)"    2 "$(payload Edit  /w/c.go  p1)"
check "이미 센 파일 재수정 → 허용"        0 "$(payload Edit  /w/a.py  p1)"
check "md 문서 파일 → 카운트 제외, 허용"  0 "$(payload Write /w/d.md  p1)"
check "json 설정 파일 → 카운트 제외"      0 "$(payload Edit  /w/e.json p1)"
check "서브에이전트 편집 → 무조건 통과"   0 "$(payload Edit  /w/f.py  p1 agent-123)"
check "새 prompt_id → 카운트 자동 리셋"   0 "$(payload Edit  /w/g.py  p2)"
check "리셋 직후 2번째 파일 → 허용"       0 "$(payload Edit  /w/h.py  p2)"
check "리셋 직후 3번째 파일 → 차단"       2 "$(payload Edit  /w/i.py  p2)"
check "--reset 후 다시 1번째 → 허용"      0 "$(payload Edit  /w/j.py  p2)" --reset
check "reset 이후 카운트 새로 시작"       0 "$(payload Edit  /w/k.py  p2)"

touch "$HERE/gate.disabled"
check "gate.disabled 스위치 → 전부 통과"  0 "$(payload Edit  /w/l.py  p2)"
check "스위치 상태에서 4번째도 통과"      0 "$(payload Edit  /w/m.py  p2)"
rm -f "$HERE/gate.disabled"

check "깨진 JSON 입력 → fail-open 허용"   0 "not json at all"

echo
echo "결과: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
