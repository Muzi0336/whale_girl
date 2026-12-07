use crate::paths::Paths;
use serde_json::Value;
use std::error::Error;
use std::fmt;
use std::io::{Read, Write};
use std::net::{IpAddr, SocketAddr, TcpStream, ToSocketAddrs};
use std::path::{Path, PathBuf};
use std::time::Duration;

const DEFAULT_PORT: u16 = 8787;
const SERVER_PORT_FILE: &str = "server-port.txt";

#[derive(Clone, Debug)]
struct Endpoint {
    host: String,
    port: u16,
}

#[derive(Clone, Debug)]
struct WorkspaceIdentity {
    config_file: PathBuf,
    settings_file: PathBuf,
}

impl Endpoint {
    fn parse(base_url: &str) -> Result<Self, ApiError> {
        let trimmed = base_url.trim();
        let rest = trimmed.strip_prefix("http://").ok_or_else(|| {
            ApiError::new("api_unsupported_scheme", "本机内核只允许 http:// 回环地址")
        })?;
        let authority_end = rest
            .find(|character| matches!(character, '/' | '?' | '#'))
            .unwrap_or(rest.len());
        let authority = &rest[..authority_end];
        let suffix = &rest[authority_end..];
        if suffix != "" && suffix != "/" {
            return Err(ApiError::new(
                "invalid_url",
                "内核 API 地址不能包含路径、查询或片段",
            ));
        }
        if authority.is_empty() || authority.contains('@') {
            return Err(ApiError::new("invalid_url", "接口地址缺少有效主机"));
        }

        let (host, port) = if let Some(after_open) = authority.strip_prefix('[') {
            let (host, tail) = after_open
                .split_once(']')
                .ok_or_else(|| ApiError::new("invalid_url", "IPv6 地址缺少 ]"))?;
            let port = if tail.is_empty() {
                DEFAULT_PORT
            } else {
                parse_port(
                    tail.strip_prefix(':')
                        .ok_or_else(|| ApiError::new("invalid_url", "IPv6 地址的端口格式无效"))?,
                )?
            };
            (host, port)
        } else {
            if let Some((host, port)) = authority.rsplit_once(':') {
                if host.contains(':') {
                    return Err(ApiError::new("invalid_url", "IPv6 地址必须用方括号包起来"));
                }
                (host, parse_port(port)?)
            } else {
                (authority, DEFAULT_PORT)
            }
        };
        if host.is_empty() {
            return Err(ApiError::new("invalid_url", "接口地址缺少主机"));
        }
        validate_loopback_host(host)?;
        Ok(Self {
            host: host.to_owned(),
            port,
        })
    }

    fn host_header(&self, port: u16) -> String {
        format!("{}:{port}", self.host_only())
    }

    fn host_only(&self) -> String {
        if self
            .host
            .parse::<IpAddr>()
            .is_ok_and(|address| address.is_ipv6())
        {
            format!("[{}]", self.host)
        } else {
            self.host.clone()
        }
    }
}

fn parse_port(raw: &str) -> Result<u16, ApiError> {
    let port = raw
        .parse::<u16>()
        .map_err(|error| ApiError::new("invalid_url", format!("端口无效：{error}")))?;
    if port == 0 {
        return Err(ApiError::new("invalid_url", "端口必须在 1–65535 之间"));
    }
    Ok(port)
}

fn validate_loopback_host(host: &str) -> Result<(), ApiError> {
    if let Ok(address) = host.parse::<IpAddr>() {
        if address.is_loopback() {
            return Ok(());
        }
        return Err(ApiError::new(
            "api_non_loopback",
            "本机内核 API 只允许 127.0.0.0/8、::1 或 localhost",
        ));
    }
    if host.eq_ignore_ascii_case("localhost") {
        return Ok(());
    }
    Err(ApiError::new(
        "api_non_loopback",
        "本机内核 API 只允许 127.0.0.0/8、::1 或 localhost",
    ))
}

