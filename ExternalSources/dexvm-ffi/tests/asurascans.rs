//! Replays a captured Asura Scans (Keiyoushi 1.6.70) session through dexvm:
//! popular → getMangaUpdate → getChapterListUpdate. The series page divides
//! the bookmark count by a `const-wide` double literal and joins alternative
//! titles with `joinTo`; both used to fail inside the VM, so the app showed
//! "bad binop operands" instead of the series.
use std::rc::Rc;

use dexvm::keiyoushi::{HttpData, HttpResp, Keiyoushi};

const DIR: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/fixtures/asurascans");

fn fixture(name: &str) -> Vec<u8> {
    let z = std::fs::read(format!("{DIR}/{name}.z")).unwrap();
    miniz_oxide::inflate::decompress_to_vec_zlib(&z).unwrap()
}

fn replay(req: &HttpData) -> HttpResp {
    let body = if req.url.starts_with("https://api.asurascans.com/api/series?") {
        fixture("popular.json")
    } else if req.url == "https://asurascans.com/comics/overgeared-3ebcc5a9" {
        fixture("series.html")
    } else {
        panic!("unexpected request {} {}", req.method, req.url)
    };
    HttpResp { code: 200, message: "OK".into(), headers: Vec::new(), body: Some(body), url: None }
}

#[test]
fn series_page_details_and_chapters() {
    let mut ext = Keiyoushi::open(&format!("{DIR}/tachiyomi-en.asurascans-v1.6.70.apk")).unwrap();
    ext.set_http_rc(Rc::new(replay));
    let src = ext.sources().unwrap().remove(0);
    let manga = ext.popular_coro(&src, 1).unwrap().mangas.remove(0);
    assert_eq!(manga.title, "Overgeared");

    let details = match ext.manga_update_details(&src, &manga) {
        Ok(d) => d,
        Err(e) => panic!("getMangaUpdate: {}", ext.describe_error(&e)),
    };
    assert_eq!(details.author, "LEE Dong Wook/ PARK Saenal");
    assert!(details.description.contains("Bookmarks: "), "{}", details.description);
    assert!(details.description.contains("Alternative Titles:\n"), "{}", details.description);

    let chapters = match ext.manga_update_chapters(&src, &manga) {
        Ok(c) => c,
        Err(e) => panic!("getChapterListUpdate: {}", ext.describe_error(&e)),
    };
    assert!(chapters.len() > 300, "{} chapters", chapters.len());
}

/// Asura keeps `/series/<slug>` as the series' address and serves the page at `/comics/<slug>-<id>`, built by
/// `getMangaUrl` from the memo. "Open in browser" must use that, not the base URL plus the address (a 404).
#[test]
fn manga_url_is_the_comics_page_not_the_stored_address() {
    let mut ext = Keiyoushi::open(&format!("{DIR}/tachiyomi-en.asurascans-v1.6.70.apk")).unwrap();
    ext.set_http_rc(Rc::new(replay));
    let src = ext.sources().unwrap().remove(0);
    let manga = ext.popular_coro(&src, 1).unwrap().mangas.remove(0);
    assert!(manga.url.starts_with("/series/"), "{}", manga.url);

    let url = match ext.manga_url(&src, &manga) {
        Ok(u) => u,
        Err(e) => panic!("getMangaUrl: {}", ext.describe_error(&e)),
    };
    assert_eq!(url, "https://asurascans.com/comics/overgeared-3ebcc5a9");

    // A series saved before the source kept a memo: the slug comes from the address.
    let mut bare = manga.clone();
    bare.memo = None;
    let url = ext.manga_url(&src, &bare).unwrap_or_else(|e| panic!("getMangaUrl: {}", ext.describe_error(&e)));
    assert!(url.starts_with("https://asurascans.com/comics/overgeared"), "{url}");
}

/// mihon's `UserAgentInterceptor`: with a default agent set, a request the source sent without one gets it before the
/// source's interceptors run, so its browser headers go out. Cloudflare challenges Asura's series page without them
/// (an `Accept: */*` page request), even after the check was passed in the browser.
#[test]
fn default_agent_brings_the_browser_headers_on_the_series_page() {
    use std::cell::RefCell;
    const UA: &str = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1";
    let seen: Rc<RefCell<Vec<(String, Vec<(String, String)>)>>> = Rc::default();
    // 1.6.72 is the first release on keiyoushi's browser headers.
    let mut ext = Keiyoushi::open(&format!("{DIR}/tachiyomi-en.asurascans-v1.6.72.apk")).unwrap();
    let log = seen.clone();
    ext.set_http_rc(Rc::new(move |req: &HttpData| {
        log.borrow_mut().push((req.url.clone(), req.headers.clone()));
        let body = if req.url.contains("/api/series?") { fixture("popular.json") } else { fixture("series.html") };
        HttpResp { code: 200, message: "OK".into(), headers: Vec::new(), body: Some(body), url: None }
    }));
    ext.set_host_headers(|_| (Some(UA.to_string()), None));
    let src = ext.sources().unwrap().remove(0);
    let manga = ext.popular_coro(&src, 1).unwrap().mangas.remove(0);
    ext.manga_update_details(&src, &manga).unwrap_or_else(|e| panic!("getMangaUpdate: {}", ext.describe_error(&e)));

    let seen = seen.borrow();
    let (_, headers) = seen.iter().find(|(url, _)| url.contains("/comics/")).expect("series page request");
    let header = |name: &str| headers.iter().find(|(k, _)| k.eq_ignore_ascii_case(name)).map(|(_, v)| v.as_str());
    assert_eq!(header("User-Agent"), Some(UA));
    assert!(header("Accept").is_some_and(|a| a.starts_with("text/html")), "{headers:?}");
    assert_eq!(header("Sec-Fetch-Mode"), Some("navigate"), "{headers:?}");
}
