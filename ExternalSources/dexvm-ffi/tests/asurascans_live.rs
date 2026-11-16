//! Live Asura Scans sandbox: the current Keiyoushi APK through the C API the app calls, against the real site.
//! `DEXVM_LIVE=1` runs it; otherwise it passes at once so an offline `cargo test` stays quiet.
//! Every request is printed with the User-Agent the source asked for and whether Cloudflare challenged it.
//! The engine gets the app's iPhone Safari agent as its default (`dex_set_user_agent`), so the source adds the headers
//! that browser sends. `ASURA_UA` / `ASURA_COOKIE` stand in for the agent and clearance the in-app browser hands over.
//! Run: `DEXVM_LIVE=1 cargo test --test asurascans_live -- --nocapture`
use base64::Engine as _;
use dexvm_ffi::{
    dex_close, dex_free_string, dex_image_json, dex_open, dex_pages_json, dex_popular_json, dex_set_http, dex_set_user_agent, dex_sources_json, dex_take_slept_ms, dex_update_json,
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
    // One body file per thread: the image lanes fetch at the same time.
    let body_path = &format!("/tmp/asura/body-{:?}.bin", std::thread::current().id());
    let mut cmd = Command::new("curl");
    cmd.args(["-sS", "-L", "--max-time", "30", "-D", "-", "-o", body_path, "-X", method]);
    cmd.args(["-w", "\n__URL__%{url_effective}\n__CODE__%{http_code}"]);
    let mut ua = String::from("(none)");
    let mut accept = String::from("(none)");
    for h in v["headers"].as_array().into_iter().flatten() {
        let k = h[0].as_str().unwrap_or("");
        let val = h[1].as_str().unwrap_or("");
        if k.eq_ignore_ascii_case("content-length") || k.eq_ignore_ascii_case("host") {
            continue;
        }
        if k.eq_ignore_ascii_case("user-agent") {
            ua = val.to_string();
            continue;
        }
        if k.eq_ignore_ascii_case("accept") {
            accept = val.to_string();
        }
        cmd.arg("-H").arg(format!("{k}: {val}"));
    }
    cmd.arg("-A").arg(&ua);
    if let Ok(c) = std::env::var("ASURA_COOKIE") {
        cmd.arg("-b").arg(c);
    }
    if let Some(b) = v["body"].as_str() {
        cmd.arg("--data-binary").arg(b);
    }
    cmd.arg(url);
    let o = cmd.output().expect("curl");
    let text = String::from_utf8_lossy(&o.stdout).into_owned();
    let (rest, code_s) = text.rsplit_once("__CODE__").unwrap_or((&text, "0"));
    let (hdr, final_url) = rest.rsplit_once("__URL__").unwrap_or((rest, url));
    let code: i64 = code_s.trim().parse().unwrap_or(0);
    // With -L, -D holds every hop; keep the last block.
    let last = hdr.trim().rsplit("\r\n\r\n").next().unwrap_or("");
    let headers: Vec<Value> = last
        .lines()
        .filter_map(|line| line.split_once(':').map(|(k, v)| serde_json::json!([k.trim(), v.trim()])))
        .collect();
    let body = std::fs::read(body_path).unwrap_or_default();
    let mitigated = last.to_lowercase().contains("cf-mitigated: challenge");
    eprintln!(
        "[http] {method} {url}\n       -> {code} {}{}\n       UA: {ua}\n       Accept: {accept}",
        final_url.trim(),
        if mitigated { "  ** CLOUDFLARE CHALLENGE **" } else { "" }
    );
    let resp = serde_json::json!({
        "code": code,
        "message": "ok",
        "headers": headers,
        "body_b64": base64::engine::general_purpose::STANDARD.encode(body),
        "url": final_url.trim(),
    });
    CString::new(resp.to_string()).unwrap().into_raw()
}

/// `WebCheck.userAgent` on iOS 26.1.
const IPHONE_UA: &str = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1";

fn apk_path() -> String {
    if let Ok(p) = std::env::var("DEXVM_APK") {
        return p;
    }
    let cached = "/tmp/asura/asura.apk";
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
        .and_then(|a| a.iter().find(|e| e["packageName"].as_str() == Some("eu.kanade.tachiyomi.extension.en.asurascans")))
        .expect("Asura Scans in the Keiyoushi index");
    let url = ext["resources"]["apkUrl"].as_str().expect("apk url");
    std::fs::create_dir_all("/tmp/asura").unwrap();
    let status = Command::new("curl").args(["-fsSL", "-o", cached, url]).status().expect("curl apk");
    assert!(status.success(), "download {url}");
    cached.to_string()
}

