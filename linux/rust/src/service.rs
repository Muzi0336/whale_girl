use crate::api::ApiClient;
use crate::paths::Paths;
use std::error::Error;
use std::fmt;
use std::fs;
use std::fs::OpenOptions;
use std::io::Write;
use std::os::raw::c_int;
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, mpsc};
use std::thread;
use std::time::{Duration, Instant};

const UNIT: &str = "whale-girl.service";
const SIGTERM: c_int = 15;
const SIGKILL: c_int = 9;
const PR_SET_PDEATHSIG: c_int = 1;
const SIGINT: c_int = 2;
const SIG_ERR: usize = usize::MAX;
const USER_UNIT_DIR: &str = "systemd/user";
const DROPIN_DIR: &str = "whale-girl.service.d";
const DROPIN_NAME: &str = "90-whale-girl-paths.conf";
const DROPIN_MARKER: &str = "# Managed by Whale Girl Linux launcher. Contains resolved paths only.";

static SERVICE_STOP: AtomicBool = AtomicBool::new(false);

unsafe extern "C" {
    fn kill(pid: c_int, signal: c_int) -> c_int;
    fn prctl(option: c_int, arg2: usize, arg3: usize, arg4: usize, arg5: usize) -> c_int;
    fn signal(signal: c_int, handler: usize) -> usize;
}

#[derive(Clone, Copy)]
struct LifecycleTimings {
    start: Duration,
    poll: Duration,
    bridge_grace: Duration,
    shutdown_grace: Duration,
    term_grace: Duration,
    kill_grace: Duration,
}

impl Default for LifecycleTimings {
    fn default() -> Self {
        Self {
            start: Duration::from_secs(10),
            poll: Duration::from_millis(120),
            bridge_grace: Duration::from_millis(700),
            shutdown_grace: Duration::from_secs(5),
            term_grace: Duration::from_secs(2),
            kill_grace: Duration::from_secs(2),
        }
    }
}

#[derive(Default)]
struct Processes {
    core: Option<Child>,
    bridge: Option<Child>,
}

struct ProcessSpawner {
    sender: mpsc::Sender<SpawnRequest>,
    worker: Option<thread::JoinHandle<()>>,
}

enum SpawnRequest {
    Command {
        command: Command,
        reply: mpsc::Sender<std::io::Result<Child>>,
    },
    Shutdown,
}

impl ProcessSpawner {
    fn new() -> Result<Self, ServiceError> {
        let (sender, receiver) = mpsc::channel();
        let worker = thread::Builder::new()
            .name("whale-process-supervisor".to_owned())
            .spawn(move || {
                while let Ok(request) = receiver.recv() {
                    match request {
                        SpawnRequest::Command { command, reply } => {
                            spawn_and_reply(command, reply);
                        }
                        SpawnRequest::Shutdown => break,
                    }
                }
            })
            .map_err(|error| ServiceError::new(format!("创建进程 supervisor 失败：{error}")))?;
        Ok(Self {
            sender,
            worker: Some(worker),
        })
    }

    fn spawn(&self, command: Command) -> Result<Child, ServiceError> {
        let (reply, response) = mpsc::channel();
        self.sender
            .send(SpawnRequest::Command { command, reply })
            .map_err(|_| ServiceError::new("进程 supervisor 已退出"))?;
        response
            .recv_timeout(Duration::from_secs(30))
            .map_err(|error| {
                ServiceError::new(format!("等待进程 supervisor 返回启动结果失败：{error}"))
            })?
            .map_err(|error| ServiceError::new(format!("启动子进程失败：{error}")))
    }
}

fn spawn_and_reply(mut command: Command, reply: mpsc::Sender<std::io::Result<Child>>) {
    let result = command.spawn();
    if let Err(send_error) = reply.send(result)
        && let Ok(child) = send_error.0
    {
        let mut slot = Some(child);
        let _ = force_terminate(&mut slot);
        if let Some(mut child) = slot {
            signal_child(&child, SIGKILL);
            let _ = child.wait();
        }
    }
}