#[derive(Clone, Debug)]
pub struct ApiClient {
    endpoint: Endpoint,
    port_file: Option<PathBuf>,
    identity: Option<WorkspaceIdentity>,
    timeout: Duration,
}

pub struct BoundApi<'a> {
    client: &'a ApiClient,
    port: u16,
}

impl BoundApi<'_> {
    pub fn get(&self, path: &str) -> Result<Value, ApiError> {
        self.client
            .request_unchecked_at("GET", path, None, self.client.timeout, self.port)
    }
}

impl ApiClient {
    /// Low-level fixed-URL client. Production callers own identity verification.
    pub fn new(base_url: impl Into<String>) -> Result<Self, ApiError> {
        Ok(Self {
            endpoint: Endpoint::parse(&base_url.into())?,
            port_file: None,
            identity: None,
            timeout: Duration::from_secs(10),
        })
    }

    /// Linux entry point: host stays loopback, while the port is re-read from
    /// the XDG data home on every request.
    pub fn from_paths(paths: &Paths) -> Self {
        Self {
            endpoint: Endpoint {
                host: "127.0.0.1".to_owned(),
                port: DEFAULT_PORT,
            },
            port_file: Some(paths.data_home.join(SERVER_PORT_FILE)),
            identity: Some(WorkspaceIdentity {
                config_file: paths.config_file(),
                settings_file: paths.data_home.join("settings.json"),
            }),
            timeout: Duration::from_secs(10),
        }
    }

    pub fn from_paths_with_port(paths: &Paths, port: u16) -> Result<Self, ApiError> {
        parse_port(&port.to_string())?;
        Ok(Self {
            endpoint: Endpoint {
                host: "127.0.0.1".to_owned(),
                port,
            },
            port_file: None,
            identity: Some(WorkspaceIdentity {
                config_file: paths.config_file(),
                settings_file: paths.data_home.join("settings.json"),
            }),
            timeout: Duration::from_secs(10),
        })
    }

    #[cfg(test)]
    fn for_data_home(data_home: impl AsRef<Path>) -> Self {
        Self {
            endpoint: Endpoint {
                host: "127.0.0.1".to_owned(),
                port: DEFAULT_PORT,
            },
            port_file: Some(data_home.as_ref().join(SERVER_PORT_FILE)),
            identity: None,
            timeout: Duration::from_secs(10),
        }
    }

    pub fn with_timeout(mut self, timeout: Duration) -> Self {
        self.timeout = timeout;
        self
    }

    pub fn base_url(&self) -> Result<String, ApiError> {
        Ok(format!(
            "http://{}",
            self.endpoint.host_header(self.effective_port()?)
        ))
    }

    pub fn try_base_url(&self) -> Result<String, ApiError> {
        self.base_url()
    }

    /// Verify that the process currently reachable through this data home's
    /// `server-port.txt` serves exactly this XDG config/data set.
    pub fn verify_workspace(&self) -> Result<(), ApiError> {
        let port = self.effective_port()?;
        self.verify_workspace_at(port, self.timeout)
    }

