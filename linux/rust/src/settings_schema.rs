use serde_json::{Map, Value, json};
use std::sync::OnceLock;

const WINDOWS_SETTINGS_JSON: &str = include_str!("../resources/windows-settings.json");

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum FieldKind {
    Bool,
    Number,
    Text,
    Multiline,
    Secret,
    Select,
    Slider,
    SliderInput,
    SelectNumber,
    MultiSelect,
    File,
    Color,
}

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum FieldTarget {
    Config,
    Settings,
    LauncherJson,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct FieldOption {
    pub value: String,
    pub label: String,
}

#[derive(Clone, Debug)]
pub struct FieldSpec {
    pub group: String,
    pub path: String,
    pub label: String,
    pub kind: FieldKind,
    pub target: FieldTarget,
    pub hint: String,
    pub min: Option<f64>,
    pub max: Option<f64>,
    pub input_min: Option<f64>,
    pub input_max: Option<f64>,
    pub step: f64,
    pub options: Vec<FieldOption>,
    pub unit: String,
    pub integer: bool,
    pub editable: bool,
    pub multiple: bool,
    pub value_type: String,
    pub options_source: Option<String>,
    pub read_path: Option<String>,
    pub request_path: Option<String>,
    pub blank_means_unchanged: bool,
    pub status_projection: bool,
}

impl FieldSpec {
    pub fn is_secret(&self) -> bool {
        self.kind == FieldKind::Secret
    }

    pub fn numeric(&self) -> bool {
        matches!(
            self.kind,
            FieldKind::Number
                | FieldKind::Slider
                | FieldKind::SliderInput
                | FieldKind::SelectNumber
        )
    }
}

#[derive(Clone, Debug)]
pub struct GroupSpec {
    pub id: String,
    pub section: String,
    pub title: String,
    pub note: String,
    pub layout: String,
    pub save_mode: String,
    pub fields: Vec<FieldSpec>,
}

#[derive(Clone, Debug)]
pub struct SettingsSchema {
    pub groups: Vec<GroupSpec>,
    pub request_profiles: Value,
    pub actions: Value,
    pub special_ui: Value,
}

impl SettingsSchema {
    pub fn fields(&self) -> impl Iterator<Item = &FieldSpec> {
        self.groups.iter().flat_map(|group| group.fields.iter())
    }

    pub fn find(&self, path: &str) -> Option<&FieldSpec> {
        self.fields().find(|field| field.path == path)
    }

    pub fn group(&self, id: &str) -> Option<&GroupSpec> {
        self.groups.iter().find(|group| group.id == id)
    }
}

pub fn schema() -> &'static SettingsSchema {
    static SCHEMA: OnceLock<SettingsSchema> = OnceLock::new();
    SCHEMA.get_or_init(|| parse_schema(WINDOWS_SETTINGS_JSON).expect("windows-settings.json 无效"))
}

fn parse_schema(raw: &str) -> Result<SettingsSchema, String> {
    let root: Value =
        serde_json::from_str(raw).map_err(|error| format!("设置 schema JSON 无效：{error}"))?;
    let groups_value = root
        .get("groups")
        .and_then(Value::as_array)
        .ok_or_else(|| "设置 schema 缺少 groups".to_owned())?;
    let mut groups = Vec::with_capacity(groups_value.len());
    for group in groups_value {
        let id = string(group, "id")?;
        let mut fields = Vec::new();
        for field in group
            .get("fields")
            .and_then(Value::as_array)
            .ok_or_else(|| format!("{id} 缺少 fields"))?
        {
            fields.push(parse_field(&id, field)?);
        }
        groups.push(GroupSpec {
            id,
            section: string(group, "section")?,
            title: string(group, "title")?,
            note: optional_string(group, "note").unwrap_or_default(),
            layout: optional_string(group, "layout").unwrap_or_else(|| "list".to_owned()),
            save_mode: optional_string(group, "saveMode").unwrap_or_default(),
            fields,
        });
    }
    Ok(SettingsSchema {
        groups,
        request_profiles: root
            .get("requestProfiles")
            .cloned()
            .unwrap_or_else(|| Value::Array(Vec::new())),
        actions: root.get("actions").cloned().unwrap_or_default(),
        special_ui: root.get("specialUi").cloned().unwrap_or_default(),
    })
}