impl Drop for ProcessSpawner {
    fn drop(&mut self) {
        let _ = self.sender.send(SpawnRequest::Shutdown);
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

#[derive(Clone, Copy)]
enum StopKind {
    Core,
    Bridge,
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum ServiceMode {
    Auto,
    Embedded,
}

pub struct ServiceController {
    paths: Paths,
    api: ApiClient,
    processes: Mutex<Processes>,
    environment: Vec<(String, String)>,
    timings: LifecycleTimings,
    mode: ServiceMode,
    spawner: Mutex<Option<ProcessSpawner>>,
}

impl ServiceController {
    pub fn new(paths: Paths, api: ApiClient) -> Self {
        Self {
            paths,
            api,
            processes: Mutex::new(Processes::default()),
            environment: std::env::vars().collect(),
            timings: LifecycleTimings::default(),
            mode: ServiceMode::Auto,
            spawner: Mutex::new(None),
        }
    }

    pub fn online(&self) -> bool {
        self.api
            .get("/api/config")
            .ok()
            .is_some_and(|response| config_matches_paths(&response, &self.paths))
    }

    pub fn healthy(&self) -> bool {
        self.observed_health().is_ok()
    }

    pub fn core_running(&self) -> bool {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        child_running(&mut guard.core)
    }

    pub fn bridge_running(&self) -> bool {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        child_running(&mut guard.bridge)
    }

    /// Start the kernel first, wait for a real `/healthz` response from that
    /// process, then start the Linux bridge. The bridge is never started from
    /// the mere existence of a process handle.
    pub fn start(&self) -> Result<String, ServiceError> {
        self.ensure_directories()?;
        if self.online() {
            self.wait_for_health()?;
            if self.systemd_mode() {
                return Ok("systemd 服务正在运行（内核和微信桥由服务托管）".to_owned());
            }
            let bridge_started = self.start_bridge()?;
            return Ok(if bridge_started {
                "内核已在运行，微信桥已启动".to_owned()
            } else {
                "内核和微信桥已在运行".to_owned()
            });
        }

        if self.core_running() {
            self.wait_for_health()?;
            if self.systemd_mode() {
                return Ok("systemd 服务正在运行（内核和微信桥由服务托管）".to_owned());
            }
            let bridge_started = self.start_bridge()?;
            return Ok(if bridge_started {
                "内核已就绪，微信桥已启动".to_owned()
            } else {
                "内核和微信桥已在运行".to_owned()
            });
        }

        let systemd = self.systemd_mode();
        if systemd {
            self.set_systemd_paths()?;
            self.run_systemctl(&["start", UNIT])?;
            self.wait_for_health()?;
            return Ok("已通过 systemd 启动无界面服务（内核和微信桥）".to_owned());
        } else {
            self.spawn_core()?;
        }
        self.wait_for_health()?;
        let bridge_started = self.start_bridge()?;
        Ok(match bridge_started {
            true => "已启动内嵌内核和微信桥".to_owned(),
            false => "已启动内嵌内核，微信桥已在运行".to_owned(),
        })
    }

    pub fn start_bridge(&self) -> Result<bool, ServiceError> {
        if self.systemd_mode() {
            return Err(ServiceError::new(
                "systemd 模式下微信桥由无界面服务托管，GUI 不重复启动",
            ));
        }
        let health_pid = self.observed_health().map_err(|error| {
            ServiceError::new(format!("内核尚未通过健康检查，不能启动微信桥：{error}"))
        })?;
        let _ = health_pid;

        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        if child_running(&mut guard.bridge) {
            return Ok(false);
        }
        reap_if_exited(&mut guard.bridge)?;
        let python = python_executable(&self.paths, &self.environment)
            .ok_or_else(|| ServiceError::new("找不到 Python 3，微信桥无法启动"))?;
        let log = OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.paths.data_home.join("linux-bridge.log"))
            .map_err(|error| ServiceError::new(format!("打开微信桥日志失败：{error}")))?;
        let stderr = log
            .try_clone()
            .map_err(|error| ServiceError::new(format!("复制微信桥日志句柄失败：{error}")))?;
        let mut command = self.command(&python);
        let pythonpath = bridge_pythonpath(&self.paths, &self.environment);
        let bot_url = self
            .api
            .try_base_url()
            .map_err(|error| ServiceError::new(format!("读取内核端口失败：{error}")))?;
        command
            .args(["-B", "-m", "bridge_linux", "--daemon", "--manage-wechat"])
            .current_dir(&self.paths.app_root)
            .env("WHALE_BOT_URL", bot_url)
            .env("PYTHONPATH", pythonpath)
            .stdin(Stdio::null())
            .stdout(Stdio::from(log))
            .stderr(Stdio::from(stderr));
        configure_child(&mut command);
        let child = self
            .spawn_child(command)
            .map_err(|error| ServiceError::new(format!("启动微信桥失败：{error}")))?;
        guard.bridge = Some(child);
        drop(guard);

        thread::sleep(self.timings.bridge_grace);
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        if let Some(status) = take_exited(&mut guard.bridge)? {
            return Err(ServiceError::new(format!(
                "微信桥启动后立即退出（{status}），请查看 linux-bridge.log"
            )));
        }
        Ok(true)
    }

    /// Stop bridge first, then the kernel. A stop request only succeeds after
    /// both child handles have reached a confirmed exit state.
    pub fn stop(&self) -> Result<String, ServiceError> {
        let bridge_result = self.stop_bridge();
        let core_result = self.stop_core();
        match (bridge_result, core_result) {
            (Ok(_), Ok(core_stopped)) => Ok(if core_stopped {
                "微信桥和内嵌内核已停止".to_owned()
            } else {
                "微信桥已停止；内核未由本控制台启动".to_owned()
            }),
            (Err(bridge), Ok(_)) => Err(ServiceError::new(format!(
                "微信桥未确认停止；内核已停止。{bridge}"
            ))),
            (Ok(_), Err(core)) => Err(ServiceError::new(format!("微信桥已停止，但{core}"))),
            (Err(bridge), Err(core)) => Err(ServiceError::new(format!(
                "微信桥未确认停止：{bridge}；内核未确认停止：{core}"
            ))),
        }
    }

    pub fn stop_bridge(&self) -> Result<bool, ServiceError> {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        terminate_child(&mut guard.bridge, StopKind::Bridge, self.timings)
    }

    pub fn restart(&self) -> Result<String, ServiceError> {
        self.stop()?;
        self.start()
    }

    pub fn restart_bridge(&self) -> Result<String, ServiceError> {
        self.stop_bridge()?;
        self.start_bridge()?;
        Ok("微信桥已重启".to_owned())
    }

    pub fn set_autostart(&self, enabled: bool) -> Result<String, ServiceError> {
        if !self.systemd_mode() {
            return Err(ServiceError::new(
                "AppImage/源码模式不提供 systemd 开机自启",
            ));
        }
        if enabled {
            self.persist_systemd_autostart_paths(true)?;
            self.set_systemd_paths()?;
            self.run_systemctl(&["daemon-reload"])?;
            self.run_systemctl(autostart_args(true))?;
            self.run_systemctl(&["restart", UNIT])?;
            self.wait_for_health()?;
            Ok("已开启开机自启并启动无界面服务（内核和微信桥）".to_owned())
        } else {
            self.stop_bridge()?;
            self.run_systemctl(autostart_args(false))?;
            let changed = self.persist_systemd_autostart_paths(false)?;
            if changed {
                self.run_systemctl(&["daemon-reload"])?;
            }
            let mut guard = self
                .processes
                .lock()
                .unwrap_or_else(|error| error.into_inner());
            let _ = terminate_child(&mut guard.core, StopKind::Core, self.timings)?;
            Ok("已关闭开机自启并停止服务".to_owned())
        }
    }

    fn stop_core(&self) -> Result<bool, ServiceError> {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let direct = terminate_child(&mut guard.core, StopKind::Core, self.timings)?;
        drop(guard);
        if self.systemd_mode() {
            self.run_systemctl(&["stop", UNIT])?;
            Ok(true)
        } else {
            Ok(direct)
        }
    }

    fn ensure_directories(&self) -> Result<(), ServiceError> {
        std::fs::create_dir_all(&self.paths.data_home)
            .map_err(|error| ServiceError::new(format!("创建数据目录失败：{error}")))?;
        std::fs::create_dir_all(&self.paths.config_home)
            .map_err(|error| ServiceError::new(format!("创建配置目录失败：{error}")))?;
        Ok(())
    }

    fn spawn_core(&self) -> Result<(), ServiceError> {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        if child_running(&mut guard.core) {
            return Err(ServiceError::new("内核进程句柄仍在运行，拒绝重复启动"));
        }
        reap_if_exited(&mut guard.core)?;
        let node = node_executable(&self.paths, self.environment.clone())
            .ok_or_else(|| ServiceError::new("找不到 Node；请使用安装包或设置 WHALE_NODE"))?;
        let server = self.paths.app_root.join("server.js");
        if !server.is_file() {
            return Err(ServiceError::new(format!(
                "找不到内核入口：{}",
                server.display()
            )));
        }
        let log = OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.paths.launcher_log())
            .map_err(|error| ServiceError::new(format!("打开启动器日志失败：{error}")))?;
        let stderr = log
            .try_clone()
            .map_err(|error| ServiceError::new(format!("复制日志句柄失败：{error}")))?;
        let mut command = self.command(&node);
        command
            .arg(server)
            .current_dir(&self.paths.app_root)
            .env("WHALE_CONTROL_STDIN", "1")
            .stdin(Stdio::piped())
            .stdout(Stdio::from(log))
            .stderr(Stdio::from(stderr));
        configure_child(&mut command);
        let child = self
            .spawn_child(command)
            .map_err(|error| ServiceError::new(format!("启动内核失败：{error}")))?;
        guard.core = Some(child);
        Ok(())
    }

    fn wait_for_health(&self) -> Result<u32, ServiceError> {
        let deadline = Instant::now() + self.timings.start;
        loop {
            if let Some(status) = self.take_exited_core()? {
                return Err(ServiceError::new(format!(
                    "内核在健康检查前退出（{status}），请查看 {}",
                    self.paths.launcher_log().display()
                )));
            }
            let expected_pid = self.owned_core_pid();
            match self.observed_health() {
                Ok(pid) if expected_pid.is_none() || expected_pid == Some(pid) => {
                    return Ok(pid);
                }
                _ if Instant::now() >= deadline => {
                    return Err(ServiceError::new(format!(
                        "内核启动超时，child{}已保留；请查看 {}",
                        if self.core_running() {
                            "仍在运行，"
                        } else {
                            "状态未知，"
                        },
                        self.paths.launcher_log().display()
                    )));
                }
                _ => thread::sleep(self.timings.poll),
            }
        }
    }

    fn observed_health(&self) -> Result<u32, ServiceError> {
        let api = self
            .api
            .bind_verified()
            .map_err(|error| ServiceError::new(error.to_string()))?;
        let config = api
            .get("/api/config")
            .map_err(|error| ServiceError::new(error.to_string()))?;
        if !config_matches_paths(&config, &self.paths) {
            return Err(ServiceError::new("内核配置身份与本次 XDG 路径不一致"));
        }
        let response = api
            .get("/healthz")
            .map_err(|error| ServiceError::new(error.to_string()))?;
        let service_ok = response.get("service").and_then(|value| value.as_str())
            == Some("whale-girl")
            && response.get("up").and_then(|value| value.as_bool()) == Some(true);
        let pid = response.get("pid").and_then(|value| value.as_u64());
        match (service_ok, pid) {
            (true, Some(pid)) if pid > 0 && pid <= u32::MAX as u64 => Ok(pid as u32),
            _ => Err(ServiceError::new("健康接口没有返回 whale-girl 的有效 pid")),
        }
    }

    fn owned_core_pid(&self) -> Option<u32> {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let child = guard.core.as_mut()?;
        match child.try_wait() {
            Ok(None) => Some(child.id()),
            _ => None,
        }
    }

    fn take_exited_core(&self) -> Result<Option<ExitStatus>, ServiceError> {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        take_exited(&mut guard.core)
    }

    fn systemd_mode(&self) -> bool {
        self.mode == ServiceMode::Auto && systemd_available_in(&self.paths, &self.environment)
    }

    fn set_systemd_paths(&self) -> Result<(), ServiceError> {
        let config = format!(
            "WHALE_CONFIG_HOME={}",
            self.paths.config_home.to_string_lossy()
        );
        let data = format!("WHALE_DATA_HOME={}", self.paths.data_home.to_string_lossy());
        self.run_systemctl(&["set-environment", &config, &data])
    }

    fn persist_systemd_autostart_paths(&self, enabled: bool) -> Result<bool, ServiceError> {
        let manager_env = self.systemd_manager_environment()?;
        let dropin = systemd_user_config_root(&manager_env)?
            .join(USER_UNIT_DIR)
            .join(DROPIN_DIR)
            .join(DROPIN_NAME);
        let defaults = default_whale_paths(&manager_env)?;
        let custom = !same_path(&self.paths.config_home, &defaults.0)
            || !same_path(&self.paths.data_home, &defaults.1);
        if !enabled || !custom {
            return remove_managed_dropin(&dropin);
        }
        let content = format!(
            "{DROPIN_MARKER}\n[Service]\nEnvironment={}\nEnvironment={}\n",
            systemd_environment_assignment("WHALE_CONFIG_HOME", &self.paths.config_home)?,
            systemd_environment_assignment("WHALE_DATA_HOME", &self.paths.data_home)?
        );
        write_managed_dropin(&dropin, &content)
    }

    fn systemd_dropin_path(&self) -> Result<PathBuf, ServiceError> {
        let manager_env = self.systemd_manager_environment()?;
        Ok(systemd_user_config_root(&manager_env)?
            .join(USER_UNIT_DIR)
            .join(DROPIN_DIR)
            .join(DROPIN_NAME))
    }

    fn systemd_manager_environment(&self) -> Result<Vec<(String, String)>, ServiceError> {
        let output = self
            .command(Path::new("systemctl"))
            .args(["--user", "show-environment"])
            .output()
            .map_err(|error| {
                ServiceError::new(format!("读取 systemd user manager 环境失败：{error}"))
            })?;
        if !output.status.success() {
            return Err(ServiceError::new(systemd_error(&output.stderr)));
        }
        parse_show_environment(&String::from_utf8_lossy(&output.stdout))
    }

    fn run_systemctl(&self, args: &[&str]) -> Result<(), ServiceError> {
        let output = self
            .command(Path::new("systemctl"))
            .args(["--user"])
            .args(args)
            .output()
            .map_err(|error| ServiceError::new(format!("systemctl 执行失败：{error}")))?;
        if output.status.success() {
            Ok(())
        } else {
            Err(ServiceError::new(systemd_error(&output.stderr)))
        }
    }

    fn command(&self, program: &Path) -> Command {
        let mut command = Command::new(program);
        command.env_clear().envs(self.resolved_environment());
        command
    }

    fn spawn_child(&self, command: Command) -> Result<Child, ServiceError> {
        let mut guard = self
            .spawner
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        if guard.is_none() {
            *guard = Some(ProcessSpawner::new()?);
        }
        guard
            .as_ref()
            .ok_or_else(|| ServiceError::new("进程 supervisor 不可用"))?
            .spawn(command)
    }

    fn resolved_environment(&self) -> Vec<(String, String)> {
        let mut out = self.environment.clone();
        let resolved = self.paths.core_environment();
        for key in [
            "WHALE_CONFIG_HOME",
            "WHALE_DATA_HOME",
            "WHALE_PACKAGE_VERSION",
        ] {
            if let Some((_, value)) = resolved.iter().find(|(name, _)| name == key) {
                set_environment(&mut out, key, value);
            }
        }
        set_environment(
            &mut out,
            "WHALE_CONFIG_HOME",
            &self.paths.config_home.to_string_lossy(),
        );
        set_environment(
            &mut out,
            "WHALE_DATA_HOME",
            &self.paths.data_home.to_string_lossy(),
        );
        out
    }

    fn supervise_until<F>(&self, mut should_stop: F) -> Result<(), ServiceError>
    where
        F: FnMut() -> bool,
    {
        self.start()?;
        let supervised = loop {
            if should_stop() {
                break Ok(());
            }
            if !self.core_running() {
                break Err(ServiceError::new(
                    "内核已退出，无界面服务将交给 systemd 重启",
                ));
            }
            if !self.bridge_running() {
                break Err(ServiceError::new(
                    "微信桥已退出，无界面服务将连同内核交给 systemd 重启",
                ));
            }
            thread::sleep(Duration::from_millis(250));
        };
        let stopped = self.stop();
        match (supervised, stopped) {
            (Ok(()), Ok(_)) => Ok(()),
            (Err(error), Ok(_)) => Err(error),
            (Ok(()), Err(error)) => Err(error),
            (Err(supervised), Err(stopped)) => Err(ServiceError::new(format!(
                "{supervised}；停止时：{stopped}"
            ))),
        }
    }
}

/// Entry point for `whale-girl-launcher --service`. The caller must resolve
/// XDG paths in `main.rs` before invoking this function. This process owns both
/// the kernel and bridge for the lifetime of the systemd user service.
pub fn run_service(paths: Paths) -> Result<(), ServiceError> {
    install_service_signal_handlers()?;
    SERVICE_STOP.store(false, Ordering::SeqCst);
    let api = ApiClient::from_paths(&paths).with_timeout(Duration::from_secs(2));
    let mut controller = ServiceController::new(paths, api);
    controller.mode = ServiceMode::Embedded;
    controller.supervise_until(|| SERVICE_STOP.load(Ordering::SeqCst))
}

extern "C" fn request_service_stop(_signal: c_int) {
    SERVICE_STOP.store(true, Ordering::SeqCst);
}

fn install_service_signal_handlers() -> Result<(), ServiceError> {
    unsafe {
        let handler = request_service_stop as *const () as usize;
        if signal(SIGTERM, handler) == SIG_ERR || signal(SIGINT, handler) == SIG_ERR {
            return Err(ServiceError::new(format!(
                "安装无界面服务信号处理器失败：{}",
                std::io::Error::last_os_error()
            )));
        }
    }
    Ok(())
}

impl Drop for ServiceController {
    fn drop(&mut self) {
        let mut guard = self
            .processes
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let _ = force_terminate(&mut guard.bridge);
        if !self.systemd_mode() || guard.core.is_some() {
            let _ = force_terminate(&mut guard.core);
        }
    }
}

fn config_matches_paths(response: &serde_json::Value, paths: &Paths) -> bool {
    let config_file = response.get("configFile").and_then(|value| value.as_str());
    let settings_file = response
        .get("settingsFile")
        .and_then(|value| value.as_str());
    match (config_file, settings_file) {
        (Some(config), Some(settings)) => {
            same_path(Path::new(config), &paths.config_file())
                && same_path(Path::new(settings), &paths.data_home.join("settings.json"))
        }
        _ => false,
    }
}

fn same_path(left: &Path, right: &Path) -> bool {
    match (std::fs::canonicalize(left), std::fs::canonicalize(right)) {
        (Ok(left), Ok(right)) => left == right,
        _ => left == right,
    }
}

fn configure_child(command: &mut Command) {
    command.process_group(0);
    unsafe {
        command.pre_exec(|| {
            if prctl(PR_SET_PDEATHSIG, SIGTERM as usize, 0, 0, 0) == 0 {
                Ok(())
            } else {
                Err(std::io::Error::last_os_error())
            }
        });
    }
}

fn terminate_child(
    slot: &mut Option<Child>,
    kind: StopKind,
    timings: LifecycleTimings,
) -> Result<bool, ServiceError> {
    let Some(child) = slot.as_mut() else {
        return Ok(false);
    };
    if let Some(_status) = child
        .try_wait()
        .map_err(|error| ServiceError::new(format!("读取子进程状态失败：{error}")))?
    {
        *slot = None;
        return Ok(true);
    }

    let name = match kind {
        StopKind::Core => "内核",
        StopKind::Bridge => "微信桥",
    };
    if matches!(kind, StopKind::Core) {
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(b"shutdown\n");
            let _ = stdin.flush();
        }
        if wait_for_exit(child, timings.shutdown_grace)? {
            *slot = None;
            return Ok(true);
        }
    }

