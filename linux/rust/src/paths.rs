use std::env;
use std::error::Error;
use std::fmt;
use std::path::{Path, PathBuf};

const APP_NAME: &str = "whale-girl";

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Paths {
    pub app_root: PathBuf,
    pub config_home: PathBuf,
    pub data_home: PathBuf,
}

impl Paths {
    pub fn resolve() -> Result<Self, PathError> {
        let values = env::vars().collect::<Vec<_>>();
        let home = env::var_os("HOME")
            .map(PathBuf::from)
            .or_else(|| env::current_dir().ok())
            .ok_or_else(|| PathError::new("无法确定用户主目录"))?;
        let executable = env::current_exe().ok();
        Self::resolve_from_with_executable(&home, &values, executable.as_deref())
    }

    pub fn resolve_from(base: &Path, env: &[(String, String)]) -> Result<Self, PathError> {
        let executable = env::current_exe().ok();
        Self::resolve_from_with_executable(base, env, executable.as_deref())
    }

    fn resolve_from_with_executable(
        base: &Path,
        env: &[(String, String)],
        executable: Option<&Path>,
    ) -> Result<Self, PathError> {
        let lookup = |key: &str| {
            env.iter()
                .find(|(name, _)| name == key)
                .map(|(_, value)| value.as_str())
        };
        let app_root = match lookup("WHALE_APP_ROOT") {
            Some(value) if !value.trim().is_empty() => normalize_path(value, base)?,
            _ => discover_app_root(base, executable),
        };
        let config_home = configured_home(
            lookup("WHALE_CONFIG_HOME"),
            lookup("XDG_CONFIG_HOME"),
            base,
            ".config",
        )?;
        let data_home = configured_home(
            lookup("WHALE_DATA_HOME"),
            lookup("XDG_DATA_HOME"),
            base,
            ".local/share",
        )?;
        Ok(Self {
            app_root,
            config_home,
            data_home,
        })
    }

    pub fn config_file(&self) -> PathBuf {
        self.config_home.join("config.json")
    }

    pub fn launcher_log(&self) -> PathBuf {
        self.data_home.join("linux-launcher.log")
    }

    pub fn snapshot_script(&self) -> PathBuf {
        self.app_root.join("src/services/launcherSnapshot.js")
    }

    pub fn core_environment(&self) -> Vec<(String, String)> {
        let mut out = env::vars().collect::<Vec<_>>();
        set_env(
            &mut out,
            "WHALE_CONFIG_HOME",
            self.config_home.to_string_lossy().as_ref(),
        );
        set_env(
            &mut out,
            "WHALE_DATA_HOME",
            self.data_home.to_string_lossy().as_ref(),
        );
        let version = env::var("WHALE_PACKAGE_VERSION")
            .ok()
            .filter(|value| !value.trim().is_empty())
            .unwrap_or_else(|| {
                std::fs::read_to_string(self.app_root.join("linux/package.json"))
                    .ok()
                    .and_then(|raw| serde_json::from_str::<serde_json::Value>(&raw).ok())
                    .and_then(|value| {
                        value
                            .get("version")
                            .and_then(|version| version.as_str())
                            .map(str::to_owned)
                    })
                    .unwrap_or_else(|| "0.1.0".to_owned())
            });
        set_env(&mut out, "WHALE_PACKAGE_VERSION", &version);
        out
    }
}

fn discover_app_root(base: &Path, executable: Option<&Path>) -> PathBuf {
    if let Some(exe) = executable {
        for ancestor in exe.ancestors().skip(1) {
            if ancestor.join("server.js").is_file() {
                return ancestor.to_path_buf();
            }
        }
    }
    for ancestor in base.ancestors() {
        if ancestor.join("server.js").is_file() {
            return ancestor.to_path_buf();
        }
    }
    let opt = Path::new("/opt").join(APP_NAME);
    if opt.join("server.js").is_file() {
        return opt;
    }
    base.to_path_buf()
}