fn parse_field(group: &str, value: &Value) -> Result<FieldSpec, String> {
    let interface = value.get("interface").unwrap_or(&Value::Null);
    let target = match optional_string(interface, "kind").as_deref() {
        Some("config-patch") => FieldTarget::Config,
        Some("settings") => FieldTarget::Settings,
        Some("launcher-json") => FieldTarget::LauncherJson,
        Some(other) => return Err(format!("未知设置接口类型：{other}")),
        None => return Err(format!("{} 缺少 interface.kind", string(value, "path")?)),
    };
    let kind = match string(value, "kind")?.as_str() {
        "bool" => FieldKind::Bool,
        "num" => FieldKind::Number,
        "text" => FieldKind::Text,
        "multiline" => FieldKind::Multiline,
        "secret" => FieldKind::Secret,
        "select" => FieldKind::Select,
        "slider" => FieldKind::Slider,
        "sliderInput" => FieldKind::SliderInput,
        "selectnum" => FieldKind::SelectNumber,
        "multiselect" => FieldKind::MultiSelect,
        "file" => FieldKind::File,
        "color" => FieldKind::Color,
        other => return Err(format!("未知控件类型：{other}")),
    };
    let options = value
        .get("options")
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(|item| {
                    let value = item.get("value")?.as_str()?.to_owned();
                    let label = item
                        .get("label")
                        .and_then(Value::as_str)
                        .unwrap_or(&value)
                        .to_owned();
                    Some(FieldOption { value, label })
                })
                .collect()
        })
        .unwrap_or_default();
    let step = value
        .get("step")
        .and_then(Value::as_f64)
        .or_else(|| match kind {
            FieldKind::Slider | FieldKind::SliderInput => Some(1.0),
            _ => None,
        })
        .unwrap_or(1.0);
    Ok(FieldSpec {
        group: group.to_owned(),
        path: string(value, "path")?,
        label: string(value, "label")?,
        kind,
        target,
        hint: optional_string(value, "hint").unwrap_or_default(),
        min: optional_number(value, "min"),
        max: optional_number(value, "max"),
        input_min: optional_number(value, "inputMin"),
        input_max: optional_number(value, "inputMax"),
        step,
        options,
        unit: optional_string(value, "unit").unwrap_or_default(),
        integer: value
            .get("isInteger")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        editable: value
            .get("editable")
            .and_then(Value::as_bool)
            .unwrap_or(true),
        multiple: value
            .get("multiple")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        value_type: optional_string(value, "valueType").unwrap_or_else(|| "string".to_owned()),
        options_source: optional_string(value, "optionsSource"),
        read_path: optional_string(interface, "readPath"),
        request_path: optional_string(interface, "requestPath"),
        blank_means_unchanged: interface
            .get("blankMeansUnchanged")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        status_projection: interface
            .get("statusProjection")
            .and_then(Value::as_bool)
            .unwrap_or(false),
    })
}

fn string(value: &Value, key: &str) -> Result<String, String> {
    value
        .get(key)
        .and_then(Value::as_str)
        .map(str::to_owned)
        .ok_or_else(|| format!("缺少字符串字段 {key}"))
}

fn optional_string(value: &Value, key: &str) -> Option<String> {
    value
        .get(key)
        .and_then(Value::as_str)
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
}

fn optional_number(value: &Value, key: &str) -> Option<f64> {
    value.get(key).and_then(Value::as_f64)
}

pub fn config_field_value(
    field: &FieldSpec,
    raw: &str,
    original: &Value,
) -> Result<Option<Value>, String> {
    let text = raw.trim();
    if field.is_secret() && text.is_empty() {
        return Ok(None);
    }
    if text.is_empty()
        && matches!(
            field.kind,
            FieldKind::Number
                | FieldKind::Slider
                | FieldKind::SliderInput
                | FieldKind::SelectNumber
        )
    {
        return Err(format!("{}：要填数字", field.label));
    }
    let value = match field.kind {
        FieldKind::Bool => Value::Bool(parse_bool(text)),
        FieldKind::Number | FieldKind::SelectNumber => {
            if field.integer {
                let number = text
                    .parse::<i64>()
                    .map_err(|_| format!("{}：要填整数", field.label))?;
                check_range(field, number as f64)?;
                json!(number)
            } else {
                let number = text
                    .parse::<f64>()
                    .map_err(|_| format!("{}：要填数字", field.label))?;
                check_range(field, number)?;
                json!(number)
            }
        }
        FieldKind::Slider | FieldKind::SliderInput => {
            let number = text
                .parse::<f64>()
                .map_err(|_| format!("{}：要填数字", field.label))?;
            check_range(field, number)?;
            json!(number)
        }
        FieldKind::Multiline | FieldKind::MultiSelect => Value::Array(
            text.lines()
                .flat_map(|line| line.split(','))
                .map(str::trim)
                .filter(|item| !item.is_empty())
                .map(|item| Value::String(item.to_owned()))
                .collect(),
        ),
        FieldKind::Text
        | FieldKind::Secret
        | FieldKind::Select
        | FieldKind::File
        | FieldKind::Color => {
            if text.is_empty() && original.is_array() {
                Value::Array(Vec::new())
            } else {
                Value::String(text.to_owned())
            }
        }
    };
    Ok(Some(value))
}

