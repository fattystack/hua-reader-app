//! Live AllManga through the C API the app calls, against the current Keiyoushi APK.
//! `DEXVM_LIVE=1` downloads the APK from the repo index and hits api.mkissa.net.
//! Without that variable the test passes immediately so an offline `cargo test` stays quiet.
use base64::Engine as _;
use dexvm_ffi::{
    dex_close, dex_free_string, dex_latest_json, dex_open, dex_popular_json, dex_search_json, dex_set_http,
    dex_sources_json,
};
use serde_json::Value;
use std::ffi::{CStr, CString};
use std::process::Command;

fn cstr(p: *const i8) -> String {
    if p.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(p).to_string_lossy().into_owned() }
}

fn take(p: *mut i8) -> Value {
    let s = cstr(p);
    if !p.is_null() {
        unsafe { dex_free_string(p) }
    }
    serde_json::from_str(&s).unwrap_or(Value::Null)
}

extern "C" fn http_cb(_user: *mut std::ffi::c_void, req_json: *const i8) -> *mut i8 {
    let v: Value = serde_json::from_str(&cstr(req_json)).unwrap_or(Value::Null);
    let method = v["method"].as_str().unwrap_or("GET");
    let url = v["url"].as_str().unwrap_or("");
    let mut cmd = Command::new("curl");
    cmd.args(["-sS", "--max-time", "30", "-D", "-", "-o", "/tmp/allmanga-body.bin", "-X", method, "-w", "\n__CODE__%{http_code}"]);
    if let Some(hs) = v["headers"].as_array() {
        for h in hs {
            let k = h[0].as_str().unwrap_or("");
            let val = h[1].as_str().unwrap_or("");
            if k.eq_ignore_ascii_case("content-length") || k.eq_ignore_ascii_case("host") {
                continue;
            }
            cmd.arg("-H").arg(format!("{k}: {val}"));
        }
    }
    if let Some(b) = v["body"].as_str() {
        cmd.arg("--data-binary").arg(b);
    }
    cmd.arg(url);
    let (code, headers, body) = match cmd.output() {
        Err(e) => (0, Vec::new(), e.to_string().into_bytes()),
        Ok(o) => {
            let text = String::from_utf8_lossy(&o.stdout);
            let (hdr, code_s) = text.rsplit_once("__CODE__").unwrap_or((text.as_ref(), "0"));
            let code: i64 = code_s.trim().parse().unwrap_or(0);
            let headers = hdr
                .lines()
                .filter_map(|line| line.split_once(':').map(|(k, v)| serde_json::json!([k.trim(), v.trim()])))
                .collect();
            let body = std::fs::read("/tmp/allmanga-body.bin").unwrap_or_default();
            (code, headers, body)
        }
    };
    let resp = serde_json::json!({
        "code": code,
        "message": "ok",
        "headers": headers,
        "body_b64": base64::engine::general_purpose::STANDARD.encode(body),
    });
    CString::new(resp.to_string()).unwrap().into_raw()
}

fn apk_path() -> String {
    if let Ok(p) = std::env::var("DEXVM_APK") {
        return p;
    }
    let cached = "/tmp/allmanga/allmanga.apk";
    if std::path::Path::new(cached).exists() {
        return cached.to_string();
    }
    let index = Command::new("curl")
        .args(["-fsSL", "https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.json"])
        .output()
        .expect("download keiyoushi index");
    let index: Value = serde_json::from_slice(&index.stdout).expect("index json");
    let ext = index["extensionList"]["extensions"]
        .as_array()
        .and_then(|a| a.iter().find(|e| e["packageName"].as_str() == Some("eu.kanade.tachiyomi.extension.en.allanime")))
        .expect("AllManga in the Keiyoushi index");
    let url = ext["resources"]["apkUrl"].as_str().expect("apk url");
    std::fs::create_dir_all("/tmp/allmanga").unwrap();
    let status = Command::new("curl").args(["-fsSL", "-o", cached, url]).status().expect("curl apk");
    assert!(status.success(), "download {url}");
    cached.to_string()
}

fn titles(v: &Value) -> Vec<String> {
    v["mangas"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|m| m["title"].as_str().map(str::to_string))
        .collect()
}

#[test]
fn allmanga_popular_latest_and_search_against_the_live_api() {
    if std::env::var("DEXVM_LIVE").ok().as_deref() != Some("1") {
        eprintln!("DEXVM_LIVE is unset; skipping the live AllManga check");
        return;
    }
    let path = apk_path();
    let cpath = CString::new(path).unwrap();
    let handle = std::thread::Builder::new()
        .name("dexvm".into())
        .stack_size(64 << 20)
        .spawn(move || unsafe {
            let mut err: *mut i8 = std::ptr::null_mut();
            let e = dex_open(cpath.as_ptr(), &mut err);
            assert!(!e.is_null(), "open: {}", cstr(err));
            dex_set_http(e, Some(http_cb), std::ptr::null_mut());
            let sources = take(dex_sources_json(e));
            assert_eq!(sources[0]["name"], "AllManga");
            assert_eq!(sources[0]["base_url"], "https://mkissa.to");

            let popular = take(dex_popular_json(e, 0, 1));
            assert!(popular.get("error").is_none(), "{popular}");
            assert!(titles(&popular).len() >= 5, "{popular}");

            let latest = take(dex_latest_json(e, 0, 1));
            assert!(latest.get("error").is_none(), "{latest}");
            assert!(titles(&latest).len() >= 5, "{latest}");

            let q = CString::new("one piece").unwrap();
            let search = take(dex_search_json(e, 0, 1, q.as_ptr(), std::ptr::null()));
            assert!(search.get("error").is_none(), "{search}");
            assert!(titles(&search).iter().any(|t| t == "One Piece"), "{search}");
            dex_close(e);
        })
        .unwrap();
    handle.join().unwrap();
}
