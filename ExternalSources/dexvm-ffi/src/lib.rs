//! Minimal C API over dexvm's Keiyoushi bridge. Spike code, JSON in/out.
use base64::Engine as _;
use dexvm::permission::{FilesystemPermission, Permission, ProcessPermission};
use dexvm::vm::object::JsonVal;
use dexvm::keiyoushi::{Chapter, FilterNode, FilterValue, HttpData, HttpResp, Keiyoushi, Manga, Source};
use serde_json::{json, Value};
use std::ffi::{c_char, c_void, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};

extern "C" {
    fn free(p: *mut c_void);
}

pub struct DexEngine {
    ext: Keiyoushi,
    sources: Vec<Source>,
    /// Per source: declares getMangaUpdate (tachiyomix 1.6), so details and chapters come from one call.
    update: Vec<bool>,
}

type HttpCb = extern "C" fn(*mut c_void, *const c_char) -> *mut c_char;

fn out(s: String) -> *mut c_char {
    CString::new(s.replace('\0', "")).unwrap().into_raw()
}

fn err_json(msg: impl std::fmt::Display) -> String {
    json!({ "error": msg.to_string() }).to_string()
}

thread_local! {
    static LAST_PANIC: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) };
}

/// Keeps the panic's message and place, so a failing source reports what broke instead of a bare "panic".
fn record_panics() {
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        let default = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            let msg = info.payload().downcast_ref::<&str>().map(|s| s.to_string())
                .or_else(|| info.payload().downcast_ref::<String>().cloned())
                .unwrap_or_default();
            let at = info.location().map(|l| format!(" ({}:{})", l.file(), l.line())).unwrap_or_default();
            LAST_PANIC.with(|p| *p.borrow_mut() = format!("{msg}{at}"));
            default(info);
        }));
    });
}

fn guard(f: impl FnOnce() -> Result<Value, String>) -> *mut c_char {
    record_panics();
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(v)) => out(v.to_string()),
        Ok(Err(e)) => out(err_json(e)),
        Err(_) => out(err_json(format!("panic inside dexvm: {}", LAST_PANIC.with(|p| p.take())))),
    }
}

unsafe fn cstr(p: *const c_char) -> String {
    CStr::from_ptr(p).to_string_lossy().into_owned()
}

// 1.6+ extensions hang a `memo` JsonObject on SManga/SChapter that later calls need back verbatim.
fn memo_v(m: &Option<JsonVal>) -> Value {
    fn go(v: &JsonVal) -> Value {
        match v {
            JsonVal::Object(o) => Value::Object(o.iter().map(|(k, v)| (k.clone(), go(v))).collect()),
            JsonVal::Array(a) => Value::Array(a.iter().map(go).collect()),
            JsonVal::Str(s) => json!(s),
            JsonVal::Int(i) => json!(i),
            JsonVal::Double(d) => json!(d),
            JsonVal::Bool(b) => json!(b),
            JsonVal::Null => Value::Null,
        }
    }
    m.as_ref().map(go).unwrap_or(Value::Null)
}

fn memo_from(v: &Value) -> Option<JsonVal> {
    Some(match v {
        Value::Null => return None,
        Value::Object(o) => JsonVal::Object(o.iter().map(|(k, v)| (k.clone(), memo_from(v).unwrap_or(JsonVal::Null))).collect()),
        Value::Array(a) => JsonVal::Array(a.iter().map(|v| memo_from(v).unwrap_or(JsonVal::Null)).collect()),
        Value::String(s) => JsonVal::Str(s.clone()),
        Value::Bool(b) => JsonVal::Bool(*b),
        Value::Number(n) => n.as_i64().map(JsonVal::Int).unwrap_or_else(|| JsonVal::Double(n.as_f64().unwrap_or(0.0))),
    })
}

fn manga_v(m: &Manga) -> Value {
    json!({"title":m.title,"author":m.author,"artist":m.artist,"description":m.description,
           "genre":m.genre,"status":m.status,"thumbnail_url":m.thumbnail_url,"url":m.url,"memo":memo_v(&m.memo)})
}

fn manga_from(v: &Value) -> Manga {
    let s = |k: &str| v[k].as_str().unwrap_or("").to_string();
    Manga {
        title: s("title"), author: s("author"), artist: s("artist"), description: s("description"),
        genre: s("genre"), status: v["status"].as_i64().unwrap_or(0) as i32,
        thumbnail_url: s("thumbnail_url"), url: s("url"), memo: memo_from(&v["memo"]),
    }
}

fn src(e: &DexEngine, i: i32) -> Result<Source, String> {
    e.sources.get(i as usize).copied().ok_or_else(|| "bad source index".to_string())
}