    signal_child(child, SIGTERM);
    if wait_for_exit(child, timings.term_grace)? {
        *slot = None;
        return Ok(true);
    }
    signal_child(child, SIGKILL);
    if wait_for_exit(child, timings.kill_grace)? {
        *slot = None;
        return Ok(true);
    }
    Err(ServiceError::new(format!(
        "{name}超时仍未确认退出，child 句柄已保留，不会假报已停止"
    )))
}

fn force_terminate(slot: &mut Option<Child>) -> Result<(), ServiceError> {
    let Some(child) = slot.as_mut() else {
        return Ok(());
    };
    if let Some(_status) = child
        .try_wait()
        .map_err(|error| ServiceError::new(error.to_string()))?
    {
        *slot = None;
        return Ok(());
    }
    signal_child(child, SIGTERM);
    if !wait_for_exit(child, Duration::from_millis(400))? {
        signal_child(child, SIGKILL);
        if wait_for_exit(child, Duration::from_secs(2))? {
            *slot = None;
            return Ok(());
        }
        return Err(ServiceError::new("退出时仍有子进程未确认结束"));
    }
    *slot = None;
    Ok(())
}

fn wait_for_exit(child: &mut Child, timeout: Duration) -> Result<bool, ServiceError> {
    let deadline = Instant::now() + timeout;
    loop {
        if child
            .try_wait()
            .map_err(|error| ServiceError::new(format!("等待子进程退出失败：{error}")))?
            .is_some()
        {
            return Ok(true);
        }
        if Instant::now() >= deadline {
            return Ok(false);
        }
        thread::sleep(Duration::from_millis(40));
    }
}