    /// Pin a sequence of calls to the port whose workspace identity was just
    /// verified. Later changes to server-port.txt cannot mix two kernels into
    /// one health decision.
    pub fn bind_verified(&self) -> Result<BoundApi<'_>, ApiError> {
        let port = self.effective_port()?;
        self.verify_workspace_at(port, self.timeout)?;
        Ok(BoundApi { client: self, port })
    }

    fn verify_workspace_at(&self, port: u16, timeout: Duration) -> Result<(), ApiError> {
        let Some(identity) = self.identity.as_ref() else {
            return Ok(());
        };
        let response = self.request_unchecked_at("GET", "/api/config", None, timeout, port)?;
        let config_file = response
            .get("configFile")
            .and_then(Value::as_str)
            .map(Path::new);
        let settings_file = response
            .get("settingsFile")
            .and_then(Value::as_str)
            .map(Path::new);
        let matches = config_file.is_some_and(|path| same_path(path, &identity.config_file))
            && settings_file.is_some_and(|path| same_path(path, &identity.settings_file));
        if matches {
            Ok(())
        } else {
            Err(ApiError::new(
                "workspace_mismatch",
                "server-port.txt 指向了另一套鲸鲸数据目录，已拒绝读取或写入",
            ))
        }
    }

    pub fn get(&self, path: &str) -> Result<Value, ApiError> {
        self.request("GET", path, None, self.timeout)
    }

    pub fn post(&self, path: &str, body: &Value) -> Result<Value, ApiError> {
        self.request("POST", path, Some(body), self.timeout)
    }

    pub fn post_timeout(
        &self,
        path: &str,
        body: &Value,
        timeout: Duration,
    ) -> Result<Value, ApiError> {
        self.request("POST", path, Some(body), timeout)
    }

    pub fn patch_config(&self, patch: Value) -> Result<Value, ApiError> {
        if !patch.is_object() {
            return Err(ApiError::new("invalid_patch", "配置 patch 必须是对象"));
        }
        self.post("/api/config", &serde_json::json!({ "patch": patch }))
    }

    pub fn clear_secrets(&self, paths: &[&str]) -> Result<Value, ApiError> {
        self.post(
            "/api/config/clear-secrets",
            &serde_json::json!({ "paths": paths }),
        )
    }

    pub fn request(
        &self,
        method: &str,
        path: &str,
        body: Option<&Value>,
        timeout: Duration,
    ) -> Result<Value, ApiError> {
        let port = self.effective_port()?;
        self.verify_workspace_at(port, timeout)?;
        self.request_unchecked_at(method, path, body, timeout, port)
    }

    fn request_unchecked_at(
        &self,
        method: &str,
        path: &str,
        body: Option<&Value>,
        timeout: Duration,
        port: u16,
    ) -> Result<Value, ApiError> {
        validate_method(method)?;
        validate_request_path(path)?;
        let host = self.endpoint.host.as_str();
        let addresses = (host, port)
            .to_socket_addrs()
            .map_err(|error| ApiError::new("resolve_failed", error.to_string()))?
            .filter(|address| address.ip().is_loopback())
            .collect::<Vec<SocketAddr>>();
        if addresses.is_empty() {
            return Err(ApiError::new(
                "api_non_loopback",
                "主机名没有解析出回环地址",
            ));
        }

        let mut last_error = None;
        let mut stream = None;
        for socket in addresses {
            match TcpStream::connect_timeout(&socket, timeout) {
                Ok(value) => {
                    stream = Some(value);
                    break;
                }
                Err(error) => last_error = Some(error),
            }
        }
        let mut stream = stream.ok_or_else(|| {
            ApiError::new(
                "connection_refused",
                format!(
                    "内核没在运行（连接被拒绝）：{}",
                    last_error
                        .map(|error| error.to_string())
                        .unwrap_or_else(|| format!("{host}:{port}"))
                ),
            )
        })?;
        stream
            .set_read_timeout(Some(timeout))
            .map_err(|error| ApiError::new("socket_timeout", error.to_string()))?;
        stream
            .set_write_timeout(Some(timeout))
            .map_err(|error| ApiError::new("socket_timeout", error.to_string()))?;

        let payload = body
            .map(serde_json::to_vec)
            .transpose()
            .map_err(|error| ApiError::new("serialize_failed", error.to_string()))?
            .unwrap_or_default();
        let host_header = self.endpoint.host_header(port);
        let request = format!(
            "{method} {path} HTTP/1.1\r\nHost: {host_header}\r\nAccept: application/json\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            payload.len()
        );
        stream
            .write_all(request.as_bytes())
            .and_then(|_| stream.write_all(&payload))
            .map_err(|error| friendly_io_error(error, timeout))?;

        let mut response = Vec::new();
        stream
            .read_to_end(&mut response)
            .map_err(|error| friendly_io_error(error, timeout))?;
        parse_http_response(&response)
    }

    fn effective_port(&self) -> Result<u16, ApiError> {
        match self.port_file.as_deref() {
            Some(path) => read_server_port(path).ok_or_else(|| {
                ApiError::new(
                    "port_unknown",
                    format!(
                        "{} 缺失或无效；为避免误连默认端口，已拒绝请求",
                        path.display()
                    ),
                )
            }),
            None => Ok(self.endpoint.port),
        }
    }
}