#[no_mangle]
pub unsafe extern "C" fn dex_open(path: *const c_char, err: *mut *mut c_char) -> *mut DexEngine {
    record_panics();
    let r = catch_unwind(AssertUnwindSafe(|| {
        let mut ext = Keiyoushi::open(&cstr(path)).map_err(|e| format!("{e:?}"))?;
        // Third-party code: keep network (it only reaches the app's HTTP callback), drop files, processes and env.
        // The one place on disk it keeps is its own cache folder, a fresh temporary one per engine, as an Android app
        // has: sources such as Asura Scans make a folder there for the genres they fetch, and getFilterList fails without it.
        let ctx = ext.ctx();
        ctx.revoke(&Permission::Filesystem(FilesystemPermission::Any));
        ctx.revoke(&Permission::Process(ProcessPermission::Any));
        ctx.revoke(&Permission::Env);
        let cache = ctx.vm().cache_root_path().to_string();
        ctx.grant(Permission::Filesystem(FilesystemPermission::Path(cache)));
        Ok::<_, String>(ext)
    }));
    match r {
        Ok(Ok(ext)) => Box::into_raw(Box::new(DexEngine { ext, sources: vec![], update: vec![] })),
        Ok(Err(m)) => { if !err.is_null() { *err = out(m) }; std::ptr::null_mut() }
        Err(_) => { if !err.is_null() { *err = out(format!("panic: {}", LAST_PANIC.with(|p| p.take()))) }; std::ptr::null_mut() }
    }
}

#[no_mangle]
pub unsafe extern "C" fn dex_close(e: *mut DexEngine) {
    if !e.is_null() { drop(Box::from_raw(e)) }
}

#[no_mangle]
pub unsafe extern "C" fn dex_set_http(e: *mut DexEngine, cb: Option<HttpCb>, user: *mut c_void) {
    let Some(cb) = cb else { return };
    let user = user as usize;
    (*e).ext.set_http(move |req: &HttpData| {
        let rj = json!({"method":req.method,"url":req.url,"headers":req.headers,"body":req.body}).to_string();
        let c = CString::new(rj.replace('\0', "")).unwrap();
        let p = cb(user as *mut c_void, c.as_ptr());
        let fail = |m: &str| HttpResp { code: 0, message: m.into(), headers: vec![], body: None, url: None };
        if p.is_null() { return fail("host returned null"); }
        let s = unsafe { cstr(p) };
        unsafe { free(p as *mut c_void) };
        let Ok(v) = serde_json::from_str::<Value>(&s) else { return fail("bad host json") };
        let headers = v["headers"].as_array().map(|a| {
            a.iter().filter_map(|h| Some((h[0].as_str()?.to_string(), h[1].as_str()?.to_string()))).collect()
        }).unwrap_or_default();
        HttpResp {
            code: v["code"].as_i64().unwrap_or(0) as i32,
            message: v["message"].as_str().unwrap_or("").to_string(),
            headers,
            body: v["body_b64"].as_str().and_then(|b| base64::engine::general_purpose::STANDARD.decode(b).ok()),
            url: v["url"].as_str().filter(|u| !u.is_empty()).map(String::from),
        }
    });
}

/// The User-Agent a request goes out with when the source set none, as mihon's `UserAgentInterceptor` adds its
/// default one. It must name the browser the app's in-app browser is (its WebKit agent): the source's browser
/// headers follow it, and Cloudflare only honours a clearance on a page request that carries them.
#[no_mangle]
pub unsafe extern "C" fn dex_set_user_agent(e: *mut DexEngine, ua: *const c_char) {
    let ua = cstr(ua);
    if ua.is_empty() { return }
    (*e).ext.set_host_headers(move |_host: &str| (Some(ua.clone()), None));
}

/// Milliseconds the extension spent waiting (sleeps and timed waits, where rate limiters wait) since the last call,
/// then resets. The host learns from it that a source paces its requests.
#[no_mangle]
pub unsafe extern "C" fn dex_take_slept_ms(e: *mut DexEngine) -> u64 {
    (*e).ext.ctx().vm().take_slept().as_millis() as u64
}