/// The app's image pool: three engines, each on its own thread, taking (page URL, image URL) jobs from one queue.
/// The engines are opened inside the timing, as the app opens its own on first use. Without `at_once`, one download runs
/// at a time and the engines take turns, as the app's lanes do when the reader asks for one page after another.
fn on_three_engines(jobs: Vec<(String, String)>, at_once: bool) {
    let turn = std::sync::Arc::new((std::sync::Mutex::new(0usize), std::sync::Condvar::new()));
    let queue = std::sync::Arc::new(std::sync::Mutex::new(jobs));
    let path = apk_path();
    let lanes: Vec<_> = (0..3)
        .map(|k| {
            let (queue, turn) = (queue.clone(), turn.clone());
            let path = CString::new(path.clone()).unwrap();
            std::thread::Builder::new()
                .stack_size(64 << 20)
                .spawn(move || unsafe {
                    let mut err: *mut i8 = std::ptr::null_mut();
                    let lane = dex_open(path.as_ptr(), &mut err);
                    dex_set_http(lane, Some(http_cb), std::ptr::null_mut());
                    let ua = CString::new(IPHONE_UA).unwrap();
                    dex_set_user_agent(lane, ua.as_ptr());
                    take(dex_sources_json(lane));
                    loop {
                        let (lock, wake) = &*turn;
                        let mut held = if at_once { None } else { Some(lock.lock().unwrap()) };
                        while let Some(n) = held.as_deref() {
                            if n % 3 == k { break }
                            held = Some(wake.wait(held.take().unwrap()).unwrap());
                        }
                        let Some((page, image)) = queue.lock().unwrap().pop() else {
                            if let Some(mut n) = held { *n += 1; wake.notify_all(); }
                            break;
                        };
                        let (page, image) = (CString::new(page).unwrap(), CString::new(image).unwrap());
                        let r = take(dex_image_json(lane, 0, page.as_ptr(), image.as_ptr()));
                        if let Some(mut n) = held { *n += 1; wake.notify_all(); }
                        assert!(r.get("error").is_none(), "image {image:?}: {r}");
                    }
                    dex_close(lane);
                })
                .unwrap()
        })
        .collect();
    lanes.into_iter().for_each(|t| t.join().unwrap());
}