fn same_path(left: &Path, right: &Path) -> bool {
    match (std::fs::canonicalize(left), std::fs::canonicalize(right)) {
        (Ok(left), Ok(right)) => left == right,
        _ => left == right,
    }
}

fn read_server_port(path: &Path) -> Option<u16> {
    let raw = std::fs::read_to_string(path).ok()?;
    let port = raw.trim().parse::<u16>().ok()?;
    (port > 0).then_some(port)
}

fn validate_method(method: &str) -> Result<(), ApiError> {
    if matches!(method, "GET" | "POST") {
        return Ok(());
    }
    Err(ApiError::new(
        "invalid_method",
        "ApiClient 只允许 GET 或 POST",
    ))
}

fn validate_request_path(path: &str) -> Result<(), ApiError> {
    if !path.starts_with('/')
        || path
            .bytes()
            .any(|byte| byte.is_ascii_control() || byte == b' ')
    {
        return Err(ApiError::new(
            "invalid_path",
            "API 路径必须以 / 开头，且不能包含空白或控制字符",
        ));
    }
    Ok(())
}

fn parse_http_response(raw: &[u8]) -> Result<Value, ApiError> {
    let split = raw
        .windows(4)
        .position(|window| window == b"\r\n\r\n")
        .ok_or_else(|| ApiError::new("invalid_response", "内核返回的 HTTP 响应不完整"))?;
    let headers = String::from_utf8_lossy(&raw[..split]);
    let mut lines = headers.lines();
    let status_line = lines
        .next()
        .ok_or_else(|| ApiError::new("invalid_response", "缺少 HTTP 状态行"))?;
    let status = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|value| value.parse::<u16>().ok())
        .ok_or_else(|| ApiError::new("invalid_response", "HTTP 状态码无效"))?;
    let mut chunked = false;
    for line in lines {
        if let Some((name, value)) = line.split_once(':') {
            if name.eq_ignore_ascii_case("transfer-encoding")
                && value.to_ascii_lowercase().contains("chunked")
            {
                chunked = true;
            }
        }
    }
    let body = &raw[split + 4..];
    let body = if chunked {
        decode_chunked(body)?
    } else {
        body.to_vec()
    };
    let json = if body.is_empty() {
        serde_json::json!({})
    } else {
        serde_json::from_slice(&body).map_err(|_error| {
            ApiError::new(
                "invalid_json",
                format!(
                    "内核返回了无效 JSON（HTTP {status}）：{}",
                    String::from_utf8_lossy(&body[..body.len().min(160)])
                ),
            )
        })?
    };
    if (200..300).contains(&status) {
        if json.get("ok").and_then(Value::as_bool) == Some(false) {
            return Err(api_payload_error(status, &json));
        }
        Ok(json)
    } else {
        Err(api_payload_error(status, &json))
    }
}

fn decode_chunked(raw: &[u8]) -> Result<Vec<u8>, ApiError> {
    let mut rest = raw;
    let mut out = Vec::new();
    loop {
        let line_end = rest
            .windows(2)
            .position(|window| window == b"\r\n")
            .ok_or_else(|| ApiError::new("invalid_response", "chunked 响应缺少长度行"))?;
        let line = std::str::from_utf8(&rest[..line_end])
            .map_err(|error| ApiError::new("invalid_response", error.to_string()))?;
        let length = usize::from_str_radix(line.split(';').next().unwrap_or(line).trim(), 16)
            .map_err(|error| ApiError::new("invalid_response", error.to_string()))?;
        rest = &rest[line_end + 2..];
        if length == 0 {
            break;
        }
        if rest.len() < length + 2 {
            return Err(ApiError::new("invalid_response", "chunked 响应正文不完整"));
        }
        out.extend_from_slice(&rest[..length]);
        rest = &rest[length + 2..];
    }
    Ok(out)
}

