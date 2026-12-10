# Tobe-AI 공용 GitHub 설정

이 저장소는 Tobe-AI 조직의 기본 이슈 양식, PR 템플릿, 기여 안내를 관리합니다. 실제 적용 여부는 대상 저장소의 기본 브랜치에 같은 종류의 자체 파일이 있는지에 따라 달라집니다.

| 파일 | 하는 일 |
| --- | --- |
| [`1-proposal.yml`](.github/ISSUE_TEMPLATE/1-proposal.yml) | 결정이 필요한 설계·구조 제안. 제목 접두어 `[제안]` |
| [`2-feature.yml`](.github/ISSUE_TEMPLATE/2-feature.yml) | 기능·작업과 완료 기준. 제목 접두어 `[기능]` |
| [`3-bug.yml`](.github/ISSUE_TEMPLATE/3-bug.yml) | 기대와 다른 동작, 재현 단계, 영향. 제목 접두어 `[버그]` |
| [`config.yml`](.github/ISSUE_TEMPLATE/config.yml) | 템플릿 없이 빈 이슈를 만들 수 있는지 설정 |
| [`pull_request_template.md`](.github/pull_request_template.md) | PR 제목·본문 작성 기본값 |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | 이슈·PR 작성과 공개 범위 안내 |

## 어느 양식이 적용되나요?

- 대상 저장소의 기본 브랜치가 유효한 자체 이슈 양식 또는 `.github/ISSUE_TEMPLATE/config.yml`을 갖고 있으면, 공용 이슈 양식 세트 전체를 사용하지 않습니다. 로컬 양식이 필요하면 유지할 양식과 설정을 함께 검토하세요.
- 대상 저장소에 자체 PR 템플릿이 있으면 그것이 우선합니다. 이슈 양식과 PR 템플릿의 적용 여부는 별개입니다.
- 자체 `CONTRIBUTING.md`가 없는 저장소는 공개 여부와 관계없이 이슈·PR 작성 화면에 이 저장소의 [`CONTRIBUTING.md`](CONTRIBUTING.md) 링크를 보여 줍니다.
- `proposal`, `feature`, `bug` 라벨은 이 `.github` 저장소와 대상 저장소 양쪽에 있어야 웹 양식에서 자동으로 붙습니다. 공용 양식은 라벨을 생성하지 않으며, 특정 프로젝트 보드(`projects`)를 하드코딩하지 않습니다. CLI/API로 작성할 때는 같은 정보를 본문에 명시하고 대상 라벨을 확인합니다.
- 공식 Issue Forms 구문은 최상위 `type` 키로 조직의 Issue Type 지정을 지원하지만, 현재 공용 양식은 제안·기능·작업 간 분류 대응과 상속·권한별 자동 적용 동작을 확인하기 전까지 `type` 지정을 보류합니다.
- 이 저장소는 공개입니다. 내부 업무 절차, 고객 자료, 비공개 설정이나 연락처는 여기에 저장하지 않습니다. 양식이 채워졌다는 사실만으로 리뷰나 병합이 강제되지는 않습니다. 그런 보호는 GitHub Settings에서 관리합니다.

근거: [GitHub 기본 파일과 우선순위](https://docs.github.com/en/communities/setting-up-your-project-for-healthy-contributions/creating-a-default-community-health-file), [이슈·PR 템플릿](https://docs.github.com/en/communities/using-templates-to-encourage-useful-issues-and-pull-requests/about-issue-and-pull-request-templates), [이슈 양식 문법](https://docs.github.com/en/communities/using-templates-to-encourage-useful-issues-and-pull-requests/syntax-for-issue-forms).

## 양식 변경 확인

`ruby scripts/check-templates.rb`로 이슈 양식의 YAML 구조, GitHub 지원 키·필드 타입, `projects` 미지정, 중복되지 않는 유효한 `id`·이름·라벨, 미리 채우지 않은 유효한 필수 입력, 빈 이슈 허용(`blank_issues_enabled: true`), PR 템플릿의 최소 5개의 중복 없는 `##` 섹션 머리글, 안내 주석과 제목·`PASS`/`FAIL`/`NOT RUN`·`Closes`/`Part of` 예시를 확인합니다. 섹션 제목 문구나 순서 자체는 고정하지 않습니다. `ruby scripts/test-check-templates.rb`로 양·음성 fixture 회귀를 함께 확인합니다. 이 검사는 조직 설정이나 GitHub UI의 상속·권한 동작을 검증하지 않습니다. 변경이 병합된 뒤 자체 양식이 없는 저장소의 이슈 선택 화면과 PR 작성 화면에서 적용을 확인하세요.