fn parse_bool(text: &str) -> bool {
    matches!(
        text.to_ascii_lowercase().as_str(),
        "true" | "1" | "yes" | "on"
    )
}

fn check_range(field: &FieldSpec, value: f64) -> Result<(), String> {
    if !value.is_finite() {
        return Err(format!("{}：要填有效数字", field.label));
    }
    if let Some(min) = field.min {
        if value < min {
            return Err(format!("{} 不能小于 {min}", field.label));
        }
    }
    if let Some(max) = field.max {
        if value > max {
            return Err(format!("{} 不能大于 {max}", field.label));
        }
    }
    Ok(())
}

pub fn build_config_patch(
    values: &[(String, String)],
    config: &Value,
) -> Result<Map<String, Value>, Vec<String>> {
    let mut patch = Map::new();
    let mut errors = Vec::new();
    for (path, raw) in values {
        let Some(field) = schema().find(path) else {
            errors.push(format!("未知设置项：{path}"));
            continue;
        };
        if field.target != FieldTarget::Config {
            continue;
        }
        match config_field_value(field, raw, &dotted(config, path)) {
            Ok(Some(value)) => {
                patch.insert(path.clone(), value);
            }
            Ok(None) => {}
            Err(error) => errors.push(error),
        }
    }
    if errors.is_empty() {
        Ok(patch)
    } else {
        Err(errors)
    }
}

pub fn dotted(root: &Value, path: &str) -> Value {
    let mut current = root;
    for part in path.split('.') {
        let Some(next) = current.get(part) else {
            return Value::Null;
        };
        current = next;
    }
    current.clone()
}

pub fn value_text(value: &Value) -> String {
    match value {
        Value::Null => String::new(),
        Value::String(value) => value.clone(),
        Value::Bool(value) => value.to_string(),
        Value::Number(value) => value.to_string(),
        Value::Array(items) => items
            .iter()
            .map(value_text)
            .filter(|item| !item.is_empty())
            .collect::<Vec<_>>()
            .join("\n"),
        Value::Object(_) => serde_json::to_string(value).unwrap_or_default(),
    }
}

pub fn find(path: &str) -> Option<&'static FieldSpec> {
    schema().find(path)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn authoritative_schema_has_expected_coverage() {
        let schema = schema();
        assert_eq!(schema.groups.len(), 11);
        assert_eq!(schema.fields().count(), 76);
        let paths = schema
            .fields()
            .map(|field| field.path.as_str())
            .collect::<HashSet<_>>();
        assert_eq!(paths.len(), 76);
        for required in [
            "provider",
            "apiKey",
            "voice.apiKey",
            "agentTools.plugins",
            "memory.dialogueBudget",
            "server.port",
            "websearch.api.providers",
            "theme",
            "backdrop",
            "accentColor",
        ] {
            assert!(paths.contains(required), "missing {required}");
        }
    }

    #[test]
    fn all_control_and_interface_types_are_parsed() {
        let schema = schema();
        let kinds = schema
            .fields()
            .map(|field| field.kind)
            .collect::<HashSet<_>>();
        for kind in [
            FieldKind::Bool,
            FieldKind::Number,
            FieldKind::Text,
            FieldKind::Multiline,
            FieldKind::Secret,
            FieldKind::Select,
            FieldKind::Slider,
            FieldKind::SliderInput,
            FieldKind::SelectNumber,
            FieldKind::MultiSelect,
            FieldKind::File,
            FieldKind::Color,
        ] {
            assert!(kinds.contains(&kind), "missing kind {kind:?}");
        }
        let targets = schema
            .fields()
            .map(|field| field.target)
            .collect::<HashSet<_>>();
        assert_eq!(
            targets,
            HashSet::from([
                FieldTarget::Config,
                FieldTarget::Settings,
                FieldTarget::LauncherJson
            ])
        );
    }

    #[test]
    fn config_patch_omits_blank_secrets_and_preserves_types() {
        let config = json!({"voice":{"apiKey":""}});
        let patch = build_config_patch(
            &[
                ("voice.apiKey".into(), String::new()),
                ("voice.timeoutMs".into(), "90000".into()),
                ("features.envContext".into(), "true".into()),
                ("wechat.ignoreSenders".into(), "微信团队\n订阅号".into()),
            ],
            &config,
        )
        .unwrap();
        assert!(!patch.contains_key("voice.apiKey"));
        assert_eq!(patch["voice.timeoutMs"], json!(90000));
        assert_eq!(patch["features.envContext"], json!(true));
        assert_eq!(patch["wechat.ignoreSenders"], json!(["微信团队", "订阅号"]));
    }

    #[test]
    fn range_errors_identify_field() {
        let field = find("group.cooldownSec").unwrap();
        let error = config_field_value(field, "3601", &Value::Null).expect_err("range should fail");
        assert!(error.contains("两次回复冷却"));
    }
}
