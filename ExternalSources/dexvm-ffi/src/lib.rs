//! Minimal C API over dexvm's Keiyoushi bridge. Spike code, JSON in/out.
use base64::Engine as _;
use dexvm::permission::{FilesystemPermission, Permission, ProcessPermission};
use dexvm::vm::object::JsonVal;
use dexvm::keiyoushi::{Chapter, HttpData, HttpResp, Keiyoushi, Manga, Source};
use serde_json::{json, Value};
use std::ffi::{c_char, c_void, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};

extern "C" {
    fn free(p: *mut c_void);
}

pub struct DexEngine {
    ext: Keiyoushi,
    sources: Vec<Source>,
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
        let ctx = ext.ctx();
        ctx.revoke(&Permission::Filesystem(FilesystemPermission::Any));
        ctx.revoke(&Permission::Process(ProcessPermission::Any));
        ctx.revoke(&Permission::Env);
        Ok::<_, String>(ext)
    }));
    match r {
        Ok(Ok(ext)) => Box::into_raw(Box::new(DexEngine { ext, sources: vec![] })),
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
        let fail = |m: &str| HttpResp { code: 0, message: m.into(), headers: vec![], body: None };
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
        }
    });
}

#[no_mangle]
pub unsafe extern "C" fn dex_sources_json(e: *mut DexEngine) -> *mut c_char {
    let e = &mut *e;
    guard(|| {
        e.sources = e.ext.sources().map_err(|x| e.ext.describe_error(&x))?;
        let mut v = vec![];
        for (i, s) in e.sources.clone().iter().enumerate() {
            let name = e.ext.source_name(s).unwrap_or_default();
            let lang = e.ext.source_lang(s).unwrap_or_default();
            let base = e.ext.source_base_url(s).unwrap_or_default();
            v.push(json!({"index":i,"name":name,"lang":lang,"base_url":base}));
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
pub unsafe extern "C" fn dex_search_json(e: *mut DexEngine, s: i32, page: i32, query: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let q = cstr(query);
    guard(|| {
        let s = src(e, s)?;
        let p = e.ext.search_coro(&s, page, &q, &[]).map_err(|x| e.ext.describe_error(&x))?;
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

#[no_mangle]
pub unsafe extern "C" fn dex_details_json(e: *mut DexEngine, s: i32, manga: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let m = serde_json::from_str::<Value>(&cstr(manga)).unwrap_or_default();
    guard(|| {
        let s = src(e, s)?;
        let mg = manga_from(&m);
        // 1.6+ extensions: getMangaUpdate; pre-1.6: classic request/parse.
        let d = match e.ext.manga_update_details(&s, &mg) {
            Ok(d) => d,
            Err(first) => e.ext.manga_details(&s, &mg).map_err(|x| {
                format!("{} (getMangaUpdate: {})", e.ext.describe_error(&x), e.ext.describe_error(&first))
            })?,
        };
        Ok(manga_v(&d))
    })
}

#[no_mangle]
pub unsafe extern "C" fn dex_chapters_json(e: *mut DexEngine, s: i32, manga: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let m = serde_json::from_str::<Value>(&cstr(manga)).unwrap_or_default();
    guard(|| {
        let s = src(e, s)?;
        let mg = manga_from(&m);
        let c = match e.ext.manga_update_chapters(&s, &mg) {
            Ok(c) => c,
            Err(first) => e.ext.chapters(&s, &mg).map_err(|x| {
                format!("{} (getMangaUpdate: {})", e.ext.describe_error(&x), e.ext.describe_error(&first))
            })?,
        };
        Ok(Value::Array(c.iter().map(|c| json!({"name":c.name,"url":c.url,"date_upload":c.date_upload,"scanlator":c.scanlator,"memo":memo_v(&c.memo)})).collect()))
    })
}

#[no_mangle]
pub unsafe extern "C" fn dex_pages_json(e: *mut DexEngine, s: i32, chapter: *const c_char) -> *mut c_char {
    let e = &mut *e;
    let c = serde_json::from_str::<Value>(&cstr(chapter)).unwrap_or_default();
    guard(|| {
        let s = src(e, s)?;
        let ch = Chapter {
            name: c["name"].as_str().unwrap_or("").into(), url: c["url"].as_str().unwrap_or("").into(),
            date_upload: c["date_upload"].as_i64().unwrap_or(0), scanlator: c["scanlator"].as_str().unwrap_or("").into(),
            memo: memo_from(&c["memo"]),
        };
        let p = e.ext.pages_coro(&s, &ch).map_err(|x| e.ext.describe_error(&x))?;
        Ok(Value::Array(p.iter().map(|p| json!({"index":p.index,"name":p.name,"url":p.url,"image_url":p.image_url})).collect()))
    })
}

#[no_mangle]
pub unsafe extern "C" fn dex_free_string(s: *mut c_char) {
    if !s.is_null() { drop(CString::from_raw(s)) }
}