fn configured_home(
    explicit: Option<&str>,
    xdg: Option<&str>,
    base: &Path,
    fallback: &str,
) -> Result<PathBuf, PathError> {
    if let Some(raw) = explicit.filter(|value| !value.trim().is_empty()) {
        return normalize_path(raw, base);
    }
    let root = match xdg.filter(|value| !value.trim().is_empty()) {
        Some(raw) => normalize_path(raw, base)?,
        None => base.join(fallback),
    };
    Ok(root.join(APP_NAME))
}

fn normalize_path(raw: &str, base: &Path) -> Result<PathBuf, PathError> {
    let value = raw.trim();
    if value.is_empty() {
        return Err(PathError::new("路径不能为空"));
    }
    let expanded = if value == "~" {
        base.to_path_buf()
    } else if let Some(rest) = value.strip_prefix("~/") {
        base.join(rest)
    } else {
        PathBuf::from(value)
    };
    Ok(if expanded.is_absolute() {
        expanded
    } else {
        base.join(expanded)
    })
}

fn set_env(env: &mut Vec<(String, String)>, key: &str, value: &str) {
    env.retain(|(name, _)| name != key);
    env.push((key.to_owned(), value.to_owned()));
}

#[derive(Debug)]
pub struct PathError(String);

impl PathError {
    fn new(message: impl Into<String>) -> Self {
        Self(message.into())
    }
}

impl fmt::Display for PathError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl Error for PathError {}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn xdg_paths_append_app_name() {
        let root = std::env::temp_dir().join(format!("whale-paths-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        fs::write(root.join("server.js"), "console.log('fixture')").unwrap();
        let env = vec![
            ("WHALE_APP_ROOT".into(), root.to_string_lossy().into_owned()),
            ("XDG_CONFIG_HOME".into(), "/tmp/xdg-config".into()),
            ("XDG_DATA_HOME".into(), "/tmp/xdg-data".into()),
        ];
        let paths = Paths::resolve_from(&root, &env).unwrap();
        assert_eq!(
            paths.config_home,
            PathBuf::from("/tmp/xdg-config/whale-girl")
        );
        assert_eq!(paths.data_home, PathBuf::from("/tmp/xdg-data/whale-girl"));
    }

    #[test]
    fn explicit_paths_win_over_xdg() {
        let root = std::env::temp_dir();
        let env = vec![
            ("WHALE_APP_ROOT".into(), root.to_string_lossy().into_owned()),
            ("XDG_CONFIG_HOME".into(), "/tmp/ignored-config".into()),
            ("WHALE_CONFIG_HOME".into(), "/tmp/whale-config".into()),
            ("WHALE_DATA_HOME".into(), "/tmp/whale-data".into()),
        ];
        let paths = Paths::resolve_from(&root, &env).unwrap();
        assert_eq!(paths.config_home, PathBuf::from("/tmp/whale-config"));
        assert_eq!(paths.data_home, PathBuf::from("/tmp/whale-data"));
    }

    #[test]
    fn discovers_repository_root_from_nested_binary_path() {
        let root = std::env::temp_dir().join(format!("whale-root-{}", std::process::id()));
        let nested = root.join("linux/rust/target/debug");
        fs::create_dir_all(&nested).unwrap();
        fs::write(root.join("server.js"), "console.log('fixture')").unwrap();
        let executable = nested.join("whale-girl-launcher");
        let paths = Paths::resolve_from_with_executable(&nested, &[], Some(&executable)).unwrap();
        assert_eq!(paths.app_root, root);
    }

    #[test]
    fn executable_root_wins_over_current_directory() {
        let base = std::env::temp_dir().join(format!("whale-cwd-{}", std::process::id()));
        let executable_root =
            std::env::temp_dir().join(format!("whale-exe-{}", std::process::id()));
        let nested = executable_root.join("linux/rust/target/debug");
        fs::create_dir_all(&base).unwrap();
        fs::create_dir_all(&nested).unwrap();
        fs::write(base.join("server.js"), "").unwrap();
        fs::write(executable_root.join("server.js"), "").unwrap();
        let executable = nested.join("whale-girl-launcher");
        let paths = Paths::resolve_from_with_executable(&base, &[], Some(&executable)).unwrap();
        assert_eq!(paths.app_root, executable_root);
    }
}
