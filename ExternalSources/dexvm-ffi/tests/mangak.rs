//! Replays a captured MangaK (MangaBuddy extension, Keiyoushi 1.6.35) session through
//! dexvm: search → getMangaUpdate → getPageList. The series and chapter pages are Next.js
//! and the extension parses them through Keiyoushi's `extractNextJs`, which streams the
//! `self.__next_f.push` chunks into a fresh `okio.Buffer()`. The VM had no `<init>` shim
//! for `okio.Buffer`, so the buffer carried no payload and the first `readUtf8` threw an
//! NPE before any manga details came back.
use std::rc::Rc;

use dexvm::keiyoushi::{HttpData, HttpResp, Keiyoushi};

const DIR: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/fixtures/mangak");

fn fixture(name: &str) -> Vec<u8> {
    let z = std::fs::read(format!("{DIR}/{name}.z")).unwrap();
    miniz_oxide::inflate::decompress_to_vec_zlib(&z).unwrap()
}

/// `extractNextJs` refuses responses whose Content-Type is not HTML, so the replay keeps it.
fn replay(req: &HttpData) -> HttpResp {
    let (body, mime) = if req.url.starts_with("https://api.mangak.io/titles/search?") {
        (fixture("search.json"), "application/json; charset=utf-8")
    } else if req.url == "https://mangak.io/kimetsu-no-yaiba-digital-colored" {
        (fixture("series.html"), "text/html; charset=utf-8")
    } else if req.url.starts_with("https://api.mangak.io/titles/LDgxKb2v/chapters?") {
        (fixture("chapters.json"), "application/json; charset=utf-8")
    } else if req.url == "https://mangak.io/kimetsu-no-yaiba-digital-colored/chapter-205" {
        (fixture("chapter.html"), "text/html; charset=utf-8")
    } else {
        panic!("unexpected request {} {}", req.method, req.url)
    };
    HttpResp {
        code: 200,
        message: "OK".into(),
        headers: vec![("content-type".into(), mime.into())],
        body: Some(body),
        url: None,
    }
}

#[test]
fn series_page_details_chapters_and_pages() {
    let mut ext = Keiyoushi::open(&format!("{DIR}/tachiyomi-en.mangabuddy-v1.6.35.apk")).unwrap();
    ext.set_http_rc(Rc::new(replay));
    let src = ext.sources().unwrap().remove(0);
    assert_eq!(ext.source_name(&src).unwrap(), "MangaK");

    let found = ext.search_coro(&src, 1, "Kimetsu", &[]).unwrap().mangas;
    let manga = found
        .into_iter()
        .find(|m| m.title.contains("Colored"))
        .expect("search returns the colored edition");

    let (details, chapters) = match ext.manga_update(&src, &manga, &[]) {
        Ok(r) => r,
        Err(e) => panic!("getMangaUpdate: {}", ext.describe_error(&e)),
    };
    assert_eq!(details.title, "Kimetsu No Yaiba - Digital Colored");
    assert!(details.description.starts_with("Tanjiro is the oldest son"), "{}", details.description);
    assert!(chapters.len() > 50, "{} chapters", chapters.len());
    assert_eq!(chapters[0].name, "Chapter 205");

    let pages = match ext.pages_coro(&src, &chapters[0]) {
        Ok(p) => p,
        Err(e) => panic!("getPageList: {}", ext.describe_error(&e)),
    };
    assert_eq!(pages.len(), 23, "{pages:?}");
    assert_eq!(pages[0].index, 0);
    assert!(pages[0].image_url.ends_with("/40001cf941d1.webp"), "{}", pages[0].image_url);
}