fn signal_child(child: &Child, signal: c_int) {
    let pid = child.id() as c_int;
    if pid <= 0 {
        return;
    }
    // Each managed process starts in its own process group. Signal the group
    // first so AppImage runtime children cannot outlive the launcher.
    let group_result = unsafe { kill(-pid, signal) };
    if group_result != 0 {
        unsafe {
            kill(pid, signal);
        }
    }
}

fn child_running(slot: &mut Option<Child>) -> bool {
    let Some(child) = slot.as_mut() else {
        return false;
    };
    match child.try_wait() {
        Ok(None) => true,
        Ok(Some(_)) => {
            *slot = None;
            false
        }
        Err(_) => true,
    }
}

fn reap_if_exited(slot: &mut Option<Child>) -> Result<(), ServiceError> {
    if let Some(child) = slot.as_mut()
        && child
            .try_wait()
            .map_err(|error| ServiceError::new(format!("读取子进程状态失败：{error}")))?
            .is_some()
    {
        *slot = None;
    }
    Ok(())
}

fn take_exited(slot: &mut Option<Child>) -> Result<Option<ExitStatus>, ServiceError> {
    let Some(child) = slot.as_mut() else {
        return Ok(None);
    };
    let status = child
        .try_wait()
        .map_err(|error| ServiceError::new(format!("读取子进程状态失败：{error}")))?;
    if status.is_some() {
        *slot = None;
    }
    Ok(status)
}

fn autostart_args(enabled: bool) -> &'static [&'static str] {
    if enabled {
        &["enable", "--now", UNIT]
    } else {
        &["disable", "--now", UNIT]
    }
}

pub fn node_executable(paths: &Paths, env: Vec<(String, String)>) -> Option<PathBuf> {
    env.iter()
        .find(|(key, _)| key == "WHALE_NODE")
        .map(|(_, value)| PathBuf::from(value))
        .filter(|path| path.is_file())
        .or_else(|| {
            let bundled = paths.app_root.join("runtime/node");
            bundled.is_file().then_some(bundled)
        })
        .or_else(|| find_in_path("node", &env))
}

pub fn python_executable(paths: &Paths, env: &[(String, String)]) -> Option<PathBuf> {
    env.iter()
        .find(|(key, _)| key == "WHALE_PYTHON")
        .map(|(_, value)| PathBuf::from(value))
        .filter(|path| path.is_file())
        .or_else(|| {
            [
                paths.app_root.join("runtime/python3"),
                paths.app_root.join("runtime/python/python"),
                paths.app_root.join("../usr/bin/python3"),
            ]
            .into_iter()
            .find(|path| path.is_file())
        })
        .or_else(|| find_in_path("python3", env))
}

pub fn systemd_available(paths: &Paths, env: Vec<(String, String)>) -> bool {
    systemd_available_in(paths, &env)
}

fn systemd_available_in(paths: &Paths, env: &[(String, String)]) -> bool {
    if find_in_path("systemctl", env).is_none() {
        return false;
    }
    if let Some((_, value)) = env.iter().find(|(key, _)| key == "WHALE_USE_SYSTEMD") {
        return value == "1";
    }
    paths.app_root == Path::new("/opt/whale-girl")
}

fn find_in_path(name: &str, env: &[(String, String)]) -> Option<PathBuf> {
    let path = env
        .iter()
        .find(|(key, _)| key == "PATH")
        .map(|(_, value)| value.as_str())?;
    std::env::split_paths(path)
        .map(|dir| dir.join(name))
        .find(|candidate| candidate.is_file())
}

fn bridge_pythonpath(paths: &Paths, env: &[(String, String)]) -> String {
    let mut values = vec![
        paths.app_root.to_string_lossy().into_owned(),
        paths.app_root.join("linux").to_string_lossy().into_owned(),
    ];
    if let Some((_, current)) = env.iter().find(|(key, _)| key == "PYTHONPATH")
        && !current.trim().is_empty()
    {
        values.push(current.clone());
    }
    values.join(":")
}

fn set_environment(environment: &mut Vec<(String, String)>, key: &str, value: &str) {
    environment.retain(|(name, _)| name != key);
    environment.push((key.to_owned(), value.to_owned()));
}

fn environment_value<'a>(env: &'a [(String, String)], key: &str) -> Option<&'a str> {
    env.iter()
        .find(|(name, _)| name == key)
        .map(|(_, value)| value.as_str())
        .filter(|value| !value.trim().is_empty())
}

fn default_whale_paths(env: &[(String, String)]) -> Result<(PathBuf, PathBuf), ServiceError> {
    let home = environment_value(env, "HOME")
        .ok_or_else(|| ServiceError::new("缺少 HOME，无法判断 systemd drop-in 是否需要写入"))?;
    let home = PathBuf::from(home);
    Ok((
        home.join(".config/whale-girl"),
        home.join(".local/share/whale-girl"),
    ))
}

fn systemd_user_config_root(env: &[(String, String)]) -> Result<PathBuf, ServiceError> {
    if let Some(value) = environment_value(env, "XDG_CONFIG_HOME") {
        let path = PathBuf::from(value);
        if !path.is_absolute() {
            return Err(ServiceError::new(
                "systemd user manager 的 XDG_CONFIG_HOME 不是绝对路径",
            ));
        }
        return Ok(path);
    }
    let home = environment_value(env, "HOME")
        .ok_or_else(|| ServiceError::new("systemd user manager 未提供 HOME"))?;
    Ok(PathBuf::from(home).join(".config"))
}

fn parse_show_environment(output: &str) -> Result<Vec<(String, String)>, ServiceError> {
    let mut values = Vec::new();
    for line in output.lines().filter(|line| !line.trim().is_empty()) {
        let Some((key, raw)) = line.split_once('=') else {
            continue;
        };
        if !matches!(key, "HOME" | "XDG_CONFIG_HOME") {
            continue;
        }
        values.push((key.to_owned(), decode_show_environment_value(raw)?));
    }
    Ok(values)
}

fn decode_show_environment_value(raw: &str) -> Result<String, ServiceError> {
    if let Some(value) = raw
        .strip_prefix("$'")
        .and_then(|value| value.strip_suffix('\''))
    {
        return decode_ansi_c(value);
    }
    if let Some(value) = raw
        .strip_prefix('\'')
        .and_then(|value| value.strip_suffix('\''))
    {
        return Ok(value.to_owned());
    }
    Ok(raw.to_owned())
}

fn decode_ansi_c(raw: &str) -> Result<String, ServiceError> {
    let mut chars = raw.chars().peekable();
    let mut out = String::new();
    while let Some(character) = chars.next() {
        if character != '\\' {
            out.push(character);
            continue;
        }
        let escaped = chars
            .next()
            .ok_or_else(|| ServiceError::new("systemd manager 环境值以反斜杠结尾"))?;
        match escaped {
            'a' => out.push('\x07'),
            'b' => out.push('\x08'),
            'f' => out.push('\x0c'),
            'n' => out.push('\n'),
            'r' => out.push('\r'),
            't' => out.push('\t'),
            'v' => out.push('\x0b'),
            '\\' => out.push('\\'),
            '\'' => out.push('\''),
            '"' => out.push('"'),
            'x' => {
                let value = take_hex(&mut chars, 2)?;
                out.push(char::from_u32(value).ok_or_else(|| {
                    ServiceError::new("systemd manager 环境值含无效十六进制字符")
                })?);
            }
            'u' => {
                let value = take_hex(&mut chars, 4)?;
                out.push(char::from_u32(value).ok_or_else(|| {
                    ServiceError::new("systemd manager 环境值含无效 Unicode 字符")
                })?);
            }
            'U' => {
                let value = take_hex(&mut chars, 8)?;
                out.push(char::from_u32(value).ok_or_else(|| {
                    ServiceError::new("systemd manager 环境值含无效 Unicode 字符")
                })?);
            }
            digit @ '0'..='7' => {
                let mut value = digit.to_digit(8).unwrap_or_default();
                for _ in 0..2 {
                    let Some(next) = chars.peek().copied() else {
                        break;
                    };
                    let Some(digit) = next.to_digit(8) else {
                        break;
                    };
                    chars.next();
                    value = value * 8 + digit;
                }
                out.push(
                    char::from_u32(value).ok_or_else(|| {
                        ServiceError::new("systemd manager 环境值含无效八进制字符")
                    })?,
                );
            }
            other => out.push(other),
        }
    }
    Ok(out)
}