#[test]
fn asurascans_popular_and_series_against_the_live_site() {
    if std::env::var("DEXVM_LIVE").ok().as_deref() != Some("1") {
        eprintln!("DEXVM_LIVE is unset; skipping the live Asura Scans check");
        return;
    }
    std::fs::create_dir_all("/tmp/asura").unwrap();
    let cpath = CString::new(apk_path()).unwrap();
    std::thread::Builder::new()
        .name("dexvm".into())
        .stack_size(64 << 20)
        .spawn(move || unsafe {
            let mut err: *mut i8 = std::ptr::null_mut();
            let started = std::time::Instant::now();
            let e = dex_open(cpath.as_ptr(), &mut err);
            assert!(!e.is_null(), "open: {}", cstr(err));
            eprintln!("engine opened in {:?}", started.elapsed());
            dex_set_http(e, Some(http_cb), std::ptr::null_mut());
            let ua = std::env::var("ASURA_UA").unwrap_or_else(|_| IPHONE_UA.to_string());
            let ua = CString::new(ua).unwrap();
            dex_set_user_agent(e, ua.as_ptr());
            eprintln!("sources: {}", take(dex_sources_json(e)));

            let popular = take(dex_popular_json(e, 0, 1));
            assert!(popular.get("error").is_none(), "popular: {popular}");
            let first = popular["mangas"][0].clone();
            eprintln!("first series: {first}");

            // Covers, one engine call each, as the Browse grid asks for them.
            let started = std::time::Instant::now();
            let covers: Vec<String> = popular["mangas"].as_array().unwrap().iter().filter_map(|m| m["thumbnail_url"].as_str().map(str::to_string)).collect();
            for url in &covers {
                let page = CString::new("").unwrap();
                let image = CString::new(url.as_str()).unwrap();
                let r = take(dex_image_json(e, 0, page.as_ptr(), image.as_ptr()));
                assert!(r.get("error").is_none(), "cover {url}: {r}");
            }
            eprintln!("{} covers one after another: {:?}", covers.len(), started.elapsed());

            // The app's image pool: three engines, each on its own thread, sharing the covers.
            let started = std::time::Instant::now();
            on_three_engines(covers.iter().map(|url| (String::new(), url.clone())).collect(), true);
            eprintln!("{} covers on three engines: {:?}", covers.len(), started.elapsed());

            let m = CString::new(first.to_string()).unwrap();
            let known = CString::new("[]").unwrap();
            let started = std::time::Instant::now();
            let update = take(dex_update_json(e, 0, m.as_ptr(), known.as_ptr()));
            eprintln!("series page (details and chapters) in {:?}", started.elapsed());
            let chapters = update["chapters"].as_array().map_or(0, Vec::len);
            eprintln!("update: error={} chapters={chapters}", update["error"]);
            assert!(update.get("error").is_none(), "update: {}", update["error"]);
            assert!(chapters > 0);

            // Covers are exempt from Asura's limiter, so nothing so far waited on it.
            eprintln!("rate limiter waited {} ms while browsing", dex_take_slept_ms(e));
            // A chapter's pages as the reader downloads them: the first half one at a time on one engine, the second half
            // three at a time on the image pool. Different pages, so neither half reads what the other warmed a cache with.
            let chapter = CString::new(update["chapters"][0].to_string()).unwrap();
            let pages = take(dex_pages_json(e, 0, chapter.as_ptr()));
            let pages: Vec<(String, String)> = pages.as_array().expect("pages").iter()
                .map(|p| (p["url"].as_str().unwrap_or("").to_string(), p["image_url"].as_str().unwrap_or("").to_string()))
                .collect();
            let half = pages.len() / 2;
            let started = std::time::Instant::now();
            for (page, image) in &pages[..half] {
                let (page, image) = (CString::new(page.as_str()).unwrap(), CString::new(image.as_str()).unwrap());
                let r = take(dex_image_json(e, 0, page.as_ptr(), image.as_ptr()));
                assert!(r.get("error").is_none(), "page: {r}");
            }
            eprintln!("{half} chapter pages one after another: {:?}", started.elapsed());
            // Asura paces pages at 2 per 2 s; the engine reports that wait, which is how the app learns to keep this
            // package's images on one lane.
            let waited = dex_take_slept_ms(e);
            eprintln!("rate limiter waited {waited} ms over those pages");
            assert!(waited > 0, "Asura's page rate limit should make the engine wait");
            let started = std::time::Instant::now();
            on_three_engines(pages[half..half * 2].to_vec(), true);
            eprintln!("{half} chapter pages on three engines: {:?}", started.elapsed());
            // The next chapter's pages one at a time on the pool: what the reader does today.
            // Moving on to the next chapter: its page list, then its first page, before the reader can show it.
            std::thread::sleep(std::time::Duration::from_secs(3)); // the reader spent a while on the pages above
            let started = std::time::Instant::now();
            let chapter = CString::new(update["chapters"][1].to_string()).unwrap();
            let next = take(dex_pages_json(e, 0, chapter.as_ptr()));
            let listed = started.elapsed();
            let (page, image) = (CString::new(next[0]["url"].as_str().unwrap_or("")).unwrap(), CString::new(next[0]["image_url"].as_str().unwrap_or("")).unwrap());
            let r = take(dex_image_json(e, 0, page.as_ptr(), image.as_ptr()));
            assert!(r.get("error").is_none(), "page: {r}");
            eprintln!("next chapter: page list {listed:?}, first page in {:?}", started.elapsed());
            let next: Vec<(String, String)> = next.as_array().expect("pages").iter().take(half)
                .map(|p| (p["url"].as_str().unwrap_or("").to_string(), p["image_url"].as_str().unwrap_or("").to_string()))
                .collect();
            let started = std::time::Instant::now();
            on_three_engines(next.clone(), false);
            eprintln!("{} chapter pages one at a time on three engines: {:?}", next.len(), started.elapsed());
            dex_close(e);
        })
        .unwrap()
        .join()
        .unwrap();
}