fn api_payload_error(status: u16, json: &Value) -> ApiError {
    let error = json
        .get("error")
        .and_then(Value::as_str)
        .filter(|value| !value.trim().is_empty())
        .or_else(|| {
            json.get("probe")
                .and_then(|probe| probe.get("message"))
                .and_then(Value::as_str)
        })
        .unwrap_or("内核没有返回失败原因")
        .to_owned();
    ApiError {
        code: format!("http_{status}"),
        message: error,
        status: Some(status),
    }
}

fn friendly_io_error(error: std::io::Error, timeout: Duration) -> ApiError {
    if matches!(
        error.kind(),
        std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
    ) {
        return ApiError::new(
            "timeout",
            format!("内核没响应（{} 秒超时）", timeout.as_secs().max(1)),
        );
    }
    if matches!(
        error.kind(),
        std::io::ErrorKind::ConnectionRefused | std::io::ErrorKind::ConnectionReset
    ) {
        return ApiError::new("connection_refused", "内核没在运行（连接被拒绝）");
    }
    ApiError::new("io_error", error.to_string())
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct ApiError {
    pub code: String,
    pub message: String,
    pub status: Option<u16>,
}

impl ApiError {
    pub fn new(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
            status: None,
        }
    }
}

impl fmt::Display for ApiError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        if let Some(status) = self.status {
            write!(formatter, "{}（HTTP {status}）", self.message)
        } else {
            formatter.write_str(&self.message)
        }
    }
}