#[no_mangle]
pub unsafe extern "C" fn dex_sources_json(e: *mut DexEngine) -> *mut c_char {
    let e = &mut *e;
    guard(|| {
        // Kept once found: a source instance holds state, so asking again would build a second one.
        if e.sources.is_empty() {
            e.sources = e.ext.sources().map_err(|x| e.ext.describe_error(&x))?;
            e.update = e.sources.clone().iter().map(|s| e.ext.declares_method(s, "getMangaUpdate")).collect();
        }
        let mut v = vec![];
        for (i, s) in e.sources.clone().iter().enumerate() {
            let name = e.ext.source_name(s).unwrap_or_default();
            let lang = e.ext.source_lang(s).unwrap_or_default();
            let base = e.ext.source_base_url(s).unwrap_or_default();
            // Mihon offers Latest only when the source says it has one; a source that can't answer keeps it.
            let latest = e.ext.supports_latest(s).unwrap_or(true);
            v.push(json!({"index":i,"name":name,"lang":lang,"base_url":base,"manga_update":e.update[i],"supports_latest":latest}));
        }
        Ok(Value::Array(v))
    })
}

#[no_mangle]
pub unsafe extern "C" fn dex_popular_json(e: *mut DexEngine, s: i32, page: i32) -> *mut c_char {
    let e = &mut *e;
    guard(|| {
        let s = src(e, s)?;
        let p = e.ext.popular_coro(&s, page).map_err(|x| e.ext.describe_error(&x))?;
        Ok(json!({"has_next":p.has_next,"mangas":p.mangas.iter().map(manga_v).collect::<Vec<_>>()}))
    })
}

#[no_mangle]
pub unsafe extern "C" fn dex_latest_json(e: *mut DexEngine, s: i32, page: i32) -> *mut c_char {
    let e = &mut *e;
    guard(|| {
        let s = src(e, s)?;
        let p = e.ext.latest_coro(&s, page).map_err(|x| e.ext.describe_error(&x))?;
        Ok(json!({"has_next":p.has_next,"mangas":p.mangas.iter().map(manga_v).collect::<Vec<_>>()}))
    })
}

/// A source filter as JSON. `type` is the kind; `state` (select index or tri-state), `checked`, `text` and `sort`
/// carry the state; `values` are a select's or sort's options; `filters` are a group's children.
fn filter_v(f: &FilterNode) -> Value {
    let name = &f.name;
    match &f.value {
        FilterValue::Header => json!({"type":"header","name":name}),
        FilterValue::Separator => json!({"type":"separator","name":name}),
        FilterValue::Text(text) => json!({"type":"text","name":name,"text":text}),
        FilterValue::CheckBox(on) => json!({"type":"checkbox","name":name,"checked":on}),
        FilterValue::TriState(state) => json!({"type":"tristate","name":name,"state":state}),
        FilterValue::Select { values, index } => json!({"type":"select","name":name,"values":values,"state":index}),
        FilterValue::Sort { values, selection } => json!({"type":"sort","name":name,"values":values,
            "sort":selection.map(|(index, ascending)| json!({"index":index,"ascending":ascending}))}),
        FilterValue::Group(children) => json!({"type":"group","name":name,"filters":children.iter().map(filter_v).collect::<Vec<_>>()}),
        FilterValue::Other => json!({"type":"other","name":name}),
    }
}

/// The reverse of `filter_v`. Only kinds and states are read back; options come from the source's own list.
fn filter_from(v: &Value) -> FilterNode {
    let int = |k: &str| v[k].as_i64().unwrap_or(0) as i32;
    let value = match v["type"].as_str().unwrap_or("") {
        "header" => FilterValue::Header,
        "separator" => FilterValue::Separator,
        "text" => FilterValue::Text(v["text"].as_str().unwrap_or("").to_string()),
        "checkbox" => FilterValue::CheckBox(v["checked"].as_bool().unwrap_or(false)),
        "tristate" => FilterValue::TriState(int("state")),
        "select" => FilterValue::Select { values: vec![], index: int("state") },
        "sort" => FilterValue::Sort {
            values: vec![],
            selection: v["sort"].as_object().map(|s| {
                (s.get("index").and_then(Value::as_i64).unwrap_or(0) as i32, s.get("ascending").and_then(Value::as_bool).unwrap_or(false))
            }),
        },
        "group" => FilterValue::Group(v["filters"].as_array().map(|a| a.iter().map(filter_from).collect()).unwrap_or_default()),
        _ => FilterValue::Other,
    };
    FilterNode { name: v["name"].as_str().unwrap_or("").to_string(), value }
}

/// The source's own filters, read from a fresh `getFilterList()`: an array of `filter_v` objects.
#[no_mangle]
pub unsafe extern "C" fn dex_filters_json(e: *mut DexEngine, s: i32) -> *mut c_char {
    let e = &mut *e;
    guard(|| {
        let s = src(e, s)?;
        let tree = e.ext.filter_tree(&s).map_err(|x| e.ext.describe_error(&x))?;
        Ok(Value::Array(tree.iter().map(filter_v).collect()))
    })
}

