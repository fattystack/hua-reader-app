//! Asura Scans' own filters through the C API the app calls: the list the source builds (its genres and creators
//! come from two requests made inside getFilterList, in a coroutine), and a search with states put back on it.
//! Extensions find their filters by class (`filterIsInstance<UriFilter>()`), so the request URL only carries the
//! choices when the source's own filter objects are passed back.
use base64::Engine as _;
use dexvm_ffi::{dex_close, dex_filters_json, dex_free_string, dex_open, dex_search_json, dex_set_http, dex_sources_json};
use serde_json::{json, Value};
use std::ffi::{CStr, CString};
use std::sync::Mutex;

const DIR: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/fixtures/asurascans");
static REQUESTS: Mutex<Vec<String>> = Mutex::new(Vec::new());

/// The browse page's genre island, cut down to two genres (Astro wraps each value as [0, v] and each array as [1, [...]]).
const BROWSE: &str = r#"<html><body><astro-island uid="g" component-url="/_astro/BrowseFilters.js" props="{&quot;availableGenres&quot;:[1,[[0,{&quot;name&quot;:[0,&quot;Action&quot;],&quot;slug&quot;:[0,&quot;action&quot;]}],[0,{&quot;name&quot;:[0,&quot;Romance&quot;],&quot;slug&quot;:[0,&quot;romance&quot;]}]]]}" ssr></astro-island></body></html>"#;
const CREATORS: &str = r#"{"data":{"artists":["Artist One"],"authors":["Author One"]}}"#;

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

fn fixture(name: &str) -> Vec<u8> {
    let z = std::fs::read(format!("{DIR}/{name}.z")).unwrap();
    miniz_oxide::inflate::decompress_to_vec_zlib(&z).unwrap()
}

extern "C" fn replay(_user: *mut std::ffi::c_void, req_json: *const i8) -> *mut i8 {
    let v: Value = serde_json::from_str(&cstr(req_json)).unwrap_or(Value::Null);
    let url = v["url"].as_str().unwrap_or("").to_string();
    REQUESTS.lock().unwrap().push(url.clone());
    let (code, body) = if url.starts_with("https://api.asurascans.com/api/series?") {
        (200, fixture("popular.json"))
    } else if url == "https://asurascans.com/browse" {
        (200, BROWSE.as_bytes().to_vec())
    } else if url == "https://api.asurascans.com/api/creators" {
        (200, CREATORS.as_bytes().to_vec())
    } else {
        (404, Vec::new())
    };
    let resp = json!({"code": code, "message": "OK", "headers": [], "body_b64": base64::engine::general_purpose::STANDARD.encode(body)});
    CString::new(resp.to_string()).unwrap().into_raw()
}

fn names(list: &Value) -> Vec<String> {
    list.as_array().unwrap().iter().map(|f| format!("{}:{}", f["type"].as_str().unwrap(), f["name"].as_str().unwrap())).collect()
}

fn search_url(e: *mut dexvm_ffi::DexEngine, filters: Option<&Value>) -> String {
    REQUESTS.lock().unwrap().clear();
    let q = CString::new("").unwrap();
    let f = filters.map(|f| CString::new(f.to_string()).unwrap());
    let page = take(unsafe { dex_search_json(e, 0, 1, q.as_ptr(), f.as_ref().map_or(std::ptr::null(), |f| f.as_ptr())) });
    assert!(page.get("error").is_none(), "{page}");
    assert!(!page["mangas"].as_array().unwrap().is_empty(), "{page}");
    let requests = REQUESTS.lock().unwrap();
    requests.iter().find(|u| u.contains("/api/series?")).cloned().unwrap_or_else(|| panic!("no search request in {requests:?}"))
}

#[test]
fn asura_filters_load_and_reach_the_search_request() {
    let path = CString::new(format!("{DIR}/tachiyomi-en.asurascans-v1.6.70.apk")).unwrap();
    std::thread::Builder::new()
        .stack_size(64 << 20)
        .spawn(move || unsafe {
            let mut err: *mut i8 = std::ptr::null_mut();
            let e = dex_open(path.as_ptr(), &mut err);
            assert!(!e.is_null(), "open: {}", cstr(err));
            dex_set_http(e, Some(replay), std::ptr::null_mut());
            let sources = take(dex_sources_json(e));
            assert_eq!(sources[0]["supports_latest"], true);

            // The first list is built before the source has its genres; building it starts the fetch, and the next
            // list (mihon's Reset) has them.
            let first = take(dex_filters_json(e, 0));
            assert_eq!(names(&first).last().map(String::as_str), Some("header:Tap 'Reset' to load filters"), "{first}");
            assert_eq!(*REQUESTS.lock().unwrap(), ["https://asurascans.com/browse", "https://api.asurascans.com/api/creators"]);
            let list = take(dex_filters_json(e, 0));
            assert_eq!(
                names(&list),
                ["sort:Sort By", "select:Status", "select:Type", "group:Genres", "select:Creators", "text:Min Chapters"],
                "{list}"
            );
            assert_eq!(list[0]["values"], json!(["Latest Update", "Popular", "Rating", "A-Z", "Newest"]));
            assert_eq!(list[0]["sort"], json!({"index": 0, "ascending": false}));
            assert_eq!(list[3]["filters"], json!([
                {"type": "checkbox", "name": "Action", "checked": false},
                {"type": "checkbox", "name": "Romance", "checked": false},
            ]));

            // No states: the source's defaults, as a plain search in mihon.
            let plain = search_url(e, None);
            assert!(plain.contains("sort=latest") && plain.contains("order=desc"), "{plain}");
            assert!(!plain.contains("status="), "{plain}");

            let mut chosen = list.clone();
            chosen[0]["sort"] = json!({"index": 2, "ascending": true});
            chosen[1]["state"] = json!(2);
            chosen[3]["filters"][1]["checked"] = json!(true);
            chosen[5]["text"] = json!("20");
            let url = search_url(e, Some(&chosen));
            for part in ["sort=rating", "order=asc", "status=completed", "genres=romance", "min_chapters=20"] {
                assert!(url.contains(part), "{part} missing from {url}");
            }

            // A state whose filter moved or was renamed is left at the source's default.
            let mut stale = list.clone();
            stale[1]["name"] = json!("Old status");
            stale[1]["state"] = json!(2);
            let url = search_url(e, Some(&stale));
            assert!(!url.contains("status="), "{url}");
            dex_close(e);
        })
        .unwrap()
        .join()
        .unwrap();
}
