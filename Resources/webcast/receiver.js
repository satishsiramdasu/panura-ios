/*
 * The receiver a phone serves to a web browser: a TV's, a laptop's, a tablet's.
 *
 * Speaks the same messages as the Panura TV app (CastMessage), so the phone
 * drives both with one remote. Written in ES5 on purpose: a television keeps
 * the browser engine it was sold with, and nothing here is transpiled.
 */
(function () {
  'use strict';

  var video = document.getElementById('video');
  var root = document.documentElement;
  var $ = function (id) { return document.getElementById(id); };
  var key = location.pathname.split('/')[2];

  var socket = null, retired = false, lostAt = 0;
  var started = false;      // the one press a browser wants before it plays sound
  var phoneName = 'your phone';
  var stream = null;        // what the phone last sent
  var hls = null, live = false;
  var loaded = false;       // any of this stream has arrived
  var recoveries = 0, troubleAt = 0;
  var sidecars = [];        // <track> elements for the page's own subtitle files
  var SIDECAR = 1000;       // their ids start here; below it are the playlist's

  // ── phone link ──────────────────────────────────────────────────────────

  function send(message) {
    if (socket && socket.readyState === 1) socket.send(JSON.stringify(message));
  }

  function connect() {
    socket = new WebSocket('ws://' + location.hostname + ':8889/w/' + key);
    socket.onopen = function () {
      lostAt = 0;
      note('');
      send({ type: 'hello', deviceName: deviceName(), caps: capabilities(), needsTap: !started });
      if (!started) showGate();
      sendStatus();
    };
    socket.onmessage = function (event) { receive(JSON.parse(event.data)); };
    socket.onclose = function () {
      if (retired) return;
      if (!lostAt) lostAt = Date.now();
      // The phone ended the cast, left the Wi-Fi or changed address. Go back
      // to the page that can find it again, once whatever is buffered is done.
      if (Date.now() - lostAt > 20000 && (video.paused || video.readyState < 3)) {
        location.href = window.PANURA_SITE;
        return;
      }
      note('Lost the phone. Reconnecting');
      setTimeout(connect, 2000);
    };
  }

  function receive(message) {
    switch (message.type) {
      case 'hello':
        phoneName = message.deviceName || phoneName;
        if (!started) showGate();
        break;
      case 'stream':
        // Replayed after a reconnect: the same address means nothing changed.
        if (stream && stream.streamUrl === message.streamUrl) return;
        stream = message;
        if (started) play(); else showGate();
        break;
      case 'stop': clear(); showIdle(); break;
      case 'bye': retired = true; location.href = window.PANURA_SITE; break;
      case 'control': control(message); break;
      case 'replaced':
        retired = true;
        clear();
        started = false;
        $('gateTitle').textContent = 'Another screen took over';
        $('gateText').textContent = '';
        $('start').textContent = 'Play here instead';
        show('gate');
        break;
    }
  }

  function control(message) {
    var value = message.valueLong || 0;
    switch (message.command) {
      case 'playpause': if (video.paused) resume(); else video.pause(); break;
      case 'play': resume(); break;
      case 'pause': video.pause(); break;
      case 'seekBy': seekTo(video.currentTime + value / 1000); break;
      case 'seekTo': seekTo(value / 1000); break;
      case 'volume': setVolume(message.valueFloat || 0); break;
      case 'volumeUp': setVolume((video.muted ? 0 : video.volume) + 0.05); break;
      case 'volumeDown': setVolume((video.muted ? 0 : video.volume) - 0.05); break;
      case 'audioTrack': if (hls) hls.audioTrack = value; break;
      case 'subtitleTrack': selectSubtitle(value); break;
      case 'subtitleOff': selectSubtitle(-1); break;
    }
    sendStatus();
    wake();
  }

  function sendStatus() {
    if (!stream) return;
    var duration = isFinite(video.duration) ? video.duration : 0;
    send({
      type: 'status',
      positionMs: Math.round((video.currentTime || 0) * 1000),
      durationMs: live ? 0 : Math.round(duration * 1000),
      isPlaying: started && !video.paused && !video.ended && video.readyState > 2,
      isLive: live,
      volume: video.muted ? 0 : video.volume,
      audioTracks: audioTracks(),
      subtitleTracks: subtitleTracks()
    });
  }
  setInterval(sendStatus, 1000);

  // ── playing ─────────────────────────────────────────────────────────────

  function play() {
    var url = stream.streamUrl;
    clearMedia();
    recoveries = 0;
    loaded = false;
    show('');
    root.classList.add('playing', 'busy');
    $('title').textContent = stream.title || '';
    if (stream.poster) video.poster = stream.poster; else video.removeAttribute('poster');
    subtitle = -1;
    addSidecars(stream.subtitles || []);

    var isFile = /\.(mp4|m4v|mov|webm|mkv|avi)(\?|$)/i.test(url);
    if (isFile || !window.Hls || !Hls.isSupported()) { playDirect(url); return; }

    // The phone is one hop away on Wi-Fi, so read well ahead; keep little
    // behind, because a television has very little memory to spare.
    // It also asks six times over half a minute for a piece the site refuses,
    // with somebody looking at a spinner. Three takes seven seconds, and
    // onHlsError asks again for longer once the film is under way.
    var policy = JSON.parse(JSON.stringify(Hls.DefaultConfig.fragLoadPolicy));
    policy.default.errorRetry.maxNumRetry = 3;
    hls = new Hls({
      maxBufferLength: 60, maxMaxBufferLength: 120, backBufferLength: 30, fragLoadPolicy: policy
    });
    hls.on(Hls.Events.FRAG_BUFFERED, function () { loaded = true; });
    hls.on(Hls.Events.MANIFEST_PARSED, resume);
    hls.on(Hls.Events.LEVEL_LOADED, function (e, data) {
      live = !!data.details.live;
      root.classList.toggle('live', live);
    });
    hls.on(Hls.Events.SUBTITLE_TRACKS_UPDATED, applySubtitle);
    hls.on(Hls.Events.ERROR, onHlsError);
    hls.loadSource(url);
    hls.attachMedia(video);
  }

  function playDirect(url) {
    if (hls) { hls.destroy(); hls = null; }
    video.src = url;
    resume();
  }

  function onHlsError(e, data) {
    if (!data.fatal) return;
    // Counts one spell of trouble, not every hiccup of a two-hour film.
    if (Date.now() - troubleAt > 60000) recoveries = 0;
    troubleAt = Date.now();
    var D = Hls.ErrorDetails, T = Hls.ErrorTypes;
    // Named like a playlist only because the address did not say what it was.
    if (data.details === D.MANIFEST_PARSING_ERROR) { playDirect(stream.streamUrl); return; }
    if (data.details === D.MANIFEST_INCOMPATIBLE_CODECS_ERROR || data.details === D.BUFFER_ADD_CODEC_ERROR ||
        data.details === D.BUFFER_INCOMPATIBLE_CODECS_ERROR) {
      fail('This browser cannot play the format this video uses.');
      return;
    }
    if (recoveries++ < 4) {
      if (data.type === T.MEDIA_ERROR) {
        if (recoveries > 1) hls.swapAudioCodec();
        hls.recoverMediaError();
        resume();
        return;
      }
      if (data.type === T.NETWORK_ERROR && loaded) {
        setTimeout(function () { if (hls) hls.startLoad(); }, 1000 * recoveries);
        return;
      }
    }
    fail(data.type === T.NETWORK_ERROR ? NOT_FETCHED : 'This browser could not play the video.');
  }

  var NOT_FETCHED = 'The phone could not get this video from the site.';

  // The browser reports a file it was refused and a format it does not know as
  // the same error, so the phone is asked for the first bytes to tell them apart.
  video.addEventListener('error', function () {
    if (hls || !stream || !video.getAttribute('src')) return;
    if (video.error && video.error.code === 2) { fail(NOT_FETCHED); return; }
    var failed = stream, request = new XMLHttpRequest(), told = false;
    var tell = function (status) {
      if (told) return;
      told = true;
      request.abort();
      if (stream !== failed) return;
      fail(status >= 200 && status < 300 ? 'This browser cannot play the format this video uses.' : NOT_FETCHED);
    };
    request.open('GET', failed.streamUrl);
    request.setRequestHeader('Range', 'bytes=0-1');
    request.timeout = 8000;
    request.onreadystatechange = function () { if (request.readyState >= 2) tell(request.status); };
    request.onerror = request.ontimeout = function () { tell(0); };
    request.send();
  });

  function fail(text) {
    send({ type: 'error', error: text });
    clear();
    $('idleTitle').textContent = 'Could not play this video';
    $('idleText').textContent = text + ' Try another quality or another video on your phone.';
    show('idle');
  }

  function resume() {
    var promise = video.play();
    if (!promise || !promise.catch) return;
    promise.catch(function (error) {
      // Asked for a fresh press: iPad does after a while without one.
      if (error.name === 'NotAllowedError') { started = false; showGate(); }
    });
  }

  function seekTo(seconds) {
    if (live) return;
    var end = isFinite(video.duration) ? video.duration : 0;
    video.currentTime = Math.max(0, Math.min(seconds, Math.max(0, end - 0.5)));
  }

  function setVolume(value) {
    value = Math.max(0, Math.min(1, value));
    video.volume = value;
    video.muted = value === 0;
  }

  function clearMedia() {
    if (hls) { hls.destroy(); hls = null; }
    for (var i = 0; i < sidecars.length; i++) video.removeChild(sidecars[i]);
    sidecars = [];
    live = false;
    root.classList.remove('live');
    if (video.getAttribute('src')) { video.pause(); video.removeAttribute('src'); video.load(); }
  }

  function clear() {
    clearMedia();
    stream = null;
    root.classList.remove('playing', 'busy');
  }

  // ── tracks ──────────────────────────────────────────────────────────────

  function label(track, fallback) { return track.name || track.lang || fallback; }

  function audioTracks() {
    if (!hls || !hls.audioTracks || hls.audioTracks.length < 2) return [];
    return hls.audioTracks.map(function (t, i) {
      return { id: i, label: label(t, 'Audio ' + (i + 1)), selected: i === hls.audioTrack };
    });
  }

  function subtitleTracks() {
    var out = [];
    if (hls && hls.subtitleTracks) hls.subtitleTracks.forEach(function (t, i) {
      out.push({ id: i, label: label(t, 'Subtitles ' + (i + 1)), selected: i === subtitle });
    });
    sidecars.forEach(function (el, i) {
      out.push({ id: SIDECAR + i, label: el.label, selected: SIDECAR + i === subtitle });
    });
    return out;
  }

  function addSidecars(list) {
    sidecars = list.map(function (s, i) {
      var el = document.createElement('track');
      el.kind = 'subtitles';
      el.label = s.label || 'Subtitles ' + (i + 1);
      if (s.lang) el.srclang = s.lang;
      el.src = s.url;
      video.appendChild(el);
      el.track.mode = 'disabled';
      return el;
    });
  }

  // Off until the phone picks one. Browsers also turn tracks on by themselves,
  // by language, and more than one at a time, so the choice is put back
  // whenever the list or a track in it changes.
  var subtitle = -1;

  function selectSubtitle(id) { subtitle = id; applySubtitle(); }

  function applySubtitle() {
    var own = subtitle >= SIDECAR ? sidecars[subtitle - SIDECAR] : null;
    if (hls) {
      var wanted = subtitle >= 0 && subtitle < SIDECAR ? subtitle : -1;
      if (hls.subtitleTrack !== wanted) hls.subtitleTrack = wanted;
    }
    for (var i = 0; i < video.textTracks.length; i++) {
      var track = video.textTracks[i];
      if (own && track === own.track) { if (track.mode !== 'showing') track.mode = 'showing'; }
      else if ((own || subtitle < 0) && track.mode === 'showing') track.mode = 'disabled';
      else if (isSidecar(track) && track.mode !== 'disabled') track.mode = 'disabled';
    }
  }

  function isSidecar(track) { return sidecars.some(function (el) { return el.track === track; }); }

  if (video.textTracks && video.textTracks.addEventListener) {
    video.textTracks.addEventListener('change', applySubtitle);
    video.textTracks.addEventListener('addtrack', applySubtitle);
  }

  // ── screen ──────────────────────────────────────────────────────────────

  function show(card) {
    $('gate').classList.toggle('on', card === 'gate');
    $('idle').classList.toggle('on', card === 'idle');
  }

  function showGate() {
    if (retired) return;
    $('gateTitle').textContent = stream && stream.title ? stream.title : 'Connected to ' + phoneName;
    $('gateText').textContent = stream && stream.title ? 'From ' + phoneName : '';
    $('start').textContent = stream ? 'Play' : 'Start';
    $('start').style.display = '';
    show('gate');
    try { $('start').focus(); } catch (e) {}
  }

  function showIdle() {
    $('idleTitle').textContent = 'Ready to play';
    $('idleText').textContent = 'Pick a video in Panura on your phone and tap Cast.';
    show('idle');
  }

  // Browsers only allow sound and full screen after a press on the page, so
  // the whole card is the button: OK on a remote, a click or a tap.
  function start() {
    if (started) return;
    if (!retired && (!socket || socket.readyState !== 1)) return;
    started = true;
    $('start').blur();      // or OK would go on pressing a button nobody can see
    enterFullScreen();
    if (retired) { retired = false; lostAt = 0; stream = null; showIdle(); connect(); return; }
    send({ type: 'ready' });
    if (stream) {
      if (hls || video.getAttribute('src')) { show(''); resume(); } else play();
    } else showIdle();
  }
  $('gate').addEventListener('click', start);

  function note(text) {
    $('note').textContent = text;
    $('note').classList.toggle('on', !!text);
  }

  function enterFullScreen() {
    var enter = root.requestFullscreen || root.webkitRequestFullscreen;
    if (!enter) return;
    try { var p = enter.call(root); if (p && p.catch) p.catch(function () {}); } catch (e) {}
  }

  function toggleFullScreen() {
    if (document.fullscreenElement || document.webkitFullscreenElement) {
      (document.exitFullscreen || document.webkitExitFullscreen).call(document);
    } else enterFullScreen();
  }

  var hideTimer;
  function wake() {
    $('bar').classList.add('on');
    root.classList.remove('quiet');
    clearTimeout(hideTimer);
    hideTimer = setTimeout(function () {
      if (video.paused) return;
      $('bar').classList.remove('on');
      root.classList.add('quiet');
    }, 3500);
  }

  function clock(seconds) {
    seconds = Math.max(0, Math.floor(seconds || 0));
    var h = Math.floor(seconds / 3600), m = Math.floor(seconds / 60) % 60, s = seconds % 60;
    return (h ? h + ':' + (m < 10 ? '0' : '') : '') + m + ':' + (s < 10 ? '0' : '') + s;
  }

  var dragging = false;
  video.addEventListener('timeupdate', showTime);
  video.addEventListener('seeking', showTime);
  function showTime() {
    if (live) { $('time').textContent = 'Live'; return; }
    var end = isFinite(video.duration) ? video.duration : 0;
    $('time').textContent = clock(video.currentTime) + ' / ' + clock(end);
    if (!dragging && end) $('seek').value = Math.round(video.currentTime / end * 1000);
  }
  $('seek').addEventListener('input', function () { dragging = true; wake(); });
  $('seek').addEventListener('change', function () {
    dragging = false;
    if (isFinite(video.duration)) seekTo(this.value / 1000 * video.duration);
    this.blur();
  });
  $('volume').addEventListener('input', function () { setVolume(this.value / 100); wake(); });
  video.addEventListener('volumechange', function () {
    var silent = video.muted || video.volume === 0;
    $('volume').value = silent ? 0 : Math.round(video.volume * 100);
    $('muteIcon').setAttribute('d', silent ? 'M16 9.5l5 5M21 9.5l-5 5' : 'M15.5 8.5a5 5 0 010 7M18.5 5.5a9 9 0 010 13');
    sendStatus();
  });
  $('toggle').addEventListener('click', function () { if (video.paused) resume(); else video.pause(); });
  $('back').addEventListener('click', function () { step(-10); });
  $('forward').addEventListener('click', function () { step(10); });
  $('mute').addEventListener('click', function () { if (video.muted || !video.volume) setVolume(video.volume || 1); else video.muted = true; });
  $('full').addEventListener('click', toggleFullScreen);

  ['play', 'pause'].forEach(function (name) {
    video.addEventListener(name, function () {
      $('toggleIcon').setAttribute('d', video.paused ? 'M7 4v16l13-8z' : 'M8 5v14M16 5v14');
      wake();
      sendStatus();
    });
  });
  video.addEventListener('waiting', function () { if (stream) root.classList.add('busy'); });
  ['playing', 'canplay', 'seeked'].forEach(function (name) {
    video.addEventListener(name, function () { root.classList.remove('busy'); });
  });
  // Rewound or started again after it finished: take the card away.
  ['playing', 'seeked'].forEach(function (name) {
    video.addEventListener(name, function () { if (stream && started && !video.ended) show(''); });
  });
  video.addEventListener('ended', finished);
  function finished() {
    // Said twice so the phone can move on to its queue: it wants two reports.
    sendStatus();
    root.classList.remove('busy');
    show('idle');
    $('idleTitle').textContent = 'Finished';
    $('idleText').textContent = 'Pick another video in Panura on your phone.';
  }

  // When the last piece is a touch shorter than the playlist said, the browser
  // waits for ever for a moment that does not exist and never says 'ended'.
  var restingAt = -1, rested = 0;
  setInterval(function () {
    var at = video.currentTime;
    var waiting = stream && !live && !video.paused && !video.ended && at > 0 &&
      isFinite(video.duration) && video.duration - at < 1;
    rested = waiting && at === restingAt ? rested + 1 : 0;
    restingAt = at;
    if (rested === 3) { video.pause(); finished(); }
  }, 1000);

  // A finger shows the controls first; a mouse click means play or pause.
  var touched = 0;
  video.addEventListener('touchend', function () { touched = Date.now(); wake(); });
  video.addEventListener('click', function () {
    if (Date.now() - touched < 700) return;
    $('toggle').click();
  });
  document.addEventListener('mousemove', function () { root.classList.remove('keys'); if (stream) wake(); });

  // ── remote control ──────────────────────────────────────────────────────
  //
  // Left and right seek, up and down change the volume, OK plays and pauses:
  // no moving between buttons, which on an old television is slow or broken.
  // Everything here can be done from the phone too.

  // Sets disagree on both the number and the name of a key, so either will do.
  var KEYS = {
    13: 'ok', 32: 'ok', 29443: 'ok',                    // OK, space, 2015 Samsung
    37: 'back', 4: 'back', 412: 'back', 177: 'back',    // left, rewind, previous
    39: 'forward', 5: 'forward', 417: 'forward', 176: 'forward',
    38: 'louder', 29460: 'louder', 40: 'quieter', 29461: 'quieter',
    179: 'toggle', 10252: 'toggle', 415: 'play', 19: 'pause', 413: 'pause', 178: 'pause',
    70: 'full', 77: 'mute',                             // F and M on a keyboard
    Enter: 'ok', Left: 'back', ArrowLeft: 'back', MediaRewind: 'back',
    Right: 'forward', ArrowRight: 'forward', MediaFastForward: 'forward',
    Up: 'louder', ArrowUp: 'louder', Down: 'quieter', ArrowDown: 'quieter',
    MediaPlayPause: 'toggle', MediaPlay: 'play', MediaPause: 'pause', MediaStop: 'pause'
  };
  var tabbing = false;      // somebody is walking the buttons with a Tab key

  document.addEventListener('keydown', function (event) {
    var code = event.keyCode || event.which;
    if (code === 9) { tabbing = true; root.classList.add('keys'); wake(); return; }
    var action = KEYS[code] || KEYS[event.key];
    if (!action || event.ctrlKey || event.altKey || event.metaKey) return;
    if (!started) {
      if (action === 'ok' || action === 'toggle' || action === 'play') { event.preventDefault(); start(); }
      return;
    }
    if (!stream) return;
    wake();
    if (tabbing && action === 'ok') return;             // presses the button in focus
    // Also stops the television moving its own highlight around the page.
    event.preventDefault();
    tabbing = false;
    if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur();
    switch (action) {
      case 'ok': case 'toggle': if (video.paused) resume(); else video.pause(); break;
      case 'play': resume(); break;
      case 'pause': video.pause(); break;
      case 'back': step(-10); break;
      case 'forward': step(10); break;
      case 'louder': changeVolume(0.05); break;
      case 'quieter': changeVolume(-0.05); break;
      case 'mute': $('mute').click(); break;
      case 'full': toggleFullScreen(); break;
    }
  });

  function step(seconds) {
    if (live) return;
    seekTo(video.currentTime + seconds);
    flash(clock(video.currentTime));
  }

  function changeVolume(by) {
    setVolume((video.muted ? 0 : video.volume) + by);
    flash('Volume ' + Math.round(video.volume * 100) + '%');
  }

  // Readable from a sofa, where the slider is not.
  var flashTimer;
  function flash(text) {
    if (lostAt) return;     // that note matters more
    note(text);
    clearTimeout(flashTimer);
    flashTimer = setTimeout(function () { if (!lostAt) note(''); }, 1200);
  }

  // ── about this browser ──────────────────────────────────────────────────

  function capabilities() {
    var can = function (type) {
      try { if (window.MediaSource && MediaSource.isTypeSupported(type)) return true; } catch (e) {}
      return !!video.canPlayType(type);
    };
    var out = [];
    if (can('video/mp4; codecs="hvc1.1.6.L120.90"')) out.push('hevc');
    if (can('audio/mp4; codecs="ac-3"')) out.push('ac3');
    if (can('audio/mp4; codecs="ec-3"')) out.push('eac3');
    return out;
  }

  // Kept the same as deviceName() on cast.panura.app.
  function deviceName() {
    var ua = navigator.userAgent;
    if (/Tizen|SMART-TV|SmartTV/i.test(ua)) return 'Samsung TV';
    if (/Web0S|webOS/i.test(ua)) return 'LG TV';
    if (/AFT[A-Z]/.test(ua)) return 'Fire TV';
    if (/PlayStation/i.test(ua)) return 'PlayStation';
    if (/Xbox/i.test(ua)) return 'Xbox';
    if (/Android.*TV|GoogleTV|BRAVIA|HbbTV|NetCast/i.test(ua)) return 'TV browser';
    if (/iPad/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return 'iPad';
    if (/iPhone/.test(ua)) return 'iPhone';
    if (/Android/.test(ua)) return /Mobile/.test(ua) ? 'Android phone' : 'Android tablet';
    if (/CrOS/.test(ua)) return 'Chromebook';
    if (/Macintosh/.test(ua)) return 'Mac';
    if (/Windows/.test(ua)) return 'Windows PC';
    return 'Web browser';
  }

  connect();
})();
