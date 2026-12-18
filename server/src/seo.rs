//! Crawlable stop pages and the sitemap. Every stop gets its own title, description,
//! canonical URL, structured data and a pre-rendered heading; the app takes over in the browser.

use crate::{S, gtfs::Kind, route_label};
use axum::{
    extract::{Path, State},
    http::{StatusCode, header},
    response::{Html, IntoResponse, Response},
};
use serde_json::json;

const SITE: &str = "https://raincitytransit.com";

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

/// Replace what sits between `<!--tag-->` and `<!--/tag-->`.
fn splice(html: &str, tag: &str, with: &str) -> String {
    let (open, close) = (format!("<!--{tag}-->"), format!("<!--/{tag}-->"));
    match (html.find(&open), html.find(&close)) {
        (Some(i), Some(j)) if i < j => format!("{}{}{}", &html[..i + open.len()], with, &html[j..]),
        _ => html.to_string(),
    }
}

/// "Westbound W 10 Ave @ Blanca St" → "W 10 Ave @ Blanca St"
fn clean(name: &str) -> &str {
    ["Northbound ", "Southbound ", "Eastbound ", "Westbound "]
        .iter()
        .find_map(|p| name.strip_prefix(p))
        .unwrap_or(name)
}

/// "14, 9 and N17"
fn list(items: &[String]) -> String {
    match items {
        [] => String::new(),
        [one] => one.clone(),
        [rest @ .., last] => format!("{} and {last}", rest.join(", ")),
    }
}

pub fn url_safe(id: &str) -> bool {
    !id.is_empty() && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

pub async fn stop_page(State(app): S, Path(id): Path<String>) -> Response {
    let f = app.feed.read().unwrap().clone();
    let Some(&p) = f.stop_ix.get(&id) else {
        return (StatusCode::NOT_FOUND, Html(app.index.clone())).into_response();
    };
    let p = f.stops[p as usize].parent.unwrap_or(p);
    let s = &f.stops[p as usize];
    let name = clean(&s.name);
    let routes: Vec<String> = s.routes.iter().map(|&r| route_label(&f, r)).collect();
    let (what, served) = match f.kind(p) {
        Kind::Bus => ("bus", format!("route{} {}", if routes.len() > 1 { "s" } else { "" }, list(&routes))),
        Kind::Rail => ("SkyTrain", format!("the {}", list(&routes))),
        Kind::Ferry => ("SeaBus", list(&routes)),
        Kind::Commuter => ("train", list(&routes)),
    };
    let code = if s.code.is_empty() { String::new() } else { format!(" (stop {})", s.code) };
    let title = format!("{name}{code}: next {what} times | Raincity Transit");
    let desc = format!(
        "When the next {what} leaves {name}{code} in Metro Vancouver, for {served}, counted down in minutes with live bus times."
    );
    let url = format!("{SITE}/s/{}", if url_safe(&s.id) { s.id.as_str() } else { id.as_str() });
    let schema = json!({
        "@context": "https://schema.org",
        "@type": if f.kind(p) == Kind::Bus { "BusStop" } else { "TrainStation" },
        "name": name, "url": url,
        "geo": {"@type": "GeoCoordinates", "latitude": s.lat, "longitude": s.lon},
        "address": {"@type": "PostalAddress", "addressRegion": "BC", "addressCountry": "CA"},
    });
    let (t, d, u) = (esc(&title), esc(&desc), esc(&url));
    let seo = format!(
        "\n<title>{t}</title>\n<meta name=\"description\" content=\"{d}\">\n<link rel=\"canonical\" href=\"{u}\">\n\
         <meta property=\"og:type\" content=\"website\">\n<meta property=\"og:title\" content=\"{t}\">\n\
         <meta property=\"og:description\" content=\"{d}\">\n<meta property=\"og:url\" content=\"{u}\">\n\
         <meta name=\"twitter:title\" content=\"{t}\">\n<meta name=\"twitter:description\" content=\"{d}\">\n\
         <script type=\"application/ld+json\">{}</script>\n",
        schema.to_string().replace("</", "<\\/")
    );
    let sub = if s.code.is_empty() { esc(&routes.join(", ")) } else { format!("Stop {} · {}", esc(&s.code), esc(&routes.join(", "))) };
    let view = format!("<div class=\"stophead\"><h1>{}</h1><p>{sub}</p></div>", esc(name));
    let html = splice(&splice(&app.index, "seo", &seo), "view", &view);
    Html(html).into_response()
}

pub async fn sitemap(State(app): S) -> Response {
    let f = app.feed.read().unwrap().clone();
    let mut xml = String::with_capacity(f.stops.len() * 64);
    xml.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n");
    xml.push_str(&format!("<url><loc>{SITE}/</loc><changefreq>daily</changefreq><priority>1.0</priority></url>\n"));
    xml.push_str(&format!("<url><loc>{SITE}/privacy</loc><changefreq>yearly</changefreq></url>\n"));
    for s in f.stops.iter().filter(|s| s.place && url_safe(&s.id)) {
        xml.push_str(&format!("<url><loc>{SITE}/s/{}</loc><changefreq>weekly</changefreq></url>\n", s.id));
    }
    xml.push_str("</urlset>\n");
    ([(header::CONTENT_TYPE, "application/xml"), (header::CACHE_CONTROL, "public, max-age=86400")], xml).into_response()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn helpers() {
        assert_eq!(splice("a<!--x-->old<!--/x-->b", "x", "new"), "a<!--x-->new<!--/x-->b");
        assert_eq!(splice("no markers", "x", "new"), "no markers");
        assert_eq!(list(&["14".into(), "9".into(), "N17".into()]), "14, 9 and N17");
        assert_eq!(clean("Westbound W 10 Ave @ Blanca St"), "W 10 Ave @ Blanca St");
        assert_eq!(esc("<a & \"b\">"), "&lt;a &amp; &quot;b&quot;&gt;");
        assert!(url_safe("12034") && !url_safe("a/b"));
    }
}