impl Error for ApiError {}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::thread;

    fn read_request(stream: &mut TcpStream) -> String {
        let mut raw = Vec::new();
        let mut chunk = [0_u8; 2048];
        loop {
            let size = stream.read(&mut chunk).unwrap();
            if size == 0 {
                break;
            }
            raw.extend_from_slice(&chunk[..size]);
            let Some(split) = raw.windows(4).position(|window| window == b"\r\n\r\n") else {
                continue;
            };
            let headers = String::from_utf8_lossy(&raw[..split]);
            let length = headers
                .lines()
                .find_map(|line| {
                    let (name, value) = line.split_once(':')?;
                    name.eq_ignore_ascii_case("content-length")
                        .then(|| value.trim().parse::<usize>().ok())
                        .flatten()
                })
                .unwrap_or(0);
            if raw.len() >= split + 4 + length {
                break;
            }
        }
        String::from_utf8_lossy(&raw).into_owned()
    }

    fn one_response(status: &str, body: &str) -> (ApiClient, thread::JoinHandle<String>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let response = format!(
            "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream);
            stream.write_all(response.as_bytes()).unwrap();
            request
        });
        (
            ApiClient::new(format!("http://127.0.0.1:{port}")).unwrap(),
            handle,
        )
    }

    fn temp_root(name: &str) -> PathBuf {
        let root = std::env::temp_dir().join(format!("whale-api-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        root
    }

    #[test]
    fn config_patch_wraps_patch_key() {
        let (client, request) = one_response("200 OK", r#"{"ok":true}"#);
        client
            .patch_config(serde_json::json!({"server.port": 8787}))
            .unwrap();
        let request = request.join().unwrap();
        assert!(request.contains(r#""patch":{"server.port":8787}"#));
    }

    #[test]
    fn clear_secret_uses_dedicated_route() {
        let (client, request) = one_response("200 OK", r#"{"ok":true}"#);
        client.clear_secrets(&["voice.apiKey"]).unwrap();
        let request = request.join().unwrap();
        assert!(request.starts_with("POST /api/config/clear-secrets "));
        assert!(request.contains(r#"{"paths":["voice.apiKey"]}"#));
    }

    #[test]
    fn parses_api_error_payload() {
        let (client, handle) = one_response(
            "400 Bad Request",
            r#"{"ok":false,"error":"端口不能小于 1"}"#,
        );
        let error = client.get("/api/config").unwrap_err();
        handle.join().unwrap();
        assert_eq!(error.status, Some(400));
        assert_eq!(error.message, "端口不能小于 1");
    }

    #[test]
    fn parses_chunked_json() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = [0_u8; 1024];
            let _ = stream.read(&mut request);
            stream
                .write_all(
                    b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n6\r\n{\"ok\":\r\n4\r\ntrue\r\n1\r\n}\r\n0\r\n\r\n",
                )
                .unwrap();
        });
        let client = ApiClient::new(format!("http://127.0.0.1:{port}")).unwrap();
        assert_eq!(client.get("/api/status").unwrap()["ok"], true);
        handle.join().unwrap();
    }

    #[test]
    fn rejects_non_loopback_hosts() {
        for url in [
            "http://192.168.1.20:8787",
            "http://10.0.0.1:8787",
            "http://example.com:8787",
            "http://0.0.0.0:8787",
        ] {
            let error = ApiClient::new(url).unwrap_err();
            assert_eq!(error.code, "api_non_loopback");
        }
    }

    #[test]
    fn ipv6_host_uses_brackets_in_host_header_and_dial_target() {
        let endpoint = Endpoint::parse("http://[::1]:9191").unwrap();
        assert_eq!(endpoint.host, "::1");
        assert_eq!(endpoint.host_header(9191), "[::1]:9191");
        let client = ApiClient {
            endpoint: endpoint.clone(),
            port_file: None,
            identity: None,
            timeout: Duration::from_secs(1),
        };
        assert_eq!(client.base_url().unwrap(), "http://[::1]:9191");
        assert_eq!(
            ("::1", 9191_u16)
                .to_socket_addrs()
                .unwrap()
                .next()
                .unwrap()
                .ip()
                .is_loopback(),
            true
        );
    }

    #[test]
    fn xdg_server_port_is_read_for_each_request() {
        let root = temp_root("dynamic-port");
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        fs::create_dir_all(&paths.data_home).unwrap();

        let (client, first) = {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let port = listener.local_addr().unwrap().port();
            fs::write(paths.data_home.join(SERVER_PORT_FILE), port.to_string()).unwrap();
            let handle = thread::spawn(move || {
                let (mut stream, _) = listener.accept().unwrap();
                let mut request = [0_u8; 1024];
                let _ = stream.read(&mut request);
                stream
                    .write_all(
                        b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}",
                    )
                    .unwrap();
            });
            (ApiClient::for_data_home(&paths.data_home), handle)
        };
        assert_eq!(client.get("/api/status").unwrap()["ok"], true);
        first.join().unwrap();

        let (second, next_port) = {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let port = listener.local_addr().unwrap().port();
            fs::write(paths.data_home.join(SERVER_PORT_FILE), port.to_string()).unwrap();
            let handle = thread::spawn(move || {
                let (mut stream, _) = listener.accept().unwrap();
                let mut request = [0_u8; 1024];
                let _ = stream.read(&mut request);
                stream
                    .write_all(
                        b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}",
                    )
                    .unwrap();
            });
            (handle, port)
        };
        assert!(next_port > 0);
        assert_eq!(client.get("/healthz").unwrap()["ok"], true);
        assert_eq!(
            client.base_url().unwrap(),
            format!("http://127.0.0.1:{next_port}")
        );
        second.join().unwrap();
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn bound_api_keeps_identity_and_health_on_the_same_verified_port() {
        let root = temp_root("bound-port");
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        fs::create_dir_all(&paths.data_home).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let port_file = paths.data_home.join(SERVER_PORT_FILE);
        fs::write(&port_file, port.to_string()).unwrap();
        let config = format!(
            "{{\"ok\":true,\"configFile\":\"{}\",\"settingsFile\":\"{}\"}}",
            paths.config_file().display(),
            paths.data_home.join("settings.json").display()
        );
        let handle = thread::spawn(move || {
            for index in 0..3 {
                let (mut stream, _) = listener.accept().unwrap();
                let request = read_request(&mut stream);
                let body = if request.starts_with("GET /healthz ") {
                    r#"{"ok":true,"up":true,"service":"whale-girl","pid":42}"#.to_owned()
                } else {
                    config.clone()
                };
                let response = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
                stream.write_all(response.as_bytes()).unwrap();
                if index == 1 {
                    fs::write(&port_file, "1").unwrap();
                }
            }
        });
        let client = ApiClient::from_paths(&paths);
        let api = client.bind_verified().unwrap();
        api.get("/api/config").unwrap();
        assert_eq!(api.get("/healthz").unwrap()["pid"], 42);
        handle.join().unwrap();
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn from_paths_without_port_file_never_falls_back_to_8787() {
        let root = temp_root("missing-port");
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        fs::create_dir_all(&paths.data_home).unwrap();
        let client = ApiClient::from_paths(&paths);
        let error = client.get("/api/status").unwrap_err();
        assert_eq!(error.code, "port_unknown");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn from_paths_rejects_a_server_for_another_workspace() {
        let root = temp_root("workspace");
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        fs::create_dir_all(&paths.data_home).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        fs::write(paths.data_home.join(SERVER_PORT_FILE), port.to_string()).unwrap();
        let body = r#"{"ok":true,"configFile":"/tmp/other/config.json","settingsFile":"/tmp/other/settings.json"}"#;
        let response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = [0_u8; 2048];
            let _ = stream.read(&mut request);
            stream.write_all(response.as_bytes()).unwrap();
        });
        let client = ApiClient::from_paths(&paths);
        let error = client.get("/api/status").unwrap_err();
        handle.join().unwrap();
        assert_eq!(error.code, "workspace_mismatch");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn from_paths_accepts_only_matching_config_and_settings_paths() {
        let root = temp_root("workspace-ok");
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        fs::create_dir_all(&paths.data_home).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        fs::write(paths.data_home.join(SERVER_PORT_FILE), port.to_string()).unwrap();
        let body = format!(
            "{{\"ok\":true,\"configFile\":\"{}\",\"settingsFile\":\"{}\"}}",
            paths.config_file().display(),
            paths.data_home.join("settings.json").display()
        );
        let response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = [0_u8; 2048];
            let _ = stream.read(&mut request);
            stream.write_all(response.as_bytes()).unwrap();
        });
        let client = ApiClient::from_paths(&paths);
        client.verify_workspace().unwrap();
        handle.join().unwrap();
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn explicit_port_keeps_workspace_identity_verification() {
        let root = temp_root("fixed-port-identity");
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        fs::create_dir_all(&paths.data_home).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let body = format!(
            "{{\"ok\":true,\"configFile\":\"{}\",\"settingsFile\":\"{}\"}}",
            paths.config_file().display(),
            paths.data_home.join("settings.json").display()
        );
        let response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream);
            assert!(request.starts_with("GET /api/config "));
            stream.write_all(response.as_bytes()).unwrap();
        });
        let client = ApiClient::from_paths_with_port(&paths, port).unwrap();
        client.verify_workspace().unwrap();
        handle.join().unwrap();
        assert_eq!(
            ApiClient::from_paths_with_port(&paths, 0).unwrap_err().code,
            "invalid_url"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn request_path_rejects_header_injection() {
        let client = ApiClient::new("http://127.0.0.1:8787").unwrap();
        let error = client.get("/api/status\r\nX-Bad: 1").unwrap_err();
        assert_eq!(error.code, "invalid_path");
    }
}
