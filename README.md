# claude-cloud — Fable 5 오케스트레이션 셋업

Claude Code에서 **Fable 5(지휘) → Opus(구현) → Haiku(잡무)** 티어 라우팅을 강제하는
설정 저장소. [successwiki.io의 Fable 5 오케스트레이션 가이드](https://successwiki.io/guides/fable-5-orchestration-guide)의
구조를 따르되, 클라우드 세션에서도 동작하도록 사용자 레벨(`~/.claude/`)이 아닌
**프로젝트 레벨**(`.claude/`)에 커밋해 두는 방식이다.

## 구조

```
├── CLAUDE.md                        # 지휘/위임 규칙 (모델이 읽는 운영 원칙)
├── install.sh                       # 다른 프로젝트/로컬 전역(~/.claude) 설치 스크립트
└── .claude/
    ├── settings.json                # 훅 등록 (PreToolUse, UserPromptSubmit)
    ├── hooks/
    │   └── orchestration-gate.py    # 강제 게이트: 턴당 코드 파일 2개 초과 직접 수정 차단
    └── agents/
        ├── implementer.md           # model: opus  — 무거운 구현
        ├── chore-runner.md          # model: haiku — 명령 실행·로그 확인
        └── explorer.md              # model: haiku — 코드베이스 탐색
```

## 동작 방식

1. 메인 에이전트(Fable 5)가 `Edit`/`Write`/`NotebookEdit`를 호출할 때마다
   PreToolUse 훅이 `orchestration-gate.py`를 실행한다.
2. 게이트는 한 턴(사용자 프롬프트 1회) 안에서 직접 수정한 **코드 파일** 수를 센다.
   문서(md)·설정(json/yaml) 파일은 세지 않는다.
3. 서로 다른 코드 파일 3개째를 수정하려 하면 **exit code 2**로 차단하고,
   "implementer 서브에이전트에 위임하라"는 메시지를 모델에게 돌려준다.
4. 서브에이전트 안에서 실행된 훅은 입력에 `agent_id`/`agent_type`이 채워지므로
   무조건 통과한다 — 위임이 곧 실행 경로다.
5. 턴 카운트는 훅 입력의 `prompt_id`가 바뀌면 자동 리셋된다.
   (`prompt_id`를 주지 않는 구버전 클라이언트를 위해 `UserPromptSubmit` 훅이
   `--reset`으로 한 번 더 지워준다.)

## 게이트 켜고 끄기

```bash
# 끄기
touch .claude/hooks/gate.disabled

# 켜기
rm .claude/hooks/gate.disabled
```

`gate.disabled`는 `.gitignore`에 들어 있어 로컬에서만 적용된다.

## 다른 프로젝트 / 로컬 전역에 적용하기

이 저장소를 클론한 뒤 `install.sh` 하나로 어디든 설치할 수 있다.

```bash
# 특정 프로젝트에 설치 (클라우드 세션에서 쓰는 방식)
./install.sh /path/to/project

# 로컬 머신 전역 설치 — ~/.claude/에 설치되어 모든 로컬 프로젝트에 적용
./install.sh --user
```

- **프로젝트 설치**: 대상 저장소의 `.claude/`에 게이트·훅 설정·에이전트를 넣고,
  기존 `CLAUDE.md`/`settings.json`이 있으면 덮어쓰지 않고 병합한다.
- **전역 설치**: 가이드 원본 방식. `~/.claude/settings.json`에 훅을 등록하므로
  로컬의 모든 프로젝트에서 게이트와 서브에이전트가 동작한다.
- 몇 번을 재실행해도 항목이 중복되지 않는다 (멱등). 게이트 스크립트만
  최신 버전으로 갱신되고, 나머지 기존 파일은 보존된다.

## 테스트

```bash
bash .claude/hooks/test-gate.sh
```

가짜 훅 입력 JSON을 stdin으로 넣어 허용/차단/리셋 시나리오를 검증한다.
