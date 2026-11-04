//! Replays a MangaBox-theme (Mangakakalot, Keiyoushi 1.6.26) chapter page through dexvm:
//! `getPageList`. The theme builds its page list with `Sequence.mapIndexed { i, url -> … }`,
//! and the VM's `SequencesKt.mapIndexed` shim used to call the lambda as
//! `invoke(ILjava/lang/Object;)`. R8 keeps only the erased `invoke(Object, Object)` on
//! extension lambdas, so tapping a chapter on the series screen failed with
//! "resolution error: no method invoke (ILjava/lang/Object;)Ljava/lang/Object; found".
//! The page's image arrays are also read through `script:containsData(cdns =)`, a jsoup
//! pseudo-class dom_query rejected, so the select silently matched nothing and the page
//! list came back empty.
//!
//! The site sits behind Cloudflare, so the chapter page is a hand-written stand-in that
//! carries only the `cdns` / `backupImage` / `chapterImages` arrays the theme parses.
use std::rc::Rc;

use dexvm::keiyoushi::{Chapter, HttpData, HttpResp, Keiyoushi};

const DIR: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/fixtures/mangakakalot");
const CHAPTER_URL: &str = "https://www.kakamanga.com/manga/kimetsu-no-yaiba/chapter-1";

fn fixture(name: &str) -> Vec<u8> {
    let z = std::fs::read(format!("{DIR}/{name}.z")).unwrap();
    miniz_oxide::inflate::decompress_to_vec_zlib(&z).unwrap()
}

fn replay(req: &HttpData) -> HttpResp {
    let body = if req.url == CHAPTER_URL {
        fixture("chapter.html")
    } else {
        panic!("unexpected request {} {}", req.method, req.url)
    };
    HttpResp { code: 200, message: "OK".into(), headers: Vec::new(), body: Some(body), url: None }
}

#[test]
fn chapter_page_list() {
    let mut ext = Keiyoushi::open(&format!("{DIR}/tachiyomi-en.mangakakalot-v1.6.26.apk")).unwrap();
    ext.set_http_rc(Rc::new(replay));
    let src = ext.sources().unwrap().remove(0);
    assert_eq!(ext.source_name(&src).unwrap(), "Mangakakalot");

    let chapter = Chapter { name: "Chapter 1".into(), url: CHAPTER_URL.into(), ..Default::default() };
    let pages = match ext.pages_coro(&src, &chapter) {
        Ok(p) => p,
        Err(e) => panic!("getPageList: {}", ext.describe_error(&e)),
    };
    let urls: Vec<(i32, &str)> = pages.iter().map(|p| (p.index, p.image_url.as_str())).collect();
    assert_eq!(
        urls,
        [
            (0, "https://img.example.test/kimetsu/chapter-1/1.webp"),
            (1, "https://img.example.test/kimetsu/chapter-1/2.webp"),
            (2, "https://img.example.test/kimetsu/chapter-1/3.webp"),
        ]
    );
    assert!(pages.iter().all(|p| p.url == CHAPTER_URL), "{pages:?}");
}
