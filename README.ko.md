# ForceLookupAI

> [English](README.md) | **한국어**

macOS 트랙패드의 **Force Click(강하게 꾹 누르기)** 제스처를 `claude`, `agy`, `codex`, `opencode`, `ollama`, `gemini`, `llm` 또는 **임의의 커스텀 CLI**에 연결해 화면 위 단어·문장을 즉시 번역·설명해 주는 네이티브 macOS 메뉴바 앱입니다.

Xcode 없이 Swift Command Line Tools만으로 빌드되는 순수 **Swift + AppKit + SwiftUI** 네이티브 앱입니다.

---

## 시연 영상 (Demo)

[![ForceLookupAI 시연 영상](docs/demo-preview-ko.png)](https://github.com/OptiGTO/ForceLookupAI/releases/download/v0.1.0/ForceLookupAI-demo.mp4)

> **[▶ 전체 HD 시연 영상 보기 (MP4, 23초)](https://github.com/OptiGTO/ForceLookupAI/releases/download/v0.1.0/ForceLookupAI-demo.mp4)**

---

## 주요 기능

- **전역 Force Click 감지 (`CGEventTap`)**
  - macOS 네이티브 **Stage 2 Force Click / QuickLook**과 **Stage 1 압력 임계값**(기본 `0.70` + 햅틱 피드백)을 함께 지원해 Safari뿐 아니라 Chrome, VS Code, 터미널, Electron 앱에서도 동작합니다.
  - **Force Click 단독**(기본 Look Up 대체) 또는 **`⌥`/`⌘`/`⌃ + Force Click` 공존 모드**, 외장 마우스용 **글로벌 단축키(`⌥⇧Space`)** 및 앱 제외 목록을 지원합니다.
- **3단계 텍스트·문맥 추출**
  1. **선택 텍스트**: `AXSelectedText` 우선 조회 + 안전한 클립보드 백업/복원(`Cmd+C`) 폴백
  2. **커서 아래 단어 + 주변 문장**: `AXRangeForPosition` + Apple `NaturalLanguage`(`NLTokenizer`)로 단어와 문맥 문장을 동시에 추출 (Chrome/Arc/VS Code/Electron 확장 접근성 자동 활성화)
  3. **선택적 온디바이스 Vision OCR**: 이미지·영상 자막·스캔 PDF 위 텍스트 추출 (`ScreenCaptureKit` + `VNRecognizeTextRequest`, 설정에서 활성화)
- **범용 CLI 프로바이더 엔진 (`~/.config/forcelookup/providers.json`)**
  - 특정 AI 도구나 API 키에 종속되지 않고 로컬에 설치된 어떤 CLI든 연결 가능
  - `argTemplate`, `stdin`, `tempFile` 입력과 `plainText`(ANSI 제거), 커스텀 `ndjsonPath`, 내장 파서(`claude`, `agy`, `codex`) 지원
  - 설정 UI에서 CLI 추가·편집 및 원클릭 **연결 테스트(TTFT 측정)** 지원
- **한영 전환(`EN` / `KO`) & 네이티브 Look Up UI**
  - 기본 언어는 **영어(`EN`)**이며, 팝오버 상단 `EN/KO` 버튼·메뉴바·설정 창에서 언제든 한국어(`KO`)와 즉시 전환할 수 있습니다(UI와 기본 프롬프트 프리셋 동시 전환).
  - 작업 중인 앱의 포커스를 뺏지 않는 `.nonactivatingPanel` 반투명 팝오버, `[단어 | 문장]` 토글, 실시간 마크다운 스트리밍, 인라인 후속 질문, LRU 캐시 제공

---

## 조회 창 사용법

- 창 가장자리나 모서리를 끌어 크기를 바꿀 수 있습니다. 오른쪽 위의 대각선 화살표 메뉴에서 **작게**, **기본 크기**, **크게**를 선택할 수도 있습니다. 마지막 크기는 앱을 다시 실행해도 유지됩니다.
- 창 바깥을 클릭하거나 **×**, **Esc**, **⌘W**를 누르면 조회 창이 닫힙니다. 메뉴 막대 앱은 계속 실행됩니다. 조회 직후에는 ⌘W가 조회 창을 닫습니다. 다른 앱에서 다시 입력하면 그 앱에 ⌘W가 적용됩니다. 다른 앱에 포커스가 있으면 그 앱도 Esc를 받습니다.
- ChatGPT 웹이나 PDF에서 여러 문장을 드래그한 뒤 **⌥⇧Space**를 누르거나 선택한 부분을 Force Click 하세요. 드래그 끝에서 바로 2단계까지 눌러도 버튼을 놓은 뒤 선택문을 읽습니다. 원문의 글자 수나 펼침 버튼을 눌러 전체 내용을 확인할 수 있습니다.
- 웹·PDF에서는 선택 범위를 먼저 읽고, 설정의 **추출 · 진단**에서 클립보드 사용이 켜져 있으면 임시 ⌘C로 전체 선택문을 확인합니다. 복사할 수 없는 스캔 문서는 별도의 문자 인식이 필요합니다.
- 연필 버튼이나 **⌘E**로 원문을 수정한 뒤 **Enter**로 조회합니다. 편집 중에는 **취소**로 기존 답변으로 돌아갑니다. 후속 질문은 답변 생성이 끝난 뒤 보낼 수 있습니다.
- 답변은 읽던 위치에 유지됩니다. 표와 코드가 길면 좌우로 스크롤할 수 있습니다. 상단 복사 버튼은 전체 답변을 마크다운 원문으로 복사하고, 코드 블록과 후속 답변은 개별 복사도 지원합니다.
- 문장 속 수식은 `$…$` 또는 `\(…\)`으로, 별도 줄의 수식은 `$$…$$` 또는 `\[…\]`으로 감싸면 됩니다. SwiftMath와 앱에 포함된 글꼴로 맥에서 수식을 표시합니다. 긴 수식은 좌우로 스크롤할 수 있습니다. 코드와 답변 복사본에는 LaTeX 원문이 유지됩니다.
- 창에 포커스가 있을 때 **⌘R**은 첫 답변을 다시 요청하고, **⌘.**은 생성을 중단하며, **⇧⌘C**는 전체 답변을 복사합니다.

## 빠른 시작

```bash
git clone https://github.com/OptiGTO/ForceLookupAI.git
cd ForceLookupAI
./scripts/bundle.sh release
open /Applications/ForceLookupAI.app
```

### 최초 권한 설정
1. **시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용(Accessibility)**에서 `/Applications/ForceLookupAI.app`을 허용합니다.
   - **응용 프로그램 폴더에 있는 설치본만 허용하세요.** 시스템 설정이 앞에 있거나 같은 앱이 두 개 실행되면 감지와 단축키가 중지됩니다. 다른 앱으로 돌아가면 권한을 다시 확인합니다. 재빌드한 앱의 권한을 다시 등록해야 할 때는 먼저 메뉴 막대에서 앱을 종료하고 목록에서 기존 항목을 지운 뒤 설치본을 추가하세요. 구버전은 ZIP으로 보관하세요.
2. *(권장)* macOS 버전에 따라 **입력 모니터링(Input Monitoring)** 권한도 함께 허용하면 압력 이벤트 수신이 안정적입니다.
3. *(선택)* **화면 녹화** 권한은 Vision OCR 기능을 켠 경우에만 필요합니다.

---

## CLI 진단 및 테스트 명령

상세 이벤트 기록은 기본적으로 꺼져 있습니다. **추출 · 진단 → 이벤트 기록**을 켜면 압력 이벤트와 추출된 텍스트를 메모리에서 확인할 수 있습니다. 실시간 로그는 최근 100건까지 유지합니다. 시작 및 트리거 설정 메시지는 `~/.config/forcelookup/debug.log`에 계속 저장되며 기존 파일의 내용은 유지됩니다.

```bash
# 설정된 CLI 목록과 경로 확인
/Applications/ForceLookupAI.app/Contents/MacOS/ForceLookupAI --list-providers

# 특정 CLI 프로바이더 스트리밍 테스트
/Applications/ForceLookupAI.app/Contents/MacOS/ForceLookupAI --test-provider claude "Explain 'serendipity' in Korean."

# 실시간 Force Click & AX 텍스트 추출 진단
/Applications/ForceLookupAI.app/Contents/MacOS/ForceLookupAI --diagnose

# 단위 테스트 실행
swift test
```

## 라이선스

MIT — [LICENSE](LICENSE) 참고.