/// `filters_json` is NULL for the source's default filters, or an array as `dex_filters_json` gives it with the states
/// changed; each state is written onto the source's own filter at the same place.
#[no_mangle]
pub unsafe extern "C" fn dex_search_json(e: *mut DexEngine, s: i32, page: i32, query: *const c_char, filters_json: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let q = cstr(query);
    let states: Option<Vec<FilterNode>> = (!filters_json.is_null()).then(|| {
        serde_json::from_str::<Vec<Value>>(&cstr(filters_json)).unwrap_or_default().iter().map(filter_from).collect()
    });
    guard(|| {
        let s = src(e, s)?;
        let p = e.ext.search_coro_filtered(&s, page, &q, states.as_deref()).map_err(|x| e.ext.describe_error(&x))?;
        Ok(json!({"has_next":p.has_next,"mangas":p.mangas.iter().map(manga_v).collect::<Vec<_>>()}))
    })
}

/// Fetches one page image through the extension's own client (imageRequest headers, interceptors)
/// and the host HTTP callback. Returns {"body_b64": ...}.
#[no_mangle]
pub unsafe extern "C" fn dex_image_json(e: *mut DexEngine, s: i32, page_url: *const c_char, image_url: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let (pu, iu) = (cstr(page_url), cstr(image_url));
    guard(|| {
        let s = src(e, s)?;
        let b = e.ext.image_data_page(&s, &pu, &iu).map_err(|x| e.ext.describe_error(&x))?;
        Ok(json!({"body_b64": base64::engine::general_purpose::STANDARD.encode(b)}))
    })
}

/// The three ways to read a series; the real one wraps the engine, the test one is a guard fixture.
trait Loader {
    fn update(&mut self, m: &Manga, known: &[Chapter]) -> Result<(Manga, Vec<Chapter>), String>;
    fn details(&mut self, m: &Manga) -> Result<Manga, String>;
    fn chapters(&mut self, m: &Manga) -> Result<Vec<Chapter>, String>;
}

struct Engine<'a>(&'a mut Keiyoushi, Source);

impl Loader for Engine<'_> {
    fn update(&mut self, m: &Manga, known: &[Chapter]) -> Result<(Manga, Vec<Chapter>), String> {
        self.0.manga_update(&self.1, m, known).map_err(|x| self.0.describe_error(&x))
    }
    fn details(&mut self, m: &Manga) -> Result<Manga, String> {
        self.0.manga_details(&self.1, m).map_err(|x| self.0.describe_error(&x))
    }
    fn chapters(&mut self, m: &Manga) -> Result<Vec<Chapter>, String> {
        self.0.chapters(&self.1, m).map_err(|x| self.0.describe_error(&x))
    }
}

/// The path is picked from what the source declares, never by trying one and falling back: a failed
/// getMangaUpdate would leave the source's own guard set and the fallback's error would hide the real one.
fn load(l: &mut impl Loader, update_style: bool, m: &Manga, known: &[Chapter]) -> Result<(Manga, Vec<Chapter>), String> {
    if update_style { l.update(m, known) } else { Ok((l.details(m)?, l.chapters(m)?)) }
}

fn chapter_v(c: &Chapter) -> Value {
    json!({"name":c.name,"url":c.url,"date_upload":c.date_upload,"scanlator":c.scanlator,"memo":memo_v(&c.memo)})
}

fn chapter_from(c: &Value) -> Chapter {
    Chapter {
        name: c["name"].as_str().unwrap_or("").into(), url: c["url"].as_str().unwrap_or("").into(),
        date_upload: c["date_upload"].as_i64().unwrap_or(0), scanlator: c["scanlator"].as_str().unwrap_or("").into(),
        memo: memo_from(&c["memo"]),
    }
}

/// A series' details and chapters in one call. `known` is the chapters saved so far (JSON array).
/// Returns {"manga": ..., "chapters": [...]}.
#[no_mangle]
pub unsafe extern "C" fn dex_update_json(e: *mut DexEngine, s: i32, manga: *const c_char, known: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let m = serde_json::from_str::<Value>(&cstr(manga)).unwrap_or_default();
    let known: Vec<Chapter> = serde_json::from_str::<Vec<Value>>(&cstr(known)).unwrap_or_default().iter().map(chapter_from).collect();
    guard(|| {
        let i = s;
        let s = src(e, s)?;
        let update_style = e.update.get(i as usize).copied().unwrap_or(false);
        let (d, c) = load(&mut Engine(&mut e.ext, s), update_style, &manga_from(&m), &known)?;
        Ok(json!({"manga": manga_v(&d), "chapters": c.iter().map(chapter_v).collect::<Vec<_>>()}))
    })
}