fn take_hex(
    chars: &mut std::iter::Peekable<std::str::Chars<'_>>,
    count: usize,
) -> Result<u32, ServiceError> {
    let mut value = 0_u32;
    for _ in 0..count {
        let character = chars
            .next()
            .ok_or_else(|| ServiceError::new("systemd manager 环境值转义不完整"))?;
        value = value * 16
            + character
                .to_digit(16)
                .ok_or_else(|| ServiceError::new("systemd manager 环境值含无效十六进制字符"))?;
    }
    Ok(value)
}

fn systemd_environment_assignment(key: &str, path: &Path) -> Result<String, ServiceError> {
    let value = path.to_string_lossy();
    let mut escaped = String::with_capacity(value.len());
    for character in value.chars() {
        if character.is_control() {
            return Err(ServiceError::new(format!(
                "{key} 包含换行或控制字符，拒绝写入 systemd drop-in"
            )));
        }
        match character {
            '\\' => escaped.push_str("\\\\"),
            '"' => escaped.push_str("\\\""),
            '%' => escaped.push_str("%%"),
            other => escaped.push(other),
        }
    }
    Ok(format!("\"{key}={escaped}\""))
}

fn write_managed_dropin(path: &Path, content: &str) -> Result<bool, ServiceError> {
    if let Ok(metadata) = fs::symlink_metadata(path) {
        if metadata.file_type().is_symlink() {
            return Err(ServiceError::new(format!(
                "拒绝覆盖 systemd drop-in 符号链接：{}",
                path.display()
            )));
        }
        let current = fs::read_to_string(path)
            .map_err(|error| ServiceError::new(format!("读取 systemd drop-in 失败：{error}")))?;
        if !current.starts_with(DROPIN_MARKER) {
            return Err(ServiceError::new(format!(
                "systemd drop-in 已存在且不属于鲸鲸，拒绝覆盖：{}",
                path.display()
            )));
        }
        if current == content {
            return Ok(false);
        }
    }

    let parent = path
        .parent()
        .ok_or_else(|| ServiceError::new("systemd drop-in 路径没有父目录"))?;
    fs::create_dir_all(parent)
        .map_err(|error| ServiceError::new(format!("创建 systemd drop-in 目录失败：{error}")))?;
    let temporary = parent.join(format!(
        ".{DROPIN_NAME}.tmp-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|duration| duration.as_nanos())
            .unwrap_or_default()
    ));
    let mut file = OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .open(&temporary)
        .map_err(|error| {
            ServiceError::new(format!("创建 systemd drop-in 临时文件失败：{error}"))
        })?;
    file.write_all(content.as_bytes())
        .and_then(|_| file.sync_all())
        .map_err(|error| ServiceError::new(format!("写入 systemd drop-in 失败：{error}")))?;
    drop(file);
    fs::rename(&temporary, path)
        .map_err(|error| ServiceError::new(format!("提交 systemd drop-in 失败：{error}")))?;
    Ok(true)
}

fn remove_managed_dropin(path: &Path) -> Result<bool, ServiceError> {
    if !path.exists() {
        return Ok(false);
    }
    let metadata = fs::symlink_metadata(path)
        .map_err(|error| ServiceError::new(format!("读取 systemd drop-in 失败：{error}")))?;
    if metadata.file_type().is_symlink() {
        return Err(ServiceError::new(format!(
            "拒绝删除 systemd drop-in 符号链接：{}",
            path.display()
        )));
    }
    let current = fs::read_to_string(path)
        .map_err(|error| ServiceError::new(format!("读取 systemd drop-in 失败：{error}")))?;
    if !current.starts_with(DROPIN_MARKER) {
        return Err(ServiceError::new(format!(
            "systemd drop-in 不属于鲸鲸，拒绝删除：{}",
            path.display()
        )));
    }
    fs::remove_file(path)
        .map_err(|error| ServiceError::new(format!("删除 systemd drop-in 失败：{error}")))?;
    if let Some(parent) = path.parent() {
        let _ = fs::remove_dir(parent);
    }
    Ok(true)
}

fn systemd_error(stderr: &[u8]) -> String {
    let text = String::from_utf8_lossy(stderr).trim().to_owned();
    if text.is_empty() {
        "systemctl 返回失败".to_owned()
    } else {
        text
    }
}

#[derive(Debug)]
pub struct ServiceError(String);

impl ServiceError {
    fn new(message: impl Into<String>) -> Self {
        Self(message.into())
    }
}

impl fmt::Display for ServiceError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl Error for ServiceError {}

