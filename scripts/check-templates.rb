# frozen_string_literal: true

require "uri"
require "yaml"

Encoding.default_external = Encoding::UTF_8 # 템플릿은 UTF-8이므로 C 로캘에서도 같은 결과를 냅니다.

ALLOWED_TOP_KEYS = %w[name description body title labels assignees type].freeze
ALLOWED_ELEMENT_KEYS = %w[type id attributes validations].freeze
ELEMENT_SCHEMA = {
  "markdown" => {
    allow_id: false,
    required_attrs: %w[value],
    optional_attrs: [],
    validations: []
  },
  "textarea" => {
    allow_id: true,
    required_attrs: %w[label],
    optional_attrs: %w[description placeholder value render],
    validations: %w[required min_length]
  },
  "input" => {
    allow_id: true,
    required_attrs: %w[label],
    optional_attrs: %w[description placeholder value],
    validations: %w[required min_length]
  },
  "dropdown" => {
    allow_id: true,
    required_attrs: %w[label options],
    optional_attrs: %w[description multiple default],
    validations: %w[required]
  },
  "checkboxes" => {
    allow_id: true,
    required_attrs: %w[label options],
    optional_attrs: %w[description],
    validations: %w[required]
  }
}.freeze
FIELD_ID_PATTERN = /\A[A-Za-z0-9_-]+\z/.freeze
PLACEHOLDER_ONLY = /\A(?:todo|tbd|fixme|xxx|placeholder|example|n\/a|none|test|- \[ \]|<[^<>\n]+>|[-*•_.!?0-9\s()\[\]<>]+)\z/i.freeze
MIN_ISSUE_FORMS = 3
MIN_PR_HEADINGS = 5
TITLE_TYPES = %w[feat fix refactor test docs chore].freeze
TITLE_EXAMPLE_PATTERN = /\b(?:#{TITLE_TYPES.join("|")}):\s+([^\n]+)/.freeze
VERIFICATION_STATUSES = %w[PASS FAIL].push("NOT RUN").freeze
CLOSING_REF_PATTERN = /\b(?:Closes?|Fixes?|Resolves?):?\s+(?:[^\s#\/]+\/[^\s#]+)?#[^\s,.)]+/i.freeze
PARTIAL_REF_PATTERN = /\bPart of:?\s+(?:[^\s#\/]+\/[^\s#]+)?#[^\s,.)]+/i.freeze

def boolean?(value)
  value == true || value == false
end

def nonempty_string?(value)
  value.is_a?(String) && !value.strip.empty?
end

def meaningful_text?(value)
  nonempty_string?(value) && !PLACEHOLDER_ONLY.match?(value.strip)
end

def read_utf8(path, label, errors)
  content = File.read(path, encoding: "UTF-8")
  unless content.valid_encoding?
    errors << "#{label}: invalid UTF-8 encoding"
    return nil
  end
  content
rescue Errno::ENOENT
  errors << "#{label}: file not found"
  nil
end

def load_yaml_mapping(path, label, errors)
  content = read_utf8(path, label, errors)
  return nil unless content

  data = YAML.safe_load(content)
  unless data.is_a?(Hash) && data.keys.all? { |key| key.is_a?(String) }
    errors << "#{label}: top-level YAML must be a mapping with string keys"
    return nil
  end
  data
rescue Psych::Exception => e
  errors << "#{label}: invalid YAML (#{e.message})"
  nil
end

def validate_string_list_field(value, label, key, errors)
  items = if value.is_a?(String)
            value.split(",", -1).map(&:strip)
          elsif value.is_a?(Array)
            unless value.all? { |item| item.is_a?(String) }
              errors << "#{label}: '#{key}' entries must be strings"
              return
            end
            value.map(&:strip)
          else
            errors << "#{label}: '#{key}' must be an array or comma-delimited string"
            return
          end

  if items.empty? || items.any?(&:empty?)
    errors << "#{label}: '#{key}' must not be empty or contain blank entries"
    return
  end

  normalized = items.map(&:downcase)
  errors << "#{label}: '#{key}' contains duplicate entries" unless normalized.uniq == normalized
end

def validate_dropdown(attrs, prefix, errors)
  if attrs.key?("multiple") && !boolean?(attrs["multiple"])
    errors << "#{prefix}: attributes.multiple must be a boolean"
  end

  options = attrs["options"]
  unless options.is_a?(Array) && !options.empty? && options.all? { |opt| nonempty_string?(opt) }
    errors << "#{prefix}: dropdown attributes.options must be a non-empty array of strings"
    return
  end

  normalized = options.map { |opt| opt.strip.downcase }
  errors << "#{prefix}: dropdown attributes.options must be distinct" unless normalized.uniq == normalized

  return unless attrs.key?("default")

  default_idx = attrs["default"]
  unless default_idx.is_a?(Integer) && default_idx >= 0 && default_idx < options.length
    errors << "#{prefix}: dropdown attributes.default must be an integer index within options"
    return
  end

  if normalized.any? { |opt| opt == "none" || opt == "n/a" }
    errors << "#{prefix}: dropdown with default cannot include 'None' or 'n/a'"
  end
end

def validate_checkboxes(attrs, prefix, errors)
  options = attrs["options"]
  unless options.is_a?(Array) && !options.empty?
    errors << "#{prefix}: checkboxes attributes.options must be a non-empty array"
    return false
  end

  seen_labels = {}
  has_required_option = false
  options.each_with_index do |opt, idx|
    opt_prefix = "#{prefix}.options[#{idx}]"
    unless opt.is_a?(Hash) && opt.keys.all? { |key| key.is_a?(String) }
      errors << "#{opt_prefix}: option must be a mapping with string keys"
      next
    end
    unknown = opt.keys - %w[label required]
    errors << "#{opt_prefix}: unsupported option keys (#{unknown.join(', ')})" unless unknown.empty?
    if nonempty_string?(opt["label"])
      key = opt["label"].strip.downcase
      errors << "#{opt_prefix}: duplicate checkbox option label" if seen_labels[key]
      seen_labels[key] = true
    else
      errors << "#{opt_prefix}: option label must be a non-empty string"
    end
    if opt.key?("required")
      if boolean?(opt["required"])
        has_required_option = true if opt["required"]
      else
        errors << "#{opt_prefix}: option required must be a boolean"
      end
    end
  end
  has_required_option
end

def validate_element(element, index, label, seen_ids, seen_labels, errors)
  prefix = "#{label}: body[#{index}]"
  unless element.is_a?(Hash) && element.keys.all? { |key| key.is_a?(String) }
    errors << "#{prefix}: element must be a mapping with string keys"
    return [false, false]
  end

  unknown_keys = element.keys - ALLOWED_ELEMENT_KEYS
  errors << "#{prefix}: unsupported keys (#{unknown_keys.join(', ')})" unless unknown_keys.empty?

  type = element["type"]
  schema = ELEMENT_SCHEMA[type]
  unless schema
    errors << "#{prefix}: unsupported field type '#{type}'"
    return [false, false]
  end

  attrs = element["attributes"]
  unless attrs.is_a?(Hash) && attrs.keys.all? { |key| key.is_a?(String) }
    errors << "#{prefix}: attributes must be a mapping with string keys"
    return [false, false]
  end

  allowed_attrs = schema[:required_attrs] + schema[:optional_attrs]
  unknown_attrs = attrs.keys - allowed_attrs
  errors << "#{prefix}: unsupported attributes for #{type} (#{unknown_attrs.join(', ')})" unless unknown_attrs.empty?
  missing_attrs = schema[:required_attrs] - attrs.keys
  errors << "#{prefix}: missing required attributes for #{type} (#{missing_attrs.join(', ')})" unless missing_attrs.empty?

  unless schema[:allow_id]
    errors << "#{prefix}: #{type} element must not define 'id'" if element.key?("id")
    errors << "#{prefix}: #{type} element must not define 'validations'" if element.key?("validations")
    if attrs.key?("value") && !meaningful_text?(attrs["value"])
      errors << "#{prefix}: markdown attributes.value must contain meaningful text"
      return [false, false]
    end
    return [false, attrs.key?("value")]
  end

  field_id = element["id"]
  if !nonempty_string?(field_id)
    errors << "#{prefix}: field without id"
  elsif !FIELD_ID_PATTERN.match?(field_id)
    errors << "#{prefix}: invalid field id '#{field_id}' (use ASCII letters, digits, '-', or '_')"
  elsif seen_ids[field_id]
    errors << "#{label}: duplicate field id '#{field_id}'"
  else
    seen_ids[field_id] = true
  end

  field_label = attrs["label"]
  if attrs.key?("label")
    if nonempty_string?(field_label)
      norm_label = field_label.strip.downcase
      errors << "#{label}: duplicate field label '#{field_label.strip}'" if seen_labels[norm_label]
      seen_labels[norm_label] = true
    else
      errors << "#{prefix}: attributes.label must be a non-empty string"
    end
  end

  has_guidance = false
  %w[description placeholder].each do |hint_key|
    next unless attrs.key?(hint_key)

    hint = attrs[hint_key]
    if !meaningful_text?(hint)
      errors << "#{prefix}: attributes.#{hint_key} must contain meaningful guidance, not a placeholder"
    elsif nonempty_string?(field_label) && hint.strip.casecmp?(field_label.strip)
      errors << "#{prefix}: attributes.#{hint_key} must not merely repeat attributes.label"
    else
      has_guidance = true
    end
  end

  if attrs.key?("render") && !nonempty_string?(attrs["render"])
    errors << "#{prefix}: attributes.render must be a non-empty string"
  end

  required_flag = false
  if element.key?("validations")
    validations = element["validations"]
    if !validations.is_a?(Hash) || !validations.keys.all? { |key| key.is_a?(String) }
      errors << "#{prefix}: validations must be a mapping with string keys"
    else
      unknown_vals = validations.keys - schema[:validations]
      errors << "#{prefix}: unsupported validations for #{type} (#{unknown_vals.join(', ')})" unless unknown_vals.empty?
      if validations.key?("required")
        if boolean?(validations["required"])
          required_flag = validations["required"]
        else
          errors << "#{prefix}: validations.required must be a boolean"
        end
      end
      if validations.key?("min_length")
        min_len = validations["min_length"]
        unless min_len.is_a?(Integer) && min_len >= 0
          errors << "#{prefix}: validations.min_length must be a non-negative integer"
        end
      end
    end
  end

  if attrs.key?("value")
    if required_flag && %w[input textarea].include?(type)
      errors << "#{prefix}: required #{type} must not prefill attributes.value"
    elsif !meaningful_text?(attrs["value"])
      errors << "#{prefix}: attributes.value must contain meaningful text when specified"
    end
  end

  has_required_option = false
  validate_dropdown(attrs, prefix, errors) if type == "dropdown"
  has_required_option = validate_checkboxes(attrs, prefix, errors) if type == "checkboxes"

  [required_flag || has_required_option, has_guidance]
end

def validate_issue_form(path, seen_names, errors)
  label = File.basename(path)
  form = load_yaml_mapping(path, label, errors)
  return unless form

  if form.key?("projects")
    errors << "#{label}: 'projects' must not be hardcoded in organization default issue forms"
  end
  unknown = form.keys - ALLOWED_TOP_KEYS - ["projects"]
  errors << "#{label}: unsupported top-level keys (#{unknown.join(', ')})" unless unknown.empty?

  %w[name description body].each do |req_key|
    errors << "#{label}: missing required top-level key '#{req_key}'" unless form.key?(req_key)
  end

  if form.key?("name")
    name = form["name"]
    if !nonempty_string?(name) || name.strip.length <= 3
      errors << "#{label}: 'name' must be longer than 3 characters"
    else
      norm_name = name.strip.downcase
      errors << "#{label}: duplicate form name '#{name.strip}'" if seen_names[norm_name]
      seen_names[norm_name] = true
    end
  end

  if form.key?("description") && !meaningful_text?(form["description"])
    errors << "#{label}: 'description' must contain meaningful text"
  end
  if form.key?("title") && !nonempty_string?(form["title"])
    errors << "#{label}: 'title' must be a non-empty string"
  end
  if form.key?("type") && !meaningful_text?(form["type"])
    errors << "#{label}: 'type' must be a non-empty issue type name"
  end
  %w[labels assignees].each do |list_key|
    validate_string_list_field(form[list_key], label, list_key, errors) if form.key?(list_key)
  end

  body = form["body"]
  return unless form.key?("body")

  unless body.is_a?(Array) && !body.empty?
    errors << "#{label}: 'body' must be a non-empty array"
    return
  end

  seen_ids = {}
  seen_labels = {}
  required_count = 0
  guidance_count = 0
  body.each_with_index do |element, index|
    is_required, has_guidance = validate_element(element, index, label, seen_ids, seen_labels, errors)
    required_count += 1 if is_required
    guidance_count += 1 if has_guidance
  end

  errors << "#{label}: form must include at least one valid required input" if required_count.zero?
  errors << "#{label}: form must include meaningful guidance or examples" if guidance_count.zero?
end

def validate_config(path, errors)
  config = load_yaml_mapping(path, "config.yml", errors)
  return unless config

  unknown = config.keys - %w[blank_issues_enabled contact_links]
  errors << "config.yml: unsupported keys (#{unknown.join(', ')})" unless unknown.empty?
  unless config["blank_issues_enabled"] == true
    errors << "config.yml: blank_issues_enabled must remain true"
  end

  return unless config.key?("contact_links")

  links = config["contact_links"]
  unless links.is_a?(Array) && !links.empty?
    errors << "config.yml: contact_links must be a non-empty array"
    return
  end

  links.each_with_index do |item, idx|
    prefix = "config.yml: contact_links[#{idx}]"
    unless item.is_a?(Hash) && item.keys.all? { |key| key.is_a?(String) }
      errors << "#{prefix}: entry must be a mapping with string keys"
      next
    end
    if item.keys.sort != %w[about name url]
      errors << "#{prefix}: entry must define exactly name, url, and about"
    end
    errors << "#{prefix}: name must contain meaningful text" unless meaningful_text?(item["name"])
    errors << "#{prefix}: about must contain meaningful text" unless meaningful_text?(item["about"])
    begin
      uri = URI.parse(item["url"].to_s)
      unless uri.is_a?(URI::HTTP) && nonempty_string?(uri.host)
        errors << "#{prefix}: url must be an http or https URL with a host"
      end
    rescue URI::InvalidURIError
      errors << "#{prefix}: invalid url"
    end
  end
end

def extract_html_comments(text, errors)
  comments = []
  cursor = 0
  while cursor < text.length
    open_idx = text.index("<!--", cursor)
    close_idx = text.index("-->", cursor)
    if close_idx && (open_idx.nil? || close_idx < open_idx)
      errors << "pull_request_template.md: unexpected closing HTML comment '-->'"
      return comments
    end
    break unless open_idx

    end_idx = text.index("-->", open_idx + 4)
    unless end_idx
      errors << "pull_request_template.md: unclosed HTML comment '<!--'"
      return comments
    end
    comments << text[(open_idx + 4)...end_idx]
    cursor = end_idx + 3
  end
  comments
end

def validate_pr_template(path, errors)
  content = read_utf8(path, "pull_request_template.md", errors)
  return unless content

  without_fences = content.gsub(/^```.*?^```[ \t]*$/m, "")
  comments = extract_html_comments(without_fences, errors)
  visible = without_fences.gsub(/<!--.*?-->/m, "")

  headings = visible.scan(/^##[ \t]+(.+)$/).flatten.map(&:strip).reject(&:empty?)
  if headings.length < MIN_PR_HEADINGS
    errors << "pull_request_template.md: expected at least #{MIN_PR_HEADINGS} level-2 Markdown headings, found #{headings.length}"
  end
  normalized_headings = headings.map(&:downcase)
  if normalized_headings.uniq != normalized_headings
    errors << "pull_request_template.md: duplicate level-2 Markdown heading"
  end

  guidance = comments.map(&:strip).reject(&:empty?).join("\n")
  if guidance.empty?
    errors << "pull_request_template.md: missing HTML guidance comments"
    return
  end

  missing_types = TITLE_TYPES.reject { |type| /\b#{type}\b/.match?(guidance) }
  unless missing_types.empty?
    errors << "pull_request_template.md: title guidance missing types (#{missing_types.join(', ')})"
  end

  title_examples = guidance.scan(TITLE_EXAMPLE_PATTERN).flatten
  unless title_examples.any? { |summary| meaningful_text?(summary) }
    errors << "pull_request_template.md: title guidance must include a concrete non-placeholder example"
  end

  VERIFICATION_STATUSES.each do |status|
    pattern = /(?:^|[-*]\s+)#{Regexp.escape(status)}\s*[:·]\s*([^\n]+)/
    matches = guidance.scan(pattern).flatten.map(&:strip)
    unless matches.any? { |detail| detail.length >= 4 && !/\A[-*•_.!?0-9\s]+\z/.match?(detail) }
      errors << "pull_request_template.md: verification guidance must include a '#{status}' usage example"
    end
  end

  unless CLOSING_REF_PATTERN.match?(guidance)
    errors << "pull_request_template.md: related-issue guidance must include a closing keyword example (e.g. Closes #번호)"
  end
  unless PARTIAL_REF_PATTERN.match?(guidance)
    errors << "pull_request_template.md: related-issue guidance must include a non-closing reference example (e.g. Part of #번호)"
  end
end

root = File.expand_path(ARGV[0] || File.expand_path("..", __dir__))
issue_dir = File.join(root, ".github", "ISSUE_TEMPLATE")
errors = []
form_paths = []

if File.directory?(issue_dir)
  entries = Dir.children(issue_dir).sort
  entries.each do |entry|
    if entry.downcase.end_with?(".yaml")
      errors << "#{entry}: GitHub requires the '.yml' extension under .github/ISSUE_TEMPLATE"
    elsif entry.downcase.end_with?(".yml") && !entry.casecmp?("config.yml")
      form_paths << File.join(issue_dir, entry)
    end
  end
  if form_paths.length < MIN_ISSUE_FORMS
    errors << ".github/ISSUE_TEMPLATE: expected at least #{MIN_ISSUE_FORMS} YAML issue forms, found #{form_paths.length}"
  end
  seen_names = {}
  form_paths.each { |path| validate_issue_form(path, seen_names, errors) }
  validate_config(File.join(issue_dir, "config.yml"), errors)
else
  errors << ".github/ISSUE_TEMPLATE: directory not found"
end

validate_pr_template(File.join(root, ".github", "pull_request_template.md"), errors)

abort(errors.join("\n")) unless errors.empty?

puts "PASS: validated #{form_paths.length} issue forms, config.yml, and pull_request_template.md"
