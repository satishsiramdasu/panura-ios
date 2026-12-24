import WebKit

/// YouTube's adverts, taken out of what its server answers with before its page
/// reads it.
///
/// Rule lists cannot reach them. An advert between two Shorts is an entry in the
/// same answer that lists the Shorts, played from the same servers as they are,
/// so there is no address to block and nothing on the page to hide in time. It is
/// marked as one, though, and so are the breaks in an ordinary video.
///
/// In the page's own world and at document start: the page keeps `JSON.parse`
/// for itself the moment its scripts run.
enum YouTubeAdScript {
    static let source = #"""
    (function () {
      if (!/(^|\.)youtube(-nocookie|kids)?\.com$/.test(location.hostname)) return;

      var breaks = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams'];

      function video(answer) {
        if (!answer || typeof answer !== 'object') return;
        for (var i = 0; i < breaks.length; i++) {
          if (breaks[i] in answer) delete answer[breaks[i]];
        }
      }

      function shorts(list) {
        if (!Array.isArray(list)) return;
        for (var i = list.length - 1; i >= 0; i--) {
          var command = list[i] && list[i].command;
          var advert = command && command.reelWatchEndpoint && command.reelWatchEndpoint.adClientParams;
          if (advert && advert.isAd) list.splice(i, 1);
        }
      }

      function clean(answer) {
        try {
          if (!answer || typeof answer !== 'object') return answer;
          // Some answers come several in a list.
          var parts = Array.isArray(answer) ? answer.slice(0, 20) : [answer];
          for (var i = 0; i < parts.length; i++) {
            var part = parts[i];
            if (!part || typeof part !== 'object') continue;
            video(part);
            video(part.playerResponse);
            shorts(part.entries);
            if (part.reelWatchSequenceResponse) shorts(part.reelWatchSequenceResponse.entries);
          }
        } catch (e) {}
        return answer;
      }

      // Proxies, so that the functions still look like the browser's own.
      try {
        JSON.parse = new Proxy(JSON.parse, {
          apply: function (parse, self, args) { return clean(Reflect.apply(parse, self, args)); }
        });
      } catch (e) {}
      try {
        Response.prototype.json = new Proxy(Response.prototype.json, {
          apply: function (json, self, args) { return Reflect.apply(json, self, args).then(clean); }
        });
      } catch (e) {}
      try {
        var response = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, 'response');
        Object.defineProperty(XMLHttpRequest.prototype, 'response', {
          configurable: true, enumerable: response.enumerable,
          get: new Proxy(response.get, {
            apply: function (get, self, args) {
              var answer = Reflect.apply(get, self, args);
              return self.responseType === 'json' ? clean(answer) : answer;
            }
          })
        });
      } catch (e) {}

      // The first video's answer is written into the page itself.
      try {
        var first;
        Object.defineProperty(window, 'ytInitialPlayerResponse', {
          configurable: true, enumerable: true,
          get: function () { return first; },
          set: function (answer) { first = clean(answer); }
        });
      } catch (e) {}
    })();
    """#

    @MainActor static func add(to controller: WKUserContentController) {
        guard !controller.userScripts.contains(where: { $0.source == source }) else { return }
        controller.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
    }

    /// Scripts can only be taken away all at once.
    @MainActor static func remove(from controller: WKUserContentController) {
        let others = controller.userScripts.filter { $0.source != source }
        controller.removeAllUserScripts()
        others.forEach { controller.addUserScript($0) }
    }
}