#[derive(Clone)]
pub struct SharedService(pub Arc<ServiceController>);

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::os::unix::fs::PermissionsExt;
    use std::sync::atomic::{AtomicBool, Ordering};

    fn temp_paths(name: &str) -> Paths {
        let root =
            std::env::temp_dir().join(format!("whale-service-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        fs::create_dir_all(&paths.app_root).unwrap();
        fs::create_dir_all(&paths.data_home).unwrap();
        paths
    }

    fn executable(path: &Path, body: &str) {
        fs::write(path, body).unwrap();
        let mut permissions = fs::metadata(path).unwrap().permissions();
        permissions.set_mode(0o755);
        fs::set_permissions(path, permissions).unwrap();
    }

    fn systemctl_environment_fixture(bin: &Path, home: &Path, xdg_config: Option<&Path>) {
        fs::create_dir_all(bin).unwrap();
        let xdg = xdg_config
            .map(|path| format!("printf 'XDG_CONFIG_HOME=%s\\n' \"{}\"\n", path.display()))
            .unwrap_or_default();
        executable(
            &bin.join("systemctl"),
            &format!(
                "#!/bin/sh\nif [ \"$2\" = show-environment ]; then printf 'HOME=%s\\n' \"{}\"; {xdg}fi\nexit 0\n",
                home.display()
            ),
        );
    }

    fn write_core_fixture(paths: &Paths) -> PathBuf {
        let script = paths.app_root.join("fake-node");
        executable(
            &script,
            "#!/bin/sh\n\
             printf '%s\\n' \"$$\" > \"$CORE_PID_PATH\"\n\
             trap 'printf \"core\\n\" >> \"$ORDER_PATH\"; exit 0' TERM INT\n\
             while IFS= read -r line; do\n\
               if [ \"$line\" = shutdown ]; then printf 'core\\n' >> \"$ORDER_PATH\"; exit 0; fi\n\
             done\n",
        );
        fs::write(paths.app_root.join("server.js"), "fixture").unwrap();
        script
    }

    fn write_bridge_fixture(paths: &Paths) -> PathBuf {
        let script = paths.app_root.join("fake-python");
        executable(
            &script,
            "#!/bin/sh\n\
             printf '%s\\n' \"$$\" > \"$BRIDGE_PID_PATH\"\n\
             if [ -n \"$BRIDGE_URL_PATH\" ]; then printf '%s\\n' \"$WHALE_BOT_URL\" > \"$BRIDGE_URL_PATH\"; fi\n\
             trap 'printf \"bridge\\n\" >> \"$ORDER_PATH\"; exit 0' TERM INT\n\
             while :; do sleep 1; done\n",
        );
        script
    }

    struct HealthServer {
        port: u16,
        stop: Arc<AtomicBool>,
        handle: Option<thread::JoinHandle<()>>,
    }

    impl HealthServer {
        fn start(
            paths: &Paths,
            pid_file: Option<PathBuf>,
            fallback_pid: u32,
            ready_file: PathBuf,
        ) -> Self {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            listener.set_nonblocking(true).unwrap();
            let port = listener.local_addr().unwrap().port();
            let config_file = paths.config_file().to_string_lossy().into_owned();
            let settings_file = paths
                .data_home
                .join("settings.json")
                .to_string_lossy()
                .into_owned();
            let stop = Arc::new(AtomicBool::new(false));
            let stop_thread = Arc::clone(&stop);
            let handle = thread::spawn(move || {
                while !stop_thread.load(Ordering::Relaxed) {
                    match listener.accept() {
                        Ok((mut stream, _)) => {
                            let mut request = [0_u8; 2048];
                            let size = stream.read(&mut request).unwrap_or(0);
                            let first = String::from_utf8_lossy(&request[..size])
                                .lines()
                                .next()
                                .unwrap_or("")
                                .to_owned();
                            let ready = ready_file.exists()
                                || pid_file.as_ref().is_some_and(|path| path.exists());
                            let (status, body) = if !ready {
                                ("503 Service Unavailable", "{\"ok\":false}".to_owned())
                            } else if first.starts_with("GET /healthz ") {
                                let pid = pid_file
                                    .as_ref()
                                    .and_then(|path| fs::read_to_string(path).ok())
                                    .and_then(|raw| raw.trim().parse::<u32>().ok())
                                    .unwrap_or(fallback_pid);
                                (
                                    "200 OK",
                                    format!(
                                        "{{\"ok\":true,\"up\":true,\"service\":\"whale-girl\",\"pid\":{pid}}}"
                                    ),
                                )
                            } else if first.starts_with("GET /api/config ") {
                                (
                                    "200 OK",
                                    format!(
                                        "{{\"ok\":true,\"configFile\":\"{config_file}\",\"settingsFile\":\"{settings_file}\"}}"
                                    ),
                                )
                            } else {
                                ("503 Service Unavailable", "{\"ok\":false}".to_owned())
                            };
                            let response = format!(
                                "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                                body.len()
                            );
                            let _ = stream.write_all(response.as_bytes());
                        }
                        Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => {
                            thread::sleep(Duration::from_millis(10));
                        }
                        Err(_) => break,
                    }
                }
            });
            Self {
                port,
                stop,
                handle: Some(handle),
            }
        }
    }

    impl Drop for HealthServer {
        fn drop(&mut self) {
            self.stop.store(true, Ordering::Relaxed);
            if let Some(handle) = self.handle.take() {
                let _ = handle.join();
            }
        }
    }

    fn test_timings() -> LifecycleTimings {
        LifecycleTimings {
            start: Duration::from_millis(500),
            poll: Duration::from_millis(15),
            bridge_grace: Duration::from_millis(80),
            shutdown_grace: Duration::from_millis(250),
            term_grace: Duration::from_millis(250),
            kill_grace: Duration::from_millis(500),
        }
    }

    fn controller_for_test(
        paths: &Paths,
        env: Vec<(String, String)>,
        timings: LifecycleTimings,
    ) -> ServiceController {
        let api = ApiClient::from_paths(paths).with_timeout(Duration::from_millis(80));
        ServiceController {
            paths: paths.clone(),
            api,
            processes: Mutex::new(Processes::default()),
            environment: env,
            timings,
            mode: ServiceMode::Auto,
            spawner: Mutex::new(None),
        }
    }

    fn fixture_env(
        node: &Path,
        python: &Path,
        order: &Path,
        core_pid: &Path,
        bridge_pid: &Path,
    ) -> Vec<(String, String)> {
        vec![
            ("PATH".to_owned(), "/usr/bin:/bin".to_owned()),
            ("WHALE_USE_SYSTEMD".to_owned(), "0".to_owned()),
            ("WHALE_NODE".to_owned(), node.to_string_lossy().into_owned()),
            (
                "WHALE_PYTHON".to_owned(),
                python.to_string_lossy().into_owned(),
            ),
            (
                "ORDER_PATH".to_owned(),
                order.to_string_lossy().into_owned(),
            ),
            (
                "CORE_PID_PATH".to_owned(),
                core_pid.to_string_lossy().into_owned(),
            ),
            (
                "BRIDGE_PID_PATH".to_owned(),
                bridge_pid.to_string_lossy().into_owned(),
            ),
            (
                "BRIDGE_URL_PATH".to_owned(),
                bridge_pid
                    .with_extension("url")
                    .to_string_lossy()
                    .into_owned(),
            ),
        ]
    }

    fn wait_for_file(path: &Path) -> u32 {
        let deadline = Instant::now() + Duration::from_secs(2);
        loop {
            if let Ok(raw) = fs::read_to_string(path)
                && let Ok(pid) = raw.trim().parse::<u32>()
            {
                return pid;
            }
            assert!(
                Instant::now() < deadline,
                "timed out waiting for {}",
                path.display()
            );
            thread::sleep(Duration::from_millis(20));
        }
    }

    fn wait_pid_gone(pid: u32) -> bool {
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if unsafe { kill(pid as c_int, 0) } != 0 {
                return true;
            }
            thread::sleep(Duration::from_millis(25));
        }
        false
    }

    fn process_with_commandline_containing(marker: &str) -> bool {
        let Ok(entries) = fs::read_dir("/proc") else {
            return false;
        };
        entries.flatten().any(|entry| {
            let name = entry.file_name();
            if !name
                .to_string_lossy()
                .bytes()
                .all(|byte| byte.is_ascii_digit())
            {
                return false;
            }
            fs::read(entry.path().join("cmdline"))
                .ok()
                .is_some_and(|raw| String::from_utf8_lossy(&raw).contains(marker))
        })
    }

    #[test]
    fn systemd_requires_opt_root_without_override() {
        let paths = temp_paths("systemd");
        let bin = paths.app_root.join("bin");
        fs::create_dir_all(&bin).unwrap();
        fs::write(bin.join("systemctl"), "").unwrap();
        let env = vec![("PATH".into(), bin.to_string_lossy().into_owned())];
        assert!(!systemd_available(&paths, env));
    }

    #[test]
    fn systemd_override_controls_availability() {
        let paths = temp_paths("override");
        let bin = paths.app_root.join("bin");
        fs::create_dir_all(&bin).unwrap();
        fs::write(bin.join("systemctl"), "").unwrap();
        let env = vec![
            ("PATH".into(), bin.to_string_lossy().into_owned()),
            ("WHALE_USE_SYSTEMD".into(), "1".into()),
        ];
        assert!(systemd_available(&paths, env));
    }

    #[test]
    fn embedded_service_mode_never_reenters_systemd() {
        let paths = temp_paths("embedded-no-systemd");
        let bin = paths.app_root.join("bin");
        fs::create_dir_all(&bin).unwrap();
        fs::write(bin.join("systemctl"), "").unwrap();
        let env = vec![
            ("PATH".into(), bin.to_string_lossy().into_owned()),
            ("WHALE_USE_SYSTEMD".into(), "1".into()),
        ];
        let mut controller = controller_for_test(&paths, env, test_timings());
        assert!(controller.systemd_mode());
        controller.mode = ServiceMode::Embedded;
        assert!(!controller.systemd_mode());
    }

    #[test]
    fn explicit_node_wins_over_path() {
        let paths = temp_paths("node");
        let explicit = paths.app_root.join("custom-node");
        fs::write(&explicit, "").unwrap();
        let env = vec![("WHALE_NODE".into(), explicit.to_string_lossy().into_owned())];
        assert_eq!(node_executable(&paths, env), Some(explicit));
    }

    #[test]
    fn autostart_is_enable_now_and_disable_now() {
        assert_eq!(
            autostart_args(true),
            &["enable", "--now", "whale-girl.service"]
        );
        assert_eq!(
            autostart_args(false),
            &["disable", "--now", "whale-girl.service"]
        );
    }

    #[test]
    fn custom_autostart_paths_use_a_persistent_managed_dropin() {
        let root =
            std::env::temp_dir().join(format!("whale-service-dropin-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("custom config/鲸鲸"),
            data_home: root.join("custom data/鲸鲸"),
        };
        fs::create_dir_all(&paths.app_root).unwrap();
        let bin = root.join("bin");
        let manager_home = root.join("manager-home");
        let manager_config = root.join("manager-xdg");
        systemctl_environment_fixture(&bin, &manager_home, Some(&manager_config));
        let env = vec![
            (
                "PATH".to_owned(),
                format!("{}:/usr/bin:/bin", bin.display()),
            ),
            (
                "HOME".to_owned(),
                root.join("home").to_string_lossy().into_owned(),
            ),
            (
                "XDG_CONFIG_HOME".to_owned(),
                root.join("gui-xdg").to_string_lossy().into_owned(),
            ),
        ];
        let controller = controller_for_test(&paths, env, test_timings());
        let dropin = controller.systemd_dropin_path().unwrap();
        assert_eq!(
            dropin,
            manager_config
                .join("systemd/user/whale-girl.service.d")
                .join(DROPIN_NAME)
        );

        assert!(controller.persist_systemd_autostart_paths(true).unwrap());
        let content = fs::read_to_string(&dropin).unwrap();
        assert!(content.starts_with(DROPIN_MARKER));
        assert!(content.contains("WHALE_CONFIG_HOME="));
        assert!(content.contains("WHALE_DATA_HOME="));
        assert!(!content.contains("API_KEY"));
        assert_eq!(
            fs::metadata(&dropin).unwrap().permissions().mode() & 0o777,
            0o600
        );
        assert!(!controller.persist_systemd_autostart_paths(true).unwrap());
        assert!(controller.persist_systemd_autostart_paths(false).unwrap());
        assert!(!dropin.exists());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn default_paths_do_not_create_a_dropin() {
        let root = std::env::temp_dir().join(format!(
            "whale-service-default-dropin-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&root);
        let home = root.join("home");
        let paths = Paths {
            app_root: root.join("app"),
            config_home: home.join(".config/whale-girl"),
            data_home: home.join(".local/share/whale-girl"),
        };
        fs::create_dir_all(&paths.app_root).unwrap();
        let bin = root.join("bin");
        systemctl_environment_fixture(&bin, &home, None);
        let env = vec![
            (
                "PATH".to_owned(),
                format!("{}:/usr/bin:/bin", bin.display()),
            ),
            ("HOME".to_owned(), home.to_string_lossy().into_owned()),
        ];
        let controller = controller_for_test(&paths, env, test_timings());
        let dropin = controller.systemd_dropin_path().unwrap();
        assert!(!controller.persist_systemd_autostart_paths(true).unwrap());
        assert!(!dropin.exists());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn autostart_enable_and_disable_manage_the_dropin_symmetrically() {
        let root = std::env::temp_dir().join(format!(
            "whale-service-autostart-dropin-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&root);
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("custom/config"),
            data_home: root.join("custom/data"),
        };
        fs::create_dir_all(&paths.app_root).unwrap();
        fs::create_dir_all(&paths.data_home).unwrap();
        let bin = root.join("bin");
        fs::create_dir_all(&bin).unwrap();
        let order = root.join("systemctl.log");
        let ready = root.join("ready");
        let order_value = order.to_string_lossy().into_owned();
        let ready_value = ready.to_string_lossy().into_owned();
        let manager_home = root.join("manager-home");
        let manager_xdg = root.join("xdg");
        let manager_home_value = manager_home.to_string_lossy().into_owned();
        let manager_xdg_value = manager_xdg.to_string_lossy().into_owned();
        executable(
            &bin.join("systemctl"),
            &format!(
                "#!/bin/sh\nif [ \"$2\" = show-environment ]; then printf 'HOME=%s\\n' \"{manager_home_value}\"; printf 'XDG_CONFIG_HOME=%s\\n' \"{manager_xdg_value}\"; exit 0; fi\nprintf '%s\\n' \"$2\" >> \"{order_value}\"\ncase \"$2\" in enable|restart) touch \"{ready_value}\" ;; esac\nexit 0\n"
            ),
        );
        let health = HealthServer::start(&paths, None, 4242, ready);
        fs::write(
            paths.data_home.join("server-port.txt"),
            health.port.to_string(),
        )
        .unwrap();
        let env = vec![
            (
                "PATH".to_owned(),
                format!("{}:/usr/bin:/bin", bin.display()),
            ),
            (
                "HOME".to_owned(),
                root.join("home").to_string_lossy().into_owned(),
            ),
            (
                "XDG_CONFIG_HOME".to_owned(),
                root.join("xdg").to_string_lossy().into_owned(),
            ),
            ("WHALE_USE_SYSTEMD".to_owned(), "1".to_owned()),
        ];
        let controller = controller_for_test(&paths, env, test_timings());
        let dropin = controller.systemd_dropin_path().unwrap();

        controller.set_autostart(true).unwrap();
        assert!(dropin.exists());
        controller.set_autostart(false).unwrap();
        assert!(!dropin.exists());
        let rows = fs::read_to_string(&order).unwrap();
        assert_eq!(
            rows.lines().collect::<Vec<_>>(),
            vec![
                "set-environment",
                "daemon-reload",
                "enable",
                "restart",
                "disable",
                "daemon-reload",
            ]
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn systemd_environment_escaping_covers_specifiers_quotes_and_backslashes() {
        let path = Path::new("/tmp/a b/quote\"slash\\percent%/鲸鲸");
        let line = systemd_environment_assignment("WHALE_CONFIG_HOME", path).unwrap();
        assert_eq!(
            line,
            "\"WHALE_CONFIG_HOME=/tmp/a b/quote\\\"slash\\\\percent%%/鲸鲸\""
        );
        let control = Path::new("/tmp/bad\npath");
        assert!(systemd_environment_assignment("WHALE_DATA_HOME", control).is_err());
    }

    #[test]
    fn manager_environment_decodes_ansi_c_paths_for_the_actual_config_root() {
        let output = "HOME=$'/tmp/home space\\'quote'\nXDG_CONFIG_HOME=$'/tmp/config space/percent%'\nBASH_FUNC_example%%=() { :; }\nignored-line\n";
        let env = parse_show_environment(output).unwrap();
        assert_eq!(
            environment_value(&env, "HOME"),
            Some("/tmp/home space'quote")
        );
        assert_eq!(
            systemd_user_config_root(&env).unwrap(),
            PathBuf::from("/tmp/config space/percent%")
        );
    }

    #[test]
    fn config_identity_rejects_a_stale_port_from_another_data_set() {
        let paths = temp_paths("identity");
        let matching = serde_json::json!({
            "ok": true,
            "configFile": paths.config_file().to_string_lossy(),
            "settingsFile": paths.data_home.join("settings.json").to_string_lossy(),
        });
        assert!(config_matches_paths(&matching, &paths));

        let stale = serde_json::json!({
            "ok": true,
            "configFile": "/tmp/other-whale/config.json",
            "settingsFile": "/tmp/other-whale/settings.json",
        });
        assert!(!config_matches_paths(&stale, &paths));
    }

    #[test]
    fn resolved_environment_overrides_stale_whale_paths_without_touching_home() {
        let paths = temp_paths("resolved-env");
        let env = vec![
            ("HOME".to_owned(), "/home/example".to_owned()),
            (
                "WHALE_CONFIG_HOME".to_owned(),
                "/tmp/stale-config".to_owned(),
            ),
            ("WHALE_DATA_HOME".to_owned(), "/tmp/stale-data".to_owned()),
        ];
        let controller = controller_for_test(&paths, env, test_timings());
        let resolved = controller.resolved_environment();
        assert_eq!(
            resolved
                .iter()
                .find(|(key, _)| key == "WHALE_CONFIG_HOME")
                .map(|(_, value)| value.as_str()),
            Some(paths.config_home.to_string_lossy().as_ref())
        );
        assert_eq!(
            resolved
                .iter()
                .find(|(key, _)| key == "WHALE_DATA_HOME")
                .map(|(_, value)| value.as_str()),
            Some(paths.data_home.to_string_lossy().as_ref())
        );
        assert_eq!(
            resolved
                .iter()
                .find(|(key, _)| key == "HOME")
                .map(|(_, value)| value.as_str()),
            Some("/home/example")
        );
    }

    #[test]
    fn start_waits_for_health_then_stops_bridge_before_kernel() {
        let paths = temp_paths("order");
        let order = paths.data_home.join("order.txt");
        let core_pid = paths.data_home.join("core.pid");
        let bridge_pid = paths.data_home.join("bridge.pid");
        let node = write_core_fixture(&paths);
        let python = write_bridge_fixture(&paths);
        let health = HealthServer::start(&paths, Some(core_pid.clone()), 0, core_pid.clone());
        fs::write(
            paths.data_home.join("server-port.txt"),
            health.port.to_string(),
        )
        .unwrap();
        let env = fixture_env(&node, &python, &order, &core_pid, &bridge_pid);
        let controller = controller_for_test(&paths, env, test_timings());

        let message = controller.start().unwrap();
        assert!(message.contains("微信桥"));
        let core = wait_for_file(&core_pid);
        let bridge = wait_for_file(&bridge_pid);
        assert!(core > 0 && bridge > 0);
        assert_eq!(
            fs::read_to_string(bridge_pid.with_extension("url"))
                .unwrap()
                .trim(),
            format!("http://127.0.0.1:{}", health.port)
        );
        assert!(controller.stop().unwrap().contains("已停止"));

        let rows = fs::read_to_string(&order).unwrap();
        let rows = rows.lines().collect::<Vec<_>>();
        assert_eq!(rows, vec!["bridge", "core"]);
        assert!(wait_pid_gone(core));
        assert!(wait_pid_gone(bridge));
    }

    #[test]
    fn start_from_short_lived_worker_keeps_core_and_bridge_alive() {
        let paths = temp_paths("short-lived-worker");
        let order = paths.data_home.join("order.txt");
        let core_pid = paths.data_home.join("core.pid");
        let bridge_pid = paths.data_home.join("bridge.pid");
        let node = write_core_fixture(&paths);
        let python = write_bridge_fixture(&paths);
        let health = HealthServer::start(&paths, Some(core_pid.clone()), 0, core_pid.clone());
        fs::write(
            paths.data_home.join("server-port.txt"),
            health.port.to_string(),
        )
        .unwrap();
        let env = fixture_env(&node, &python, &order, &core_pid, &bridge_pid);
        let controller = Arc::new(controller_for_test(&paths, env, test_timings()));

        let worker_controller = Arc::clone(&controller);
        let worker = thread::spawn(move || worker_controller.start());
        assert!(worker.join().unwrap().is_ok());
        thread::sleep(Duration::from_millis(300));

        assert!(
            controller.core_running(),
            "core died with the worker thread"
        );
        assert!(
            controller.bridge_running(),
            "bridge died with the worker thread"
        );
        let core = wait_for_file(&core_pid);
        let bridge = wait_for_file(&bridge_pid);
        drop(controller);
        assert!(wait_pid_gone(core));
        assert!(wait_pid_gone(bridge));
    }

    #[test]
    fn disconnected_spawn_reply_reaps_the_already_started_child() {
        let paths = temp_paths("spawn-reply-drop");
        let pid_file = paths.data_home.join("orphan.pid");
        let script = paths.app_root.join("long-running-child");
        executable(
            &script,
            "#!/bin/sh\nprintf '%s\\n' \"$$\" > \"$PID_PATH\"\ntrap '' TERM\nwhile :; do sleep 1; done\n",
        );
        let mut command = Command::new(&script);
        command
            .env("PID_PATH", &pid_file)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        configure_child(&mut command);
        let (reply, response) = mpsc::channel();
        drop(response);

        spawn_and_reply(command, reply);

        thread::sleep(Duration::from_millis(150));
        assert!(
            !process_with_commandline_containing(script.to_string_lossy().as_ref()),
            "child spawned before a disconnected reply was not reaped"
        );
    }

    #[test]
    fn kernel_start_timeout_keeps_the_child_handle() {
        let paths = temp_paths("timeout");
        let order = paths.data_home.join("order.txt");
        let core_pid = paths.data_home.join("core.pid");
        let bridge_pid = paths.data_home.join("bridge.pid");
        let node = write_core_fixture(&paths);
        let python = write_bridge_fixture(&paths);
        let env = fixture_env(&node, &python, &order, &core_pid, &bridge_pid);
        let mut timings = test_timings();
        timings.start = Duration::from_millis(160);
        let controller = controller_for_test(&paths, env, timings);
        let error = controller.start().unwrap_err();
        assert!(error.to_string().contains("child"));
        assert!(controller.core_running());
        let pid = wait_for_file(&core_pid);
        drop(controller);
        assert!(wait_pid_gone(pid));
    }

    #[test]
    fn appimage_drop_reaps_both_children() {
        let paths = temp_paths("drop");
        let order = paths.data_home.join("order.txt");
        let core_pid = paths.data_home.join("core.pid");
        let bridge_pid = paths.data_home.join("bridge.pid");
        let node = write_core_fixture(&paths);
        let python = write_bridge_fixture(&paths);
        let health = HealthServer::start(&paths, Some(core_pid.clone()), 0, core_pid.clone());
        fs::write(
            paths.data_home.join("server-port.txt"),
            health.port.to_string(),
        )
        .unwrap();
        let env = fixture_env(&node, &python, &order, &core_pid, &bridge_pid);
        let controller = controller_for_test(&paths, env, test_timings());
        controller.start().unwrap();
        let core = wait_for_file(&core_pid);
        let bridge = wait_for_file(&bridge_pid);
        drop(controller);
        assert!(wait_pid_gone(core));
        assert!(wait_pid_gone(bridge));
    }

    #[test]
    fn embedded_service_mode_supervises_core_and_bridge_until_shutdown() {
        let paths = temp_paths("service-mode");
        let order = paths.data_home.join("order.txt");
        let core_pid = paths.data_home.join("core.pid");
        let bridge_pid = paths.data_home.join("bridge.pid");
        let node = write_core_fixture(&paths);
        let python = write_bridge_fixture(&paths);
        let health = HealthServer::start(&paths, Some(core_pid.clone()), 0, core_pid.clone());
        fs::write(
            paths.data_home.join("server-port.txt"),
            health.port.to_string(),
        )
        .unwrap();
        let mut env = fixture_env(&node, &python, &order, &core_pid, &bridge_pid);
        env.retain(|(key, _)| key != "WHALE_USE_SYSTEMD");
        env.push(("WHALE_USE_SYSTEMD".to_owned(), "1".to_owned()));
        let mut controller = controller_for_test(&paths, env, test_timings());
        controller.mode = ServiceMode::Embedded;

        controller.supervise_until(|| bridge_pid.exists()).unwrap();
        let rows = fs::read_to_string(&order).unwrap();
        assert_eq!(rows.lines().collect::<Vec<_>>(), vec!["bridge", "core"]);
        assert!(wait_pid_gone(wait_for_file(&core_pid)));
        assert!(wait_pid_gone(wait_for_file(&bridge_pid)));
    }

    #[test]
    fn systemd_gui_does_not_spawn_a_duplicate_bridge() {
        let paths = temp_paths("systemd-order");
        let bin = paths.app_root.join("bin");
        fs::create_dir_all(&bin).unwrap();
        let order = paths.data_home.join("order.txt");
        let env_log = paths.data_home.join("systemd-env.txt");
        let ready = paths.data_home.join("systemd-ready");
        let systemctl_log = order.to_string_lossy().into_owned();
        let systemd_env_log = env_log.to_string_lossy().into_owned();
        let health_ready = ready.to_string_lossy().into_owned();
        executable(
            &bin.join("systemctl"),
            &format!(
                "#!/bin/sh\ncase \"$2\" in\n  set-environment) printf '%s\\n%s\\n' \"$3\" \"$4\" > \"{systemd_env_log}\" ;;\n  start) touch \"{health_ready}\"; printf 'systemd-start\\n' >> \"{systemctl_log}\" ;;\n  stop) printf 'core\\n' >> \"{systemctl_log}\" ;;\nesac\nexit 0\n"
            ),
        );
        let bridge_pid = paths.data_home.join("bridge.pid");
        let python = write_bridge_fixture(&paths);
        let health = HealthServer::start(&paths, None, 4242, ready);
        fs::write(
            paths.data_home.join("server-port.txt"),
            health.port.to_string(),
        )
        .unwrap();
        let env = vec![
            (
                "PATH".to_owned(),
                format!("{}:/usr/bin:/bin", bin.display()),
            ),
            ("WHALE_USE_SYSTEMD".to_owned(), "1".to_owned()),
            (
                "WHALE_PYTHON".to_owned(),
                python.to_string_lossy().into_owned(),
            ),
            (
                "ORDER_PATH".to_owned(),
                order.to_string_lossy().into_owned(),
            ),
            (
                "BRIDGE_PID_PATH".to_owned(),
                bridge_pid.to_string_lossy().into_owned(),
            ),
            ("CORE_PID_PATH".to_owned(), "/nonexistent".to_owned()),
            ("HEALTH_READY_PATH".to_owned(), health_ready),
        ];
        let controller = controller_for_test(&paths, env, test_timings());
        controller.start().unwrap();
        let manged_env = fs::read_to_string(&env_log).unwrap();
        assert!(manged_env.contains(&format!(
            "WHALE_CONFIG_HOME={}",
            paths.config_home.display()
        )));
        assert!(manged_env.contains(&format!("WHALE_DATA_HOME={}", paths.data_home.display())));
        assert!(!controller.core_running());
        assert!(!bridge_pid.exists());
        controller.stop().unwrap();
        let rows = fs::read_to_string(&order).unwrap();
        assert_eq!(
            rows.lines().collect::<Vec<_>>(),
            vec!["systemd-start", "core"]
        );
    }
}
