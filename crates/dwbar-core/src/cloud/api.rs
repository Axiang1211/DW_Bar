//! What the Worker answers, and how its errors are told apart.
use serde::{Deserialize, Serialize};

/// The signed-in DW Bar account (`account` of the token responses, `GET /api/account`).
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Account {
    pub id: String,
    #[serde(default)]
    pub email: String,
    #[serde(default)]
    pub providers: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ApiError {
    /// 401 `expired`: refresh the access token and try again.
    Expired,
    /// 401 `signed_out` (or no session): back to the signed-out state.
    SignedOut,
    /// 503 `not_configured`: sign-in is not available on the server yet.
    NotConfigured,
    /// 429.
    RateLimited,
    /// No answer (offline, DNS, TLS, timeout).
    Network(String),
    /// Any other answer: status and the server's `error` code (or "").
    Server(u16, String),
}

impl ApiError {
    /// A short code the pages translate (`signed_out`, `network`, `server_500`, …).
    pub fn code(&self) -> String {
        match self {
            ApiError::Expired => "expired".into(),
            ApiError::SignedOut => "signed_out".into(),
            ApiError::NotConfigured => "not_configured".into(),
            ApiError::RateLimited => "rate_limited".into(),
            ApiError::Network(_) => "network".into(),
            ApiError::Server(_, e) if !e.is_empty() => e.clone(),
            ApiError::Server(s, _) => format!("server_{s}"),
        }
    }

    /// Worth an error report: the server failed, not the network or the user.
    pub fn reportable(&self) -> bool {
        matches!(self, ApiError::Server(s, _) if *s >= 500 || *s == 400 || *s == 200)
    }
}

impl std::fmt::Display for ApiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ApiError::Network(e) => write!(f, "network: {e}"),
            ApiError::Server(s, e) => write!(f, "http {s} {e}"),
            other => write!(f, "{}", other.code()),
        }
    }
}

/// The `error` field of a JSON error body, if any (letters, digits and `_` only).
pub fn error_code(body: &str) -> String {
    serde_json::from_str::<serde_json::Value>(body)
        .ok()
        .and_then(|v| v["error"].as_str().map(str::to_owned))
        .unwrap_or_default()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_')
        .take(40)
        .collect()
}

/// Sort an HTTP answer of an authenticated call into OK / the errors above.
pub fn classify(status: u16, body: &str) -> Result<(), ApiError> {
    if (200..300).contains(&status) {
        return Ok(());
    }
    let code = error_code(body);
    Err(match status {
        401 if code == "signed_out" => ApiError::SignedOut,
        // `expired`, or anything else a 401 says: one refresh decides.
        401 => ApiError::Expired,
        403 if code == "signed_out" => ApiError::SignedOut,
        429 => ApiError::RateLimited,
        503 if code == "not_configured" => ApiError::NotConfigured,
        s => ApiError::Server(s, code),
    })
}

/// `/api/auth/refresh` and `/api/auth/exchange`: a 401 always means signed out (the refresh
/// token was revoked, rotated away or ran out).
pub fn classify_token(status: u16, body: &str) -> Result<(), ApiError> {
    match classify(status, body) {
        Err(ApiError::Expired) => Err(ApiError::SignedOut),
        other => other,
    }
}

/// One window of a snapshot v2 agent.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct WindowV2 {
    #[serde(default)]
    pub period: String,
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub group: Option<String>,
    /// 0–100.
    #[serde(default)]
    pub used: f64,
    #[serde(default)]
    pub resets_at: Option<i64>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AgentV2 {
    pub agent: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub ok: bool,
    #[serde(default)]
    pub plan: Option<String>,
    #[serde(default)]
    pub notice: Option<String>,
    #[serde(default)]
    pub updated: i64,
    /// Salted hash of the AI account's email (see [`super::snapshot::account_hash`]).
    #[serde(default)]
    pub account: Option<String>,
    #[serde(default)]
    pub windows: Vec<WindowV2>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatteryV2 {
    pub percent: u8,
    #[serde(default)]
    pub charging: bool,
    /// Low Power Mode / energy saver (2.0.8). Older versions don't send it: false.
    #[serde(default)]
    pub low_power: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BluetoothV2 {
    #[serde(default)]
    pub id: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub kind: String,
    /// `None`: connected, but its battery can't be read (an iPhone's headphones, 2.0.7).
    #[serde(default)]
    pub percent: Option<u8>,
    #[serde(default)]
    pub charging: bool,
}

/// Snapshot v2 as another device uploaded it. Unknown or broken parts are skipped.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SnapshotV2 {
    #[serde(default)]
    pub v: u32,
    #[serde(default)]
    pub at: i64,
    #[serde(default)]
    pub battery: Option<BatteryV2>,
    #[serde(default, deserialize_with = "lenient_list")]
    pub agents: Vec<AgentV2>,
    #[serde(default, deserialize_with = "lenient_list")]
    pub bluetooth: Vec<BluetoothV2>,
}

/// A list where an entry that does not parse is dropped instead of failing the whole answer.
fn lenient_list<'de, D, T>(d: D) -> Result<Vec<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: serde::de::DeserializeOwned,
{
    let v = Option::<Vec<serde_json::Value>>::deserialize(d)?.unwrap_or_default();
    Ok(v.into_iter().filter_map(|x| serde_json::from_value(x).ok()).collect())
}

/// One device of `GET /api/state`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RemoteDevice {
    pub id: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub os: String,
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    pub app_version: Option<String>,
    #[serde(default)]
    pub updated: i64,
    #[serde(default)]
    pub online: bool,
    #[serde(default, deserialize_with = "lenient_snapshot")]
    pub snapshot: Option<SnapshotV2>,
}

