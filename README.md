# claude-cloud — Fable 5 오케스트레이션 셋업

Claude Code에서 **Fable 5(지휘) → Opus(구현) → Haiku(잡무)** 티어 라우팅을 강제하는
설정 저장소. [successwiki.io의 Fable 5 오케스트레이션 가이드](https://successwiki.io/guides/fable-5-orchestration-guide)의
구조를 따르되, 클라우드 세션에서도 동작하도록 사용자 레벨(`~/.claude/`)이 아닌
**프로젝트 레벨**(`.claude/`)에 커밋해 두는 방식이다.

## 구조

```
├── CLAUDE.md                        # 지휘/위임 규칙 (모델이 읽는 운영 원칙)
└── .claude/
    ├── settings.json                # 훅 등록 + 플러그인 마켓플레이스 (impeccable)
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

## 플러그인 마켓플레이스

`settings.json`의 `extraKnownMarketplaces`에 [pbakaus/impeccable](https://github.com/pbakaus/impeccable)
마켓플레이스가 등록되어 있고, `enabledPlugins`로 `impeccable@impeccable` 플러그인이
기본 활성화된다. 프론트엔드 디자인 스킬 1개(커맨드 23개)와 안티패턴 감지를 제공한다.
프로젝트 폴더를 신뢰(trust)하면 Claude Code가 설치를 자동으로 안내한다.

## 게이트 켜고 끄기

```bash
# 끄기
touch .claude/hooks/gate.disabled

# 켜기
rm .claude/hooks/gate.disabled
```

`gate.disabled`는 `.gitignore`에 들어 있어 로컬에서만 적용된다.

## 다른 프로젝트에서 쓰기

`CLAUDE.md`와 `.claude/` 디렉토리를 해당 프로젝트 루트에 복사하면 그대로 동작한다.
훅 경로는 `$CLAUDE_PROJECT_DIR` 기준이라 수정할 것이 없다.

## 테스트

```bash
bash .claude/hooks/test-gate.sh
```

가짜 훅 입력 JSON을 stdin으로 넣어 허용/차단/리셋 시나리오를 검증한다.
