"use strict";
// A plugin in the shape the lnreader-plugins build emits, touching every library and bridge path the runtime offers.
var cheerio = require("cheerio");
var fetch_1 = require("@libs/fetch");
var storage_1 = require("@libs/storage");
var novelStatus_1 = require("@libs/novelStatus");
var filterInputs_1 = require("@libs/filterInputs");
var dayjs_1 = require("dayjs");
var Plugin = /** @class */ (function () {
  function Plugin() {
    this.id = "testsource";
    this.name = "Test Source";
    this.site = "https://novels.test/";
    this.version = "1.2.3";
    this.icon = "src/en/test/icon.png";
    this.imageRequestInit = { headers: { Referer: "https://novels.test/" } };
    this.filters = {
      order: { label: "Order", type: filterInputs_1.FilterTypes.Picker, value: "views", options: [{ label: "Views", value: "views" }] },
      genres: { label: "Genres", type: filterInputs_1.FilterTypes.CheckboxGroup, value: ["action"], options: [] },
    };
  }
  Plugin.prototype.popularNovels = async function (page, options) {
    var order = options.filters.order.value;
    var url = this.site + "list?page=" + page + "&order=" + order + (options.showLatestNovels ? "&latest=1" : "");
    var res = await (0, fetch_1.fetchApi)(url);
    var $ = (0, cheerio.load)(await res.text());
    return $(".novel").map(function (_, el) {
      return { name: $(el).find("a").text().trim(), path: $(el).find("a").attr("href"), cover: $(el).find("img").attr("src") };
    }).get();
  };
  Plugin.prototype.searchNovels = async function (term, page) {
    var form = new FormData();
    form.append("q", term);
    form.append("page", String(page));
    var res = await (0, fetch_1.fetchApi)(this.site + "search", { method: "POST", body: form, referrer: this.site });
    var json = await res.json();
    return json.results;
  };
  Plugin.prototype.parseNovel = async function (path) {
    var body = new URLSearchParams({ path: path });
    var res = await (0, fetch_1.fetchApi)(this.site + "novel", { method: "POST", body: body, headers: { "X-Test": "1" } });
    var $ = (0, cheerio.load)(await res.text());
    storage_1.storage.set("lastNovel", path);
    return {
      path: path,
      name: $("h1").text(),
      cover: $("img.cover").attr("src"),
      author: $(".author").text(),
      summary: $(".summary").text(),
      genres: "Action, Drama",
      status: novelStatus_1.NovelStatus.Ongoing,
      chapters: $(".chapter").map(function (i, el) {
        return {
          name: $(el).text(),
          path: $(el).attr("href"),
          chapterNumber: $(el).attr("data-n"),
          releaseTime: (0, dayjs_1.default ? dayjs_1.default : dayjs_1)("2024-01-0" + (i + 1)).format("YYYY-MM-DD"),
        };
      }).get(),
    };
  };
  Plugin.prototype.parseChapter = async function (path) {
    if (path === "stored") return String(storage_1.storage.get("lastNovel")) + "|" + String(storage_1.storage.get("old"));
    var text = await (0, fetch_1.fetchText)(this.site + path, undefined, "windows-1252");
    return "<p>" + text + "</p>";
  };
  return Plugin;
}());
exports.default = new Plugin();