fn lenient_snapshot<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<SnapshotV2>, D::Error> {
    let v = Option::<serde_json::Value>::deserialize(d)?;
    Ok(v.and_then(|x| serde_json::from_value(x).ok()))
}

/// `GET /api/state`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct StateResponse {
    #[serde(default)]
    pub now: i64,
    #[serde(default, deserialize_with = "lenient_list")]
    pub devices: Vec<RemoteDevice>,
}

impl StateResponse {
    pub fn parse(body: &str) -> Option<Self> {
        serde_json::from_str(body).ok()
    }
}

/// `GET /api/account` (the parts DW Bar shows; `devices` comes from `/api/state`).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AccountInfo {
    pub id: String,
    #[serde(default)]
    pub email: String,
    #[serde(default)]
    pub providers: Vec<String>,
    #[serde(default)]
    pub created: i64,
}

impl AccountInfo {
    pub fn parse(body: &str) -> Option<Self> {
        serde_json::from_str::<AccountInfo>(body).ok().filter(|a| !a.id.is_empty())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn errors() {
        assert_eq!(classify(204, ""), Ok(()));
        assert_eq!(classify(401, r#"{"error":"expired"}"#), Err(ApiError::Expired));
        assert_eq!(classify(401, r#"{"error":"signed_out"}"#), Err(ApiError::SignedOut));
        assert_eq!(classify(401, "nope"), Err(ApiError::Expired));
        assert_eq!(classify_token(401, r#"{"error":"expired"}"#), Err(ApiError::SignedOut));
        assert_eq!(classify(429, ""), Err(ApiError::RateLimited));
        assert_eq!(classify(503, r#"{"error":"not_configured"}"#), Err(ApiError::NotConfigured));
        assert_eq!(classify(503, ""), Err(ApiError::Server(503, String::new())));
        assert_eq!(classify(400, r#"{"error":"bad <code>"}"#), Err(ApiError::Server(400, "badcode".into())));
        assert_eq!(ApiError::Server(500, String::new()).code(), "server_500");
        assert!(ApiError::Server(500, String::new()).reportable());
        assert!(!ApiError::Network("x".into()).reportable());
        assert!(!ApiError::Server(404, String::new()).reportable());
    }

    #[test]
    fn state_parses_leniently() {
        let body = r#"{"now":100,"devices":[
            {"id":"a","name":"Mac","os":"macos","kind":"computer","app_version":"2.0.1","updated":90,"online":true,
             "snapshot":{"v":2,"at":90,"battery":{"percent":80,"charging":true,"low_power":true},
               "agents":[{"agent":"claude","name":"Claude","ok":true,"updated":90,"account":"0123456789abcdef",
                 "windows":[{"period":"five_hour","label":"5 小時","group":null,"used":12.5,"resets_at":200}]},
                 {"broken":true}],
               "bluetooth":[{"id":"bt:1","name":"AirPods","kind":"headphones","percent":70,"charging":false},
                 {"id":"bt:2","name":"WH-1000XM5","kind":"headphones","percent":null,"charging":false}]}},
            {"id":"b","name":"iPhone","os":"ios","kind":"phone","updated":10,"online":false,"snapshot":"garbage"},
            {"no_id":1}]}"#;
        let s = StateResponse::parse(body).unwrap();
        assert_eq!(s.devices.len(), 2);
        let snap = s.devices[0].snapshot.as_ref().unwrap();
        assert_eq!(snap.agents.len(), 1);
        assert_eq!(snap.agents[0].windows[0].used, 12.5);
        assert_eq!(snap.bluetooth[0].percent, Some(70));
        assert_eq!(snap.bluetooth[1].percent, None, "connected, battery unknown");
        assert!(snap.battery.as_ref().unwrap().low_power);
        let old: BatteryV2 = serde_json::from_str(r#"{"percent":80,"charging":true}"#).unwrap();
        assert!(!old.low_power, "2.0.7 and older");
        assert!(s.devices[1].snapshot.is_none());
        assert!(StateResponse::parse("not json").is_none());
        let a = AccountInfo::parse(r#"{"id":"x","email":"a@b.c","providers":["google","apple"],"created":5,"devices":[]}"#).unwrap();
        assert_eq!(a.providers.len(), 2);
        assert_eq!(error_code(r#"{"error":"not_configured"}"#), "not_configured");
    }
}
