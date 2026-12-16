import Foundation

/// Full port of the Android generic sniffer (`BROWSER_SNIFFER_JS` + `SCANNER_JS`),
/// rebridged from the `PanuraExtractor` JavascriptInterface to
/// `webkit.messageHandlers.panura`.
///
/// Injected into EVERY frame at document start — most sites play inside a
/// cross-origin embed iframe, and the hooks must be installed before page
/// scripts fire their requests.
///
/// Layers, in order of what actually catches modern sites:
///  1. XHR / fetch overrides — the manifest request itself (MSE sites expose
///     only a `blob:` in the DOM, so this is the only way to see the real URL).
///  2. `HTMLMediaElement.src` / `HTMLSourceElement.src` setters + `play()` —
///     programmatic assignment.
///  3. DOM + inline-script scanning, re-run by a MutationObserver for lazily
///     rendered players.
///  4. Subtitle capture, including scanning XHR/fetch response *bodies* — how
///     players that keep captions disabled advertise their track list.
///
/// Every hit carries the gating context (referer/origin/UA/cookie) so the
/// native player can replay the request.
enum ExtractionScript {
    static let source = #"""
    (function () {
      if (window.__panura_sniffer) return;
      window.__panura_sniffer = true;
      var reported = window.__panura_reported = window.__panura_reported || {};
      var subsReported = window.__panura_subs_reported = window.__panura_subs_reported || {};
      // URLs whose body proved them to be an HLS manifest.
      var confirmed = window.__panura_confirmed = window.__panura_confirmed || {};

      function post(payload) {
        try { window.webkit.messageHandlers.panura.postMessage(payload); } catch (e) {}
      }

      // Pages routinely write media URLs into the document as JSON, where every
      // slash is escaped — "videoUrl":"https:\/\/host\/…\/master.m3u8". Left
      // as they are, several scan patterns hardcode a literal "//" after the
      // scheme and match nothing at all, and the ones that do match hand back a
      // URL full of backslashes — which URL(), VLCKit, the cast server and the
      // proxy do not agree on. Normalise at the door so only one shape ever
      // leaves here. Harmless on network-observed URLs: a valid URL contains
      // none of these sequences.
      function unesc(s) {
        try {
          if (!s || (s.indexOf('\\') === -1 && s.indexOf('&amp;') === -1)) return s;
          return s.replace(/\\u002f/gi, '/').replace(/\\u0026/gi, '&')
                  .replace(/\\\//g, '/').replace(/&amp;/g, '&');
        } catch (e) { return s; }
      }
      window.__panuraUnescape = unesc;

      // Announce this frame so the app can push the rules in as
      // window.__panuraRules.
      post({ kind: 'ready' });
      function absolute(u) {
        try { return new URL(String(u), location.href).href; } catch (e) { return String(u); }
      }
      // Playlist URIs are relative to the playlist, not to the page.
      function resolveAgainst(u, base) {
        try { return new URL(String(u), base || location.href).href; } catch (e) { return absolute(u); }
      }

      // Segments are never playable on their own. Extension alone can't tell a
      // segment from a manifest when both are extensionless, so we also learn
      // them for certain by reading the playlists we see (see scanPlaylist).
      var knownSegments = window.__panura_segments = window.__panura_segments || {};
      function isSegmentUrl(abs) {
        try {
          if (knownSegments[abs]) return true;
          var l = abs.toLowerCase().split('?')[0];
          if (/\.(ts|m4s|aac|mp3|m4a|cmfv|cmfa)$/.test(l)) return true;
          // seg-3-v1-a1, segment_12, frag12, chunk-4 …
          return /[\/\-_](seg|segment|frag|fragment|chunk)[\-_]?\d/.test(l);
        } catch (e) { return false; }
      }

      // ── URL classification (ported from Android isVideoUrl) ────────────────
      function isVideoUrl(url) {
        if (!url || typeof url !== 'string') return false;
        if (url.indexOf('blob:') === 0 || url.indexOf('data:') === 0) return false;
        var lower = url.toLowerCase();
        var l = lower.split('?')[0];
        if (l.indexOf('127.0.0.1') !== -1) return false; // our own proxy
        if (lower.indexOf('bytestart=') !== -1 && lower.indexOf('byteend=') !== -1) return false;
        if (/\.(js|mjs|css|json|woff|woff2|ts|m4s|png|jpg|jpeg|svg|gif|ico|webp|xml)$/.test(l)) return false;
        // imgproxy/thumbor-style *derivatives* of a video: the real filename
        // sits mid-path and everything after it is transform directives —
        // .../original_48177725.mp4/plain/rs:fit:480:270/vts:360. The server
        // renders a poster strip from those, never the video, so they can only
        // ever reach the list as unplayable rows named "vts:360".
        var deriv = l.match(/\.(mp4|webm|mkv|m3u8|mpd)\//);
        if (deriv && l.slice(l.indexOf(deriv[0])).indexOf(':') !== -1) return false;
        if (/\.txt$/.test(l) && (l.indexOf('/v4/') !== -1 || l.indexOf('master') !== -1 ||
            l.indexOf('index') !== -1 || l.indexOf('playlist') !== -1 || l.indexOf('/hls') !== -1)) return true;
        if (/\.(m3u8|mp4|webm|mkv|mpd)$/.test(l)) return true;
        if (l.indexOf('/hls/') !== -1 || l.indexOf('/dash/') !== -1) return true;
        if (lower.indexOf('.m3u8') !== -1 || lower.indexOf('.mpd') !== -1 ||
            lower.indexOf('.mp4') !== -1) return true;
        // A site rule's stream pattern is authoritative — it may well point at a
        // URL none of the generic rules above would accept.
        if (ruleFor(url)) return true;
        return false;
      }

      // ── Manifest rules ─────────────────────────────────────────────────────
      // Every rule, pushed in as window.__panuraRules. A rule names no host: it
      // is a URL shape plus the handling that shape needs, so the page learns
      // nothing about anywhere else by reading them, and which rule applies is
      // decided per URL rather than per frame. Arrives after the sniffer starts,
      // so it is read on each call and never memoised.
      function rulesList() {
        var r = window.__panuraRules;
        return (r && r.length) ? r : [];
      }

      // The rule claiming THIS frame, or null — matched once, against the
      // frame's own URL, before any candidate exists.
      //
      // A `frame` shape does two jobs. It makes strict mode possible without
      // naming a host: the rule is known to apply at load, so non-matching
      // candidates can be held from the first one rather than emitted and
      // retracted afterwards. And it SCOPES the rule — see appliesHere.
      // Rules without one still work; they just gate later, on the first
      // `pattern` match, and they apply everywhere.
      var frameRuleCache;
      function frameRule() {
        if (frameRuleCache !== undefined) return frameRuleCache;
        var all = rulesList();
        if (!all.length) return undefined;          // rules not in yet; ask again
        frameRuleCache = null;
        for (var i = 0; i < all.length; i++) {
          var fr = all[i].frame;
          if (!fr || !fr.length) continue;
          for (var j = 0; j < fr.length; j++) {
            try {
              if (new RegExp(fr[j]).test(location.href)) { frameRuleCache = all[i]; break; }
            } catch (e) {}
          }
          if (frameRuleCache) break;
        }
        return frameRuleCache;
      }

      // Whether a rule is allowed to act in this frame at all.
      //
      // A rule that describes the frame it belongs to is confined to frames of
      // that shape. Without this a rule's `pattern` is matched against every
      // candidate on every site, so an unrelated page serving a URL of a
      // similar shape gets claimed — badged as a rule match, and handed that
      // rule's referer and headers. A confident wrong answer, which is worse
      // than none: the generic sniffer would have got it right.
      //
      // This is the scoping the hashed host list used to provide, by structure
      // rather than by name. A rule with no `frame` keeps the old behaviour and
      // applies everywhere — which is right for a shape specific enough to
      // identify itself, and is how the other four rules still work.
      function appliesHere(rule) {
        if (!rule.frame || !rule.frame.length) return true;
        return frameRule() === rule;
      }

      // The first rule claiming this URL, or null. pattern is a list of
      // DOMAINLESS regexes — any one matching claims it.
      function ruleFor(url) {
        var all = rulesList();
        for (var i = 0; i < all.length; i++) {
          var pats = all[i].pattern;
          if (!pats || !pats.length) continue;
          if (!appliesHere(all[i])) continue;
          for (var j = 0; j < pats.length; j++) {
            try { if (new RegExp(pats[j]).test(url)) return all[i]; } catch (e) {}
          }
        }
        return null;
      }

      // Referer exactly as the rule requires — the form matters: some CDNs are
      // validated against the origin root, not the full page URL.
      function refererFor(site) {
        var mode = (site && site.referer) || 'page';
        if (mode === 'none') return '';
        if (mode === 'origin') return location.origin + '/';
        return location.href;
      }

      // Two gates, and which one runs depends on whether the frame itself is
      // claimed (see frameRule).
      //
      // STRICT — the frame matched a `frame` shape, so the rule is known before
      // any candidate arrives. Non-matches are HELD and released after 8s if no
      // match ever comes, so a stale `pattern` can slow a site but never leave
      // it dead. Nothing is ever emitted that has to be taken back.
      //
      // CLAIM — no frame shape, so the rule can only be discovered by a URL
      // matching it. Candidates go out optimistically; the first `pattern` match
      // withdraws what went before and silences what comes after.
      //
      // Proven URLs are never retracted and never held: an #EXTM3U body is a
      // fact about that URL, and no rule match makes it untrue.
      var pending = [];
      var loose = [];
      var ruleClaimed = false;
      var FALLBACK_MS = 8000;

      function retractLoose() {
        for (var i = 0; i < loose.length; i++) {
          post({ kind: 'retract', url: loose[i] });
          dbg(loose[i], 'retracted: a rule claimed this frame', 'rule');
        }
        loose = [];
      }

      // Which hook found a URL, in the three buckets the badge draws: 'text'
      // (markup or an inline script body), 'network' (seen on the wire — the
      // XHR/fetch hooks and the src/media hooks that fire from them), 'rule'
      // (claimed by a site rule, or proven by an #EXTM3U body). Same three
      // Android reports, so the two apps' badges mean the same thing.
      function kindOf(src) {
        var s = String(src || '');
        if (s === 'playlist-body') return 'rule';
        if (s === 'dom-scan' || s === 'jwplayer' ||
            s === 'inline-script' || s === 'dom-html') return 'text';
        return 'network';
      }

      function emit(abs, title, site, proven, source) {
        post({
          kind: 'video',
          source: source || '',
          url: abs,
          title: title || document.title || '',
          referer: refererFor(site),
          origin: location.origin,
          ua: navigator.userAgent,
          cookie: document.cookie || '',
          // A proven body IS an HLS manifest, so say so even with no site rule.
          // The player needs this: an extensionless or .txt playlist served as
          // text/plain gives libVLC nothing to identify it by.
          type: (site && site.type) || (proven ? 'hls' : ''),
          siteId: (site && site.id) || '',
          headers: (site && site.headers) || null
        });
      }

      // Diagnostics: record the verdict for anything media-shaped, so a URL that
      // never reaches the list can be told apart from one that was filtered.
      // Always sent — a flag injected at web-view creation cannot be toggled
      // later and never reaches cross-origin iframes. The native side decides
      // whether to keep these, and the media-shape filter keeps volume low.
      function dbg(url, verdict, src) {
        try {
          var s = String(url);
          if (!/\/hls\/|\/dash\/|\.m3u8|\.mpd|\.mp4|\.ts|\.m4s|seg|chunk|frag/i.test(s)) return;
          post({
            kind: 'debug', url: s.slice(0, 400), verdict: verdict,
            host: location.hostname, src: src || 'dom'
          });
        } catch (e) {}
      }

      // `proven` = the body came back starting with #EXTM3U, so this URL is a
      // manifest as a matter of fact. Proof outranks every URL-shape rule and
      // outranks strict mode: a stale `pattern` entry must not hide a real
      // stream we have already confirmed.
      // `src` names the hook that saw the URL — without it the log says what was
      // decided but not which layer (if any) ever observed the request.
      function report(url, title, proven, src) {
        try {
          url = unesc(String(url));
          if (!proven && !isVideoUrl(url)) { dbg(url, 'rejected: not video', src); return; }
          var abs = absolute(url);
          if (!proven && isSegmentUrl(abs)) { dbg(abs, 'rejected: segment', src); return; }
          if (reported[abs]) {
            // Nearly always the URL was seen at request time and only proved to
            // be a manifest when its body arrived. Upgrade the existing entry
            // rather than dropping the proof on the floor.
            if (proven && !confirmed[abs]) {
              confirmed[abs] = true;
              post({ kind: 'confirm', url: abs, type: 'hls' });
              dbg(abs, 'confirmed: hls manifest', src);
            }
            return;
          }
          reported[abs] = true;
          if (proven) confirmed[abs] = true;

          var site = ruleFor(abs);
          var frame = frameRule();

          if (site) {
            if (!ruleClaimed) { ruleClaimed = true; pending = []; retractLoose(); }
            dbg(abs, 'emitted (rule match)', src);
            // What got this through the gate is what the badge should say,
            // whichever hook happened to spot the URL first.
            emit(abs, title, site, proven, 'rule');
            return;
          }

          // Nothing claims this URL. If a rule has already claimed something in
          // this frame, that something is the stream and this is noise.
          if (ruleClaimed) { dbg(abs, 'dropped: a rule already claimed this frame', src); return; }

          // STRICT: this frame is a rule's, so its stream is coming and this is
          // not it. Hold rather than emit — the 8s release below is the only
          // thing that lets it out, and only if the stream never arrives.
          if (frame && !proven) {
            dbg(abs, 'held: no rule match', src);
            pending.push([abs, title, src]);
            return;
          }

          dbg(abs, proven ? 'emitted (proven manifest)' : 'emitted (no rule)', src);
          if (!proven && !frame) loose.push(abs);
          emit(abs, title, null, proven, kindOf(src));
        } catch (e) {}
      }

      // An HLS body identifies itself. Reading it tells us two things nothing
      // else can: that `sourceUrl` really is a manifest, and exactly which URLs
      // are segments — so they stop polluting the list.
      function scanPlaylist(text, sourceUrl) {
        try {
          if (!text || typeof text !== 'string') return;
          var head = text.slice(0, 512).replace(/^﻿/, '');
          if (head.replace(/^\s+/, '').lastIndexOf('#EXTM3U', 0) !== 0) return;

          if (sourceUrl) report(sourceUrl, '', true, 'playlist-body');

          var lines = text.split(/\r?\n/);
          var expectSegment = false;
          for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (!line) continue;
            if (line.charAt(0) === '#') {
              if (line.lastIndexOf('#EXTINF', 0) === 0) expectSegment = true;
              continue;
            }
            // Variant / audio playlists aren't emitted here: hls.js fetches them
            // next and they arrive proven, with their own post-redirect URL.
            if (expectSegment) {
              var segAbs = resolveAgainst(line, sourceUrl);
              knownSegments[segAbs] = true;
              // Reading the body is asynchronous, so the player can request the
              // first segment before we know it is one. Take it back.
              if (reported[segAbs]) {
                post({ kind: 'retract', url: segAbs });
                dbg(segAbs, 'retracted: segment', 'playlist-body');
              }
            }
            expectSegment = false;
          }
        } catch (e) {}
      }

      // A rule's frame whose stream never arrived: the `pattern` is stale, or
      // the site changed. Let the held candidates out rather than leaving the
      // page with nothing — rules refine detection, they never gate it off.
      setTimeout(function () {
        try {
          if (ruleClaimed || !pending.length) return;
          for (var i = 0; i < pending.length; i++) {
            emit(pending[i][0], pending[i][1], null, false, kindOf(pending[i][2]));
          }
          pending = [];
        } catch (e) {}
      }, FALLBACK_MS);

      // ── Subtitles ──────────────────────────────────────────────────────────
      function isSubUrl(url) {
        if (!url || typeof url !== 'string') return false;
        if (url.indexOf('blob:') === 0 || url.indexOf('data:') === 0) return false;
        var l = url.toLowerCase().split('?')[0].split('#')[0];
        if (!/\.(vtt|srt|ass|ssa|ttml|dfxp|sup|idx)$/.test(l)) return false;
        // .vtt is also used for thumbnail sprites / storyboards / chapters.
        var file = l.split('/').pop();
        return !/(thumb|thumbs|thumbnail|sprite|storyboard|chapter|preview|poster|seek)/.test(file);
      }
      function reportSub(url, label, lang) {
        try {
          url = unesc(String(url));
          if (!isSubUrl(url)) return;
          var abs = absolute(url);
          if (subsReported[abs]) return;
          subsReported[abs] = true;
          post({ kind: 'subtitle', url: abs, label: label || '', lang: lang || '' });
        } catch (e) {}
      }

      // Players that keep captions off still learn the track list from a JSON
      // payload first — so scan response bodies, not just request URLs.
      function scanSubsInText(text) {
        try {
          if (!text || text.length < 8 || text.length > 400000) return;
          if (text.indexOf('.vtt') === -1 && text.indexOf('.srt') === -1 &&
              text.indexOf('.ass') === -1 && text.indexOf('.ttml') === -1) return;
          var objPat = /\{[^{}]*?["'`]?(?:file|src|url|link)["'`]?\s*[:=]\s*["'`]([^"'`\s]+?\.(?:vtt|srt|ass|ssa|ttml|dfxp)[^"'`\s]*)["'`][^{}]*?\}/gi;
          var labelPat = /["'`]?(?:label|title|name|display)["'`]?\s*[:=]\s*["'`]([^"'`]{1,40})["'`]/i;
          var langPat = /["'`]?(?:language|lang|srclang|code)["'`]?\s*[:=]\s*["'`]([a-zA-Z\-]{2,8})["'`]/i;
          var m;
          objPat.lastIndex = 0;
          while ((m = objPat.exec(text)) !== null) {
            var blob = m[0], u = m[1];
            var lm = labelPat.exec(blob), gm = langPat.exec(blob);
            reportSub(u, lm ? lm[1] : '', gm ? gm[1] : '');
          }
          // PlayerJS "[English]https://…/en.vtt,[Spanish]…" — labels in brackets.
          var pjsPat = /\[([^\[\]]{1,30})\]\s*(https?:\/\/[^\s,"'`\[\]]+?\.(?:vtt|srt|ass|ssa|ttml|dfxp)(?:\?[^\s,"'`\[\]]*)?)/gi;
          pjsPat.lastIndex = 0;
          while ((m = pjsPat.exec(text)) !== null) reportSub(m[2], m[1], '');
          // Shaka addTextTrack('…/en.vtt', 'en', …) — positional args.
          var shakaPat = /addTextTrack(?:Async)?\s*\(\s*["'`]([^"'`]+?\.(?:vtt|srt|ass|ssa|ttml|dfxp)[^"'`]*)["'`]\s*,\s*["'`]([a-zA-Z\-]{2,8})["'`]/gi;
          shakaPat.lastIndex = 0;
          while ((m = shakaPat.exec(text)) !== null) reportSub(m[1], '', m[2]);
          var barePat = /["'`(\s,](https?:\/\/[^"'`\s,)]{6,}?\.(?:vtt|srt|ass|ssa|ttml|dfxp)(?:\?[^"'`\s,)]*)?)/gi;
          barePat.lastIndex = 0;
          while ((m = barePat.exec(text)) !== null) reportSub(m[1], '', '');
        } catch (e) {}
      }

      // ── window.chrome stub ─────────────────────────────────────────────────
      // Sites gate rich UI behind `if (window.chrome)`; without it they serve a
      // degraded page (missing hero images, broken lazy loaders).
      if (!window.chrome) {
        var noop = function () {};
        var listener = { addListener: noop, removeListener: noop, hasListeners: function () { return false; } };
        window.chrome = {
          runtime: {
            id: undefined,
            connect: function () { return { postMessage: noop, disconnect: noop, onMessage: listener, onDisconnect: listener }; },
            sendMessage: noop, onMessage: listener, onConnect: listener,
            lastError: undefined, getManifest: function () { return {}; }, getURL: function (p) { return p; }
          },
          loadTimes: function () { return {}; },
          csi: function () { return {}; },
          app: {
            isInstalled: false, getDetails: function () { return null; },
            getIsInstalled: function (c) { if (c) c(false); },
            installState: function (c) { if (c) c('not_installed'); },
            runningState: function () { return 'cannot_run'; }
          }
        };
      }

      // ── Network hooks ──────────────────────────────────────────────────────
      try {
        var origOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (method, url) {
          try { report(String(url), '', false, 'xhr'); reportSub(String(url), '', ''); } catch (e) {}
          return origOpen.apply(this, arguments);
        };
        var origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.send = function () {
          try {
            var xhr = this;
            xhr.addEventListener('load', function () {
              try {
                var t = xhr.responseType;
                if (t !== '' && t !== 'text' && t !== 'json') return; // segments are arraybuffer
                var body = typeof xhr.response === 'string' ? xhr.response : xhr.responseText;
                // responseURL is the URL AFTER redirects — the only place the
                // real CDN manifest appears when the player requests it through
                // a redirecting front-end URL.
                var finalUrl = xhr.responseURL || '';
                scanPlaylist(body, finalUrl);
                if (finalUrl) report(finalUrl, '', false, 'xhr-response');
                scanSubsInText(body);
              } catch (e) {}
            }, false);
          } catch (e) {}
          return origSend.apply(this, arguments);
        };
      } catch (e) {}

      // Whether a response body is worth reading - the difference between a
      // playlist and a megabyte of video.
      //
      // `clone()` tees the stream and buffers the copy until something consumes
      // it, so cloning a media segment holds a second copy of every byte the
      // player fetches and then decodes it as UTF-8 for nothing. On a site whose
      // player pulls segments through fetch - mobile YouTube above all - that
      // ran on every segment while playback was starting and cost about ten
      // seconds before the first frame. Desktop players went through XHR and
      // never showed it, because the XHR hook above has had this guard since it
      // was written; that difference is what looked like a user-agent problem
      // and is not one.
      //
      // Type first, because it is the reliable signal. Length second, for the
      // CDNs that serve a playlist as octet-stream or with no type at all.
      var MAX_BODY = 4 * 1024 * 1024;
      var MAX_UNTYPED = 512 * 1024;
      function bodyWorthReading(response) {
        try {
          var headers = response.headers;
          if (!headers) return false;
          var type = (headers.get('content-type') || '').toLowerCase().split(';')[0].trim();
          var length = parseInt(headers.get('content-length') || '', 10);
          // Media, images and fonts never contain a playlist or a subtitle.
          if (/^(video|audio|image|font)\//.test(type)) return false;
          if (type === 'application/wasm' || type === 'application/zip') return false;
          // No type, or the catch-all one. Some CDNs serve playlists this way
          // and some serve segments this way, so size decides it: a master
          // playlist is kilobytes and a segment is not.
          if (type === '' || type === 'application/octet-stream' || type === 'binary/octet-stream') {
            return length > 0 && length <= MAX_UNTYPED;
          }
          return !(length > MAX_BODY);
        } catch (e) { return false; }
      }

      try {
        var origFetch = window.fetch;
        if (origFetch) {
          window.fetch = function (resource) {
            try {
              var u = typeof resource === 'string' ? resource : (resource && resource.url) ? resource.url : '';
              if (u) { report(u, '', false, 'fetch'); reportSub(u, '', ''); }
            } catch (e) {}
            return origFetch.apply(this, arguments).then(function (response) {
              try {
                // response.url is post-redirect, unlike the request URL above.
                var finalUrl = response.url || '';
                // Reported whether or not the body is read: that half costs
                // nothing, it is what finds most streams, and it used to be
                // lost whenever reading the body threw.
                if (finalUrl) report(finalUrl, '', false, 'fetch-response');
                // Cloned only when there is a reason to. The page consumes its
                // own body normally either way.
                if (bodyWorthReading(response)) {
                  response.clone().text().then(function (body) {
                    scanPlaylist(body, finalUrl);
                    scanSubsInText(body);
                  }).catch(function () {});
                }
              } catch (e) {}
              return response;
            });
          };
        }
      } catch (e) {}

      // ── Programmatic src assignment ────────────────────────────────────────
      function hookSrc(proto) {
        try {
          var d = Object.getOwnPropertyDescriptor(proto, 'src');
          if (d && d.set) {
            Object.defineProperty(proto, 'src', {
              set: function (v) { try { if (v) report(String(v), '', false, 'src-setter'); } catch (e) {} return d.set.call(this, v); },
              get: d.get, configurable: true
            });
          }
        } catch (e) {}
      }
      hookSrc(HTMLMediaElement.prototype);
      hookSrc(HTMLSourceElement.prototype);

      // setAttribute('src', …) writes straight past the property setter above.
      // This is the common path on iOS: Safari plays HLS natively, so sites skip
      // hls.js entirely and hand the URL to a <video> — a request AVFoundation
      // makes, which no XHR/fetch hook can ever observe.
      try {
        var origSetAttr = Element.prototype.setAttribute;
        Element.prototype.setAttribute = function (name, value) {
          try {
            var n = String(name).toLowerCase();
            if (value && (n === 'src' || n === 'data-src')) {
              var tag = (this.tagName || '').toUpperCase();
              if (tag === 'VIDEO' || tag === 'SOURCE' || tag === 'AUDIO') report(String(value), '', false, 'setAttribute');
            }
          } catch (e) {}
          return origSetAttr.apply(this, arguments);
        };
      } catch (e) {}

      // Media events are the backstop: they fire the moment an element starts
      // fetching, with currentSrc already resolved, no matter how the src was
      // set or how late it happened. Capture phase so we see them in any subtree.
      try {
        ['loadstart', 'loadedmetadata', 'durationchange', 'canplay', 'playing']
          .forEach(function (ev) {
            document.addEventListener(ev, function (e) {
              try {
                var t = e.target;
                if (!t || !t.tagName) return;
                var tag = t.tagName.toUpperCase();
                if (tag !== 'VIDEO' && tag !== 'AUDIO' && tag !== 'SOURCE') return;
                var s = t.currentSrc || t.src || t.getAttribute('src');
                if (s) report(s, '', false, 'media-event:' + ev);
              } catch (e2) {}
            }, true);
          });
      } catch (e) {}

      // load() resolves <source> children into currentSrc.
      try {
        var origLoad = HTMLMediaElement.prototype.load;
        HTMLMediaElement.prototype.load = function () {
          var r = origLoad.apply(this, arguments);
          try {
            var s = this.currentSrc || this.src;
            if (s) report(s, '', false, 'load()');
          } catch (e) {}
          return r;
        };
      } catch (e) {}

      try {
        var trkDesc = Object.getOwnPropertyDescriptor(HTMLTrackElement.prototype, 'src');
        if (trkDesc && trkDesc.set) {
          Object.defineProperty(HTMLTrackElement.prototype, 'src', {
            set: function (v) {
              try { if (v) reportSub(String(v), this.label || '', this.srclang || ''); } catch (e) {}
              return trkDesc.set.call(this, v);
            },
            get: trkDesc.get, configurable: true
          });
        }
      } catch (e) {}

      // play() fires at the exact moment playback is requested — currentSrc is
      // resolved by then even when src was never set directly.
      try {
        var origPlay = HTMLMediaElement.prototype.play;
        HTMLMediaElement.prototype.play = function () {
          try {
            var s = this.currentSrc || this.src;
            if (s) report(s, '', false, 'play()');
          } catch (e) {}
          return origPlay.apply(this, arguments);
        };
      } catch (e) {}

      // MediaSession metadata — real title/artwork for the detected item.
      try {
        var msMeta = Object.getOwnPropertyDescriptor(MediaSession.prototype, 'metadata');
        if (msMeta && msMeta.set) {
          var msSet = msMeta.set;
          Object.defineProperty(MediaSession.prototype, 'metadata', {
            set: function (val) {
              try {
                if (val) {
                  var art = '';
                  try { if (val.artwork && val.artwork.length) art = val.artwork[val.artwork.length - 1].src || ''; } catch (e) {}
                  post({ kind: 'meta', title: val.title || '', artist: val.artist || '', artwork: art });
                }
              } catch (e) {}
              return msSet.call(this, val);
            },
            get: msMeta.get, configurable: true
          });
        }
      } catch (e) {}

      // ── DOM + inline script scanning ───────────────────────────────────────
      var scriptPatterns = [
        /["'`](https?:[^"'`\s]{10,}\.m3u8[^"'`\s]*)/g,
        /["'`](https?:[^"'`\s]{10,}\.mp4[^"'`\s]*)/g,
        /["'`](https?:[^"'`\s]{10,}\.mpd[^"'`\s]*)/g,
        /["'`](https?:[^"'`\s]{10,}\/hls\/[^"'`\s]{5,})/g,
        /["'`](https?:[^"'`\s]{10,}\/dash\/[^"'`\s]{5,})/g,
        /(?:file|src|url|stream|source|hls|video|media)\s*[=:]\s*["'`](https?:[^"'`\s]{10,})/gi,
        /(?:hlsUrl|streamUrl|videoUrl|m3u8Url|playUrl|masterUrl|mediaUrl|manifestUrl)\s*[=:]\s*["'`](https?:\/\/[^"'`\s]{10,})/gi,
        /hls\.loadSource\(["'`](https?:[^"'`\s]+)["'`]\)/g,
        /player\.src\(\s*\{[^}]*src\s*:\s*["'`](https?:[^"'`\s]+)/g
      ];

      function scanTrack(el) {
        try {
          var kind = (el.getAttribute('kind') || '').toLowerCase();
          if (kind && kind !== 'subtitles' && kind !== 'captions') return;
          var s = el.src || el.getAttribute('src');
          if (s) reportSub(s, el.getAttribute('label') || '', el.getAttribute('srclang') || '');
        } catch (e) {}
      }
      function scanElement(el) {
        try {
          var s = el.currentSrc || el.src || el.getAttribute('src');
          if (s) report(s, '', false, 'dom-scan');
        } catch (e) {}
        forcePreload(el);
      }

      // Some sites ship preload="none" on purpose: nothing is requested until a
      // play click, and that click is what opens their popup. Forcing the load
      // makes the request happen on its own, so the hooks above see the real URL
      // — and the headers that go with it — without anyone clicking.
      //
      // "metadata", not "auto": enough to make the request fire, without pulling
      // whole files down for every video on the page, ad creatives included.
      //
      // Two cases it deliberately skips, because there it would do harm and no
      // good: a blob: src means an MSE player owns the fetch and preload governs
      // nothing, and an element already loading or playing would be restarted
      // from scratch by load().
      function forcePreload(el) {
        try {
          if (!el || el.tagName !== 'VIDEO' || el.__panuraPreload) return;
          var s = el.currentSrc || el.src || el.getAttribute('src');
          if (!s || s.indexOf('blob:') === 0) return;
          if (el.readyState > 0 || !el.paused) return;
          el.__panuraPreload = true;
          el.preload = 'metadata';
          el.setAttribute('preload', 'metadata');
          el.load();
        } catch (e) {}
      }

      function scan() {
        try {
          if (window.jwplayer) {
            var pl = jwplayer().getPlaylist();
            if (pl && pl[0] && pl[0].sources) pl[0].sources.forEach(function (s) { report(s.file, '', false, 'jwplayer'); });
            // Its tracks too: captions are fetched only once someone turns
            // them on, so the network hooks never see them. A thumbnails track
            // is passed on as well; the app reads it and files it as previews.
            if (pl && pl[0] && pl[0].tracks) pl[0].tracks.forEach(function (t) {
              var kind = (t.kind || 'captions').toLowerCase();
              if (!t.file) return;
              // Player menu entries dressed as tracks — "Upload captions",
              // "Off" — are controls, not subtitles.
              if (/upload|^off$|^none$|disable/i.test(t.label || '')) return;
              if (kind === 'thumbnails') {
                var abs = absolute(unesc(String(t.file)));
                if (subsReported[abs]) return;
                subsReported[abs] = true;
                post({ kind: 'subtitle', url: abs, label: '', lang: '' });
              } else if (kind === 'captions' || kind === 'subtitles') {
                reportSub(t.file, t.label || '', t.language || t.srclang || '');
              }
            });
          }
        } catch (e) {}
        try { document.querySelectorAll('video, source').forEach(scanElement); } catch (e) {}
        try { document.querySelectorAll('track').forEach(scanTrack); } catch (e) {}
        try {
          // Unescape each body ONCE rather than teaching nine patterns about
          // escaping: several of them hardcode a literal "//" after the scheme
          // and silently match nothing against JSON-escaped source.
          var found = 0;
          function scanText(text, src) {
            if (!text || text.length > 500000) return;
            text = unesc(text);
            scriptPatterns.forEach(function (pat) {
              pat.lastIndex = 0;
              var m;
              while ((m = pat.exec(text)) !== null && m[1]) { report(m[1], '', false, src); found++; }
            });
            scanSubsInText(text);
          }

          document.querySelectorAll('script:not([src])').forEach(function (s) {
            scanText(s.textContent || '', 'inline-script');
          });

          // Fallback only: some players keep their config in a data-attribute or
          // in plain markup rather than a <script> body. Gated on the inline scan
          // coming up empty, because sweeping the serialized DOM also sees ad
          // creatives and preview clips — noise worth accepting only when there
          // is nothing else.
          if (!found) {
            var html = document.documentElement ? document.documentElement.innerHTML : '';
            if (html && html.length < 500000) scanText(html, 'dom-html');
          }
        } catch (e) {}
      }

      // Players render lazily (React/Vue hydration, ad wrappers) — observe.
      try {
        if (!window.__panura_observer) {
          window.__panura_observer = new MutationObserver(function (muts) {
            muts.forEach(function (m) {
              // An existing <video> getting a new src is an attribute mutation,
              // not a childList one — invisible without this.
              if (m.type === 'attributes') { scanElement(m.target); return; }
              m.addedNodes.forEach(function (n) {
                if (!n.tagName) return;
                var tag = n.tagName.toUpperCase();
                if (tag === 'VIDEO' || tag === 'SOURCE') scanElement(n);
                if (tag === 'TRACK') scanTrack(n);
                if (n.querySelectorAll) {
                  try { n.querySelectorAll('video, source').forEach(scanElement); } catch (e) {}
                  try { n.querySelectorAll('track').forEach(scanTrack); } catch (e) {}
                }
              });
            });
          });
          window.__panura_observer.observe(
            document.documentElement || document,
            { childList: true, subtree: true, attributes: true, attributeFilter: ['src', 'preload'] }
          );
        }
      } catch (e) {}

      // -- SPA route changes ------------------------------------------------
      // A React/Vue/Next router never navigates. It calls history.pushState,
      // and WebKit fires no navigation callback at all, so the app watches the
      // main frame's URL instead - but that only catches a changed PATH. Plenty
      // of routers move only the query (?id=2) or the hash (#/watch/2), and from
      // the outside that is indistinguishable from a player rewriting its own
      // address to remember a position, which must NOT clear the list.
      //
      // pushState is what tells them apart. A route change pushes a history
      // entry so Back returns to the previous route; a player writing ?t=42 uses
      // replaceState precisely so it does not flood the back stack. So report
      // pushState, popstate and hashchange - every way an SPA moves between
      // routes - and stay silent on replaceState.
      try {
        if (window.top === window && !window.__panura_route) {
          window.__panura_route = true;
          var announceRoute = function () {
            // The router assigns location during the call, so read it after.
            setTimeout(function () {
              try {
                // Whatever was found belongs to the route being left. Clearing
                // the dedupe maps too, or a stream that appears on both routes
                // would be swallowed as a repeat and never re-reported.
                for (var k in reported) { delete reported[k]; }
                for (var j in subsReported) { delete subsReported[j]; }
                post({ kind: 'route', url: location.href });
                scan();
              } catch (e) {}
            }, 0);
          };
          var pushState = history.pushState;
          history.pushState = function () {
            var r = pushState.apply(this, arguments);
            announceRoute();
            return r;
          };
          window.addEventListener('popstate', announceRoute, false);
          window.addEventListener('hashchange', announceRoute, false);
        }
      } catch (e) {}

      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', scan, false);
      }
      scan();
      // Keep watching after the first 30s, just less often: the user may press
      // play at any point, and a stopped scanner sees nothing.
      var n = 0, iv = setInterval(function () {
        scan();
        if (++n > 30) { clearInterval(iv); setInterval(scan, 3000); }
      }, 1000);
    })();
    """#
}
