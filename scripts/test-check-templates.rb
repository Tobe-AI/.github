# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
CHECKER = File.join(ROOT, "scripts", "check-templates.rb")
failures = []
passed = 0

def run_checker(target_dir, env = {})
  Open3.capture3(env, RbConfig.ruby, CHECKER, target_dir)
end

def with_repo_copy
  Dir.mktmpdir("template-fixtures-") do |tmp|
    FileUtils.cp_r(File.join(ROOT, ".github"), File.join(tmp, ".github"))
    yield tmp
  end
end

def read_utf8(path)
  File.read(path, encoding: "UTF-8")
end

def write_utf8(path, content)
  File.write(path, content, encoding: "UTF-8")
end

check_pass = lambda do |name, env = {}, &mutate|
  if mutate
    with_repo_copy do |dir|
      mutate.call(dir)
      stdout, stderr, status = run_checker(dir, env)
      if status.success?
        passed += 1
      else
        failures << "FAIL (expected pass) #{name}: #{stdout}#{stderr}".strip
      end
    end
  else
    stdout, stderr, status = run_checker(ROOT, env)
    if status.success?
      passed += 1
    else
      failures << "FAIL (expected pass) #{name}: #{stdout}#{stderr}".strip
    end
  end
end

check_fail = lambda do |name, expected_fragment, &mutate|
  with_repo_copy do |dir|
    mutate.call(dir)
    stdout, stderr, status = run_checker(dir)
    output = "#{stdout}#{stderr}"
    if !status.success? && output.include?(expected_fragment)
      passed += 1
    else
      failures << "FAIL (expected failure containing #{expected_fragment.inspect}) #{name}: status=#{status.exitstatus} output=#{output.strip.inspect}"
    end
  end
end

# Positive fixtures
check_pass.call("repository default templates")
check_pass.call("repository default templates under LC_ALL=C", { "LC_ALL" => "C" })

check_pass.call("PR heading renamed ('왜' -> '변경 이유') and reordered") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  content = read_utf8(pr_path).sub("## 왜", "## 변경 이유")
  content = content.sub(
    /(## 무엇을 바꿨나\n<!--.*?-->\n\n)(## 변경 이유\n<!--.*?-->\n\n)/m,
    "\\2\\1"
  )
  write_utf8(pr_path, content)
end

check_pass.call("issue form label, filename, field order changed and optional type added") do |dir|
  src = File.join(dir, ".github", "ISSUE_TEMPLATE", "3-bug.yml")
  dst = File.join(dir, ".github", "ISSUE_TEMPLATE", "9-defect.yml")
  content = read_utf8(src)
    .sub("labels: [\"bug\"]", "labels: [\"bug\"]\ntype: \"Bug\"")
    .sub("label: 무슨 일이 생겼나", "label: 관찰한 증상")
    .sub(
      /(  - type: input\n    id: version\n.*?\n)(  - type: textarea\n    id: env\n.*?\n)(?=  - type: dropdown)/m,
      "\\2\\1"
    )
  write_utf8(dst, content)
  File.delete(src)
end

check_pass.call("checkboxes option-level required input and valid contact_links") do |dir|
  write_utf8(File.join(dir, ".github", "ISSUE_TEMPLATE", "4-check.yml"), <<~YAML)
    name: 확인 요청 양식
    description: 체크박스 필수 입력을 포함한 양식입니다.
    body:
      - type: checkboxes
        id: confirm
        attributes:
          label: 사전 확인
          description: 제출 전에 아래 항목을 확인합니다.
          options:
            - label: 민감한 정보를 제거했습니다.
              required: true
  YAML
  write_utf8(File.join(dir, ".github", "ISSUE_TEMPLATE", "config.yml"), <<~YAML)
    blank_issues_enabled: true
    contact_links:
      - name: 문서 안내
        url: https://docs.github.com/
        about: 공용 가이드를 먼저 확인합니다.
  YAML
end

# Negative fixtures
check_fail.call("PR guidance comments stripped", "missing HTML guidance comments") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, read_utf8(pr_path).gsub(/<!--.*?-->/m, ""))
end

check_fail.call("PR stray comment ending between valid comments", "unexpected closing HTML comment") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, read_utf8(pr_path).sub("-->", "--> -->"))
end

check_fail.call("PR unclosed HTML comment", "unclosed HTML comment") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, "#{read_utf8(pr_path)}\n<!-- 열린 주석")
end

check_fail.call("PR placeholder-only title example", "concrete non-placeholder example") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, read_utf8(pr_path).sub("예) feat: 품질 후보 비교 화면 추가", "예) feat: <한국어 설명>"))
end

check_fail.call("PR missing NOT RUN example", "'NOT RUN' usage example") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, read_utf8(pr_path).gsub(/.*NOT RUN.*\n/, ""))
end

check_fail.call("PR bare PASS FAIL NOT RUN tokens without usage detail", "'PASS' usage example") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  content = read_utf8(pr_path).sub(/- PASS:.*?- NOT RUN:[^\n]*/m, "PASS FAIL NOT RUN")
  write_utf8(pr_path, content)
end

check_fail.call("PR missing Closes example", "closing keyword example") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, read_utf8(pr_path).gsub(/.*Closes.*\n/, ""))
end

