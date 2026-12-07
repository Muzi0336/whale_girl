use crate::paths::Paths;
use serde_json::Value;
use std::error::Error;
use std::fmt;
use std::io::{Read, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

#[derive(Clone, Debug)]
pub struct OfflineSnapshot {
    pub node: PathBuf,
    pub script: PathBuf,
    pub app_root: PathBuf,
    pub env: Vec<(String, String)>,
    pub timeout: Duration,
}

impl OfflineSnapshot {
    pub fn resolve(paths: &Paths) -> Result<Self, OfflineError> {
        let node = std::env::var_os("WHALE_NODE")
            .map(PathBuf::from)
            .filter(|path| path.is_file())
            .or_else(|| {
                let bundled = paths.app_root.join("runtime/node");
                bundled.is_file().then_some(bundled)
            })
            .or_else(|| find_in_path("node"))
            .ok_or_else(|| OfflineError::new("找不到 Node；请使用安装包或设置 WHALE_NODE"))?;
        let script = paths.snapshot_script();
        if !script.is_file() {
            return Err(OfflineError::new(format!(
                "找不到离线配置脚本：{}",
                script.display()
            )));
        }
        Ok(Self {
            node,
            script,
            app_root: paths.app_root.clone(),
            env: paths.core_environment(),
            timeout: Duration::from_secs(12),
        })
    }

    pub fn read(&self) -> Result<Value, OfflineError> {
        self.invoke(None)
    }

    pub fn save(&self, request: &Value) -> Result<Value, OfflineError> {
        self.invoke(Some(request))
    }

    fn invoke(&self, request: Option<&Value>) -> Result<Value, OfflineError> {
        let mut command = Command::new(&self.node);
        command
            .arg(&self.script)
            .current_dir(&self.app_root)
            .envs(self.env.iter().map(|(key, value)| (key, value)))
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .stdin(if request.is_some() {
                Stdio::piped()
            } else {
                Stdio::null()
            });
        if request.is_some() {
            command.arg("--save");
        }
        let mut child = command
            .spawn()
            .map_err(|error| OfflineError::new(format!("无法启动离线配置进程：{error}")))?;
        if let Some(request) = request {
            let mut stdin = child
                .stdin
                .take()
                .ok_or_else(|| OfflineError::new("离线配置进程没有标准输入"))?;
            let write = serde_json::to_writer(&mut stdin, request)
                .map_err(|error| format!("序列化配置失败：{error}"))
                .and_then(|_| {
                    stdin
                        .write_all(b"\n")
                        .map_err(|error| format!("写入配置失败：{error}"))
                });
            if let Err(error) = write {
                let _ = child.kill();
                let _ = child.wait();
                return Err(OfflineError::new(error));
            }
        }

        let mut stdout = child
            .stdout
            .take()
            .ok_or_else(|| OfflineError::new("离线配置进程没有标准输出"))?;
        let mut stderr = child
            .stderr
            .take()
            .ok_or_else(|| OfflineError::new("离线配置进程没有标准错误"))?;
        let stdout_reader = thread::spawn(move || {
            let mut buffer = Vec::new();
            stdout.read_to_end(&mut buffer).map(|_| buffer)
        });
        let stderr_reader = thread::spawn(move || {
            let mut buffer = Vec::new();
            stderr.read_to_end(&mut buffer).map(|_| buffer)
        });

        let deadline = Instant::now() + self.timeout;
        let mut timed_out = false;
        let status = loop {
            match child.try_wait() {
                Ok(Some(status)) => break status,
                Ok(None) if Instant::now() < deadline => {
                    thread::sleep(Duration::from_millis(20));
                }
                Ok(None) => {
                    timed_out = true;
                    let _ = child.kill();
                    break child.wait().map_err(|error| {
                        OfflineError::new(format!("回收超时配置进程失败：{error}"))
                    })?;
                }
                Err(error) => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(OfflineError::new(format!("等待离线配置进程失败：{error}")));
                }
            }
        };
        let stdout = stdout_reader
            .join()
            .map_err(|_| OfflineError::new("读取离线配置输出失败"))?
            .map_err(|error| OfflineError::new(format!("读取离线配置输出失败：{error}")))?;
        let stderr = stderr_reader
            .join()
            .map_err(|_| OfflineError::new("读取离线配置错误输出失败"))?
            .map_err(|error| OfflineError::new(format!("读取离线配置错误输出失败：{error}")))?;
        if timed_out {
            return Err(OfflineError::new(format!(
                "离线配置进程超时（{} 秒），已终止并回收",
                self.timeout.as_secs()
            )));
        }
        if !status.success() {
            let detail = String::from_utf8_lossy(&stderr);
            return Err(OfflineError::new(if detail.trim().is_empty() {
                "离线配置进程失败".to_owned()
            } else {
                detail.trim().to_owned()
            }));
        }
        serde_json::from_slice(&stdout)
            .map_err(|error| OfflineError::new(format!("离线配置返回了无效 JSON：{error}")))
    }
}

fn find_in_path(name: &str) -> Option<PathBuf> {
    std::env::var_os("PATH").and_then(|paths| {
        std::env::split_paths(&paths)
            .map(|dir| dir.join(name))
            .find(|candidate| candidate.is_file())
    })
}

#[derive(Debug)]
pub struct OfflineError(String);

impl OfflineError {
    fn new(message: impl Into<String>) -> Self {
        Self(message.into())
    }
}

impl fmt::Display for OfflineError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl Error for OfflineError {}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn resolved_snapshot_carries_xdg_environment() {
        let root = std::env::temp_dir().join(format!("whale-offline-env-{}", std::process::id()));
        fs::create_dir_all(root.join("src/services")).unwrap();
        fs::write(root.join("server.js"), "").unwrap();
        fs::write(root.join("src/services/launcherSnapshot.js"), "").unwrap();
        let paths = Paths {
            app_root: root,
            config_home: PathBuf::from("/tmp/whale-config-test"),
            data_home: PathBuf::from("/tmp/whale-data-test"),
        };
        let snapshot = OfflineSnapshot::resolve(&paths).unwrap();
        assert!(snapshot.env.iter().any(|(key, value)| {
            key == "WHALE_CONFIG_HOME" && value == "/tmp/whale-config-test"
        }));
        assert!(
            snapshot
                .env
                .iter()
                .any(|(key, value)| key == "WHALE_DATA_HOME" && value == "/tmp/whale-data-test")
        );
    }

    #[test]
    fn timeout_kills_and_reaps_child() {
        let root =
            std::env::temp_dir().join(format!("whale-offline-timeout-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let script = root.join("block.sh");
        fs::write(&script, "#!/bin/sh\nexec sleep 30\n").unwrap();
        let snapshot = OfflineSnapshot {
            node: PathBuf::from("/bin/sh"),
            script,
            app_root: root,
            env: Vec::new(),
            timeout: Duration::from_millis(120),
        };
        let started = Instant::now();
        let error = snapshot.read().unwrap_err();
        assert!(error.to_string().contains("已终止并回收"));
        assert!(started.elapsed() < Duration::from_secs(2));
    }
}
