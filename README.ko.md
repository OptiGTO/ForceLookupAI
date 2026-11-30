# ForceLookupAI

> [English](README.md) | **한국어**

macOS 트랙패드의 **Force Click(강하게 꾹 누르기)** 제스처를 `claude`, `agy`, `codex`, `opencode`, `ollama`, `gemini`, `llm` 또는 **임의의 커스텀 CLI**에 연결해 화면 위 단어·문장을 즉시 번역·설명해 주는 네이티브 macOS 메뉴바 앱입니다.

Xcode 없이 Swift Command Line Tools만으로 빌드되는 순수 **Swift + AppKit + SwiftUI** 네이티브 앱입니다.

---

## 시연 영상 (Demo)

[![ForceLookupAI 시연 영상](docs/demo-preview.png)](https://github.com/OptiGTO/ForceLookupAI/releases/download/v0.1.0/ForceLookupAI-demo.mp4)

> **[▶ 전체 HD 시연 영상 보기 (MP4, 1분 30초)](https://github.com/OptiGTO/ForceLookupAI/releases/download/v0.1.0/ForceLookupAI-demo.mp4)**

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

## 빠른 시작

```bash
git clone https://github.com/OptiGTO/ForceLookupAI.git
cd ForceLookupAI
./scripts/bundle.sh release
open /Applications/ForceLookupAI.app
```

### 최초 권한 설정
1. **시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용(Accessibility)**에서 `/Applications/ForceLookupAI.app`을 허용합니다.
   - *(앱을 재빌드한 경우 ad-hoc 서명 해시가 바뀌므로, 기존 항목을 `-`로 삭제한 뒤 `+`로 다시 추가하거나 `SIGN_IDENTITY="인증서이름" ./scripts/bundle.sh release`로 서명하세요.)*
2. *(권장)* macOS 버전에 따라 **입력 모니터링(Input Monitoring)** 권한도 함께 허용하면 압력 이벤트 수신이 안정적입니다.
3. *(선택)* **화면 녹화** 권한은 Vision OCR 기능을 켠 경우에만 필요합니다.

---

## CLI 진단 및 테스트 명령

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