check_fail.call("PR missing Part of example", "non-closing reference example") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, read_utf8(pr_path).gsub(/.*Part of.*\n/, ""))
end

check_fail.call("PR fewer than 5 level-2 headings", "expected at least 5 level-2 Markdown headings") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  content = read_utf8(pr_path).sub(/\n## 리뷰어가 특히 봐 줬으면 하는 곳\n<!--.*?-->\n/m, "\n")
  write_utf8(pr_path, content)
end

check_fail.call("PR duplicate level-2 heading", "duplicate level-2 Markdown heading") do |dir|
  pr_path = File.join(dir, ".github", "pull_request_template.md")
  write_utf8(pr_path, "#{read_utf8(pr_path)}\n\n## 왜\n")
end

check_fail.call("invalid YAML syntax", "invalid YAML") do |dir|
  write_utf8(File.join(dir, ".github", "ISSUE_TEMPLATE", "1-proposal.yml"), "name: [broken\n")
end

check_fail.call("hardcoded projects in org default form", "'projects' must not be hardcoded") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub("labels: [\"feature\"]", "labels: [\"feature\"]\nprojects: [\"org/1\"]"))
end

check_fail.call("unknown top-level key", "unsupported top-level keys") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, "unknown_key: value\n#{read_utf8(path)}")
end

check_fail.call(".yaml extension rejected", "requires the '.yml' extension") do |dir|
  src = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  FileUtils.mv(src, src.sub(/\.yml\z/, ".yaml"))
end

check_fail.call("fewer than 3 issue forms", "expected at least 3 YAML issue forms") do |dir|
  File.delete(File.join(dir, ".github", "ISSUE_TEMPLATE", "1-proposal.yml"))
end

check_fail.call("chooser name too short", "longer than 3 characters") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "3-bug.yml")
  write_utf8(path, read_utf8(path).sub("name: 버그 신고", "name: 버그"))
end

check_fail.call("duplicate chooser name across forms", "duplicate form name") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub("name: 기능·작업", "name: 버그 신고"))
end

check_fail.call("unsupported body field type", "unsupported field type 'select'") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "3-bug.yml")
  write_utf8(path, read_utf8(path).sub("type: dropdown", "type: select"))
end

check_fail.call("markdown element with id", "markdown element must not define 'id'") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "1-proposal.yml")
  write_utf8(path, read_utf8(path).sub("- type: markdown\n", "- type: markdown\n    id: intro\n"))
end

check_fail.call("markdown element with validations", "markdown element must not define 'validations'") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "1-proposal.yml")
  write_utf8(path, read_utf8(path).sub("- type: markdown\n", "- type: markdown\n    validations:\n      required: true\n"))
end

check_fail.call("unsupported validation on dropdown", "unsupported validations for dropdown") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "3-bug.yml")
  write_utf8(path, "#{read_utf8(path)}      min_length: 1\n")
end

check_fail.call("missing field id", "field without id") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub("    id: goal\n", ""))
end

check_fail.call("duplicate field id", "duplicate field id 'goal'") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub("    id: why\n", "    id: goal\n"))
end

check_fail.call("invalid field id character", "invalid field id") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub("    id: goal\n", "    id: bad id!\n"))
end

check_fail.call("duplicate field label", "duplicate field label") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub("label: 왜 필요한가", "label: 목표"))
end

check_fail.call("form without required input", "at least one valid required input") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).gsub("required: true", "required: false"))
end

check_fail.call("required textarea with prefilled value", "must not prefill attributes.value") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "3-bug.yml")
  write_utf8(path, read_utf8(path).sub("label: 기대한 동작\n", "label: 기대한 동작\n      value: 기본값\n"))
end

check_fail.call("non-boolean required validation", "validations.required must be a boolean") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub("required: true", "required: \"yes\""))
end

check_fail.call("dropdown default combined with None option", "cannot include 'None' or 'n/a'") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "3-bug.yml")
  write_utf8(path, read_utf8(path).sub("        - 사소함\n", "        - None\n      default: 0\n"))
end

check_fail.call("placeholder-only description rejected", "must contain meaningful guidance") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "2-feature.yml")
  write_utf8(path, read_utf8(path).sub(/description: 이 작업이 끝나면.*/, "description: TBD"))
end

check_fail.call("duplicate labels rejected", "contains duplicate entries") do |dir|
  path = File.join(dir, ".github", "ISSUE_TEMPLATE", "3-bug.yml")
  write_utf8(path, read_utf8(path).sub("labels: [\"bug\"]", "labels: [\"bug\", \"Bug\"]"))
end

check_fail.call("blank issues disabled rejected", "blank_issues_enabled must remain true") do |dir|
  write_utf8(File.join(dir, ".github", "ISSUE_TEMPLATE", "config.yml"), "blank_issues_enabled: false\n")
end

check_fail.call("non-http contact link rejected", "http or https URL") do |dir|
  write_utf8(File.join(dir, ".github", "ISSUE_TEMPLATE", "config.yml"), <<~YAML)
    blank_issues_enabled: true
    contact_links:
      - name: 외부 링크
        url: javascript:alert(1)
        about: 허용되지 않는 주소입니다.
  YAML
end

abort(failures.join("\n")) unless failures.empty?

puts "PASS: #{passed} template validator fixture checks passed"