/// The series' page on the site, as the source builds it for "open in browser" (`getMangaUrl`).
/// Returns {"url": ...}.
#[no_mangle]
pub unsafe extern "C" fn dex_manga_url_json(e: *mut DexEngine, s: i32, manga: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let m = serde_json::from_str::<Value>(&cstr(manga)).unwrap_or_default();
    guard(|| {
        let s = src(e, s)?;
        let url = e.ext.manga_url(&s, &manga_from(&m)).map_err(|x| e.ext.describe_error(&x))?;
        Ok(json!({"url": url}))
    })
}

#[no_mangle]
pub unsafe extern "C" fn dex_pages_json(e: *mut DexEngine, s: i32, chapter: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let c = serde_json::from_str::<Value>(&cstr(chapter)).unwrap_or_default();
    guard(|| {
        let s = src(e, s)?;
        let ch = chapter_from(&c);
        let p = e.ext.pages_coro(&s, &ch).map_err(|x| e.ext.describe_error(&x))?;
        Ok(Value::Array(p.iter().map(|p| json!({"index":p.index,"name":p.name,"url":p.url,"image_url":p.image_url})).collect()))
    })
}

#[no_mangle]
pub unsafe extern "C" fn dex_free_string(s: *mut c_char) {
    if !s.is_null() { drop(CString::from_raw(s)) }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    /// Mirrors a source's getMangaUpdate guard: a second call while one is running is an error.
    #[derive(Default)]
    struct Guarded { running: Cell<bool>, update_calls: u32, classic_calls: u32, overlapped: bool }

    impl Loader for Guarded {
        fn update(&mut self, m: &Manga, _: &[Chapter]) -> Result<(Manga, Vec<Chapter>), String> {
            if self.running.replace(true) { self.overlapped = true; return Err("getMangaUpdate must not be called concurrently".into()) }
            self.update_calls += 1;
            self.running.set(false);
            Ok((m.clone(), vec![]))
        }
        fn details(&mut self, _: &Manga) -> Result<Manga, String> { self.classic_calls += 1; Err("mangaDetailsParse missing".into()) }
        fn chapters(&mut self, _: &Manga) -> Result<Vec<Chapter>, String> { self.classic_calls += 1; Ok(vec![]) }
    }

    #[test]
    fn filter_json_round_trips_every_kind() {
        let tree = vec![
            FilterNode { name: "Note".into(), value: FilterValue::Header },
            FilterNode { name: String::new(), value: FilterValue::Separator },
            FilterNode { name: "Min Chapters".into(), value: FilterValue::Text("10".into()) },
            FilterNode { name: "Status".into(), value: FilterValue::Select { values: vec![], index: 2 } },
            FilterNode { name: "Sort By".into(), value: FilterValue::Sort { values: vec![], selection: Some((3, true)) } },
            FilterNode { name: "Order".into(), value: FilterValue::Sort { values: vec![], selection: None } },
            FilterNode {
                name: "Genres".into(),
                value: FilterValue::Group(vec![
                    FilterNode { name: "Action".into(), value: FilterValue::CheckBox(true) },
                    FilterNode { name: "Gore".into(), value: FilterValue::TriState(2) },
                ]),
            },
            FilterNode { name: "Odd".into(), value: FilterValue::Other },
        ];
        let json = Value::Array(tree.iter().map(filter_v).collect());
        let back: Vec<FilterNode> = json.as_array().unwrap().iter().map(filter_from).collect();
        assert_eq!(back, tree);
        assert_eq!(json[4]["sort"], json!({"index":3,"ascending":true}));
        assert_eq!(json[5]["sort"], Value::Null);
    }

    #[test]
    fn update_style_source_is_called_once_and_never_overlaps() {
        let mut g = Guarded::default();
        load(&mut g, true, &Manga::default(), &[]).unwrap();
        assert_eq!((g.update_calls, g.classic_calls, g.overlapped), (1, 0, false));
    }

    #[test]
    fn running_guard_error_is_reported_as_is() {
        let mut g = Guarded::default();
        g.running.set(true);
        let err = load(&mut g, true, &Manga::default(), &[]).unwrap_err();
        assert!(err.contains("concurrently") && g.classic_calls == 0, "{err}");
    }

    #[test]
    fn classic_source_never_touches_get_manga_update() {
        let mut g = Guarded::default();
        assert!(load(&mut g, false, &Manga::default(), &[]).unwrap_err().contains("mangaDetailsParse"));
        assert_eq!(g.update_calls, 0);
    }
}
