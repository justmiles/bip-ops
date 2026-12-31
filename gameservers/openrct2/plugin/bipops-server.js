// BipOps server plugin (type "local": it runs only on this server and is never sent to players).
// start.sh copies this file into the server's plugin dir at every start and replaces the
// placeholder on the "var cfg" line with the settings as one JSON object (port, gamePort, saveName, adminPassword,
// defaultGroup). It answers on 127.0.0.1 only (OpenRCT2 lets plugins listen on localhost only):
//   GET /status -> {"players": N, "park": "...", "ticks": T}  N = connected players, the server
//                  not counted; T = game ticks since the park began (shows a restart resumed it)
//   GET /save   -> saves the park as <saveName>.park, answers when the file is written
registerPlugin({
  name: 'bipops-server', version: '1.0', authors: ['BipOps'], type: 'local', licence: 'MIT', targetApiVersion: 100,
  main: function () {
    if (network.mode !== 'server') return;
    var cfg = BIPOPS_CFG;
    var tries = {};
    var pending = [];

    // A plugin may change or save the game only inside a game-state hook such as interval.tick,
    // so /save queues the request and the next tick writes the park and answers.
    context.subscribe('interval.tick', function () {
      if (!pending.length) return;
      var socks = pending; pending = [];
      var code = '200 OK', body;
      try {
        context.saveGame({ filename: cfg.saveName });
        body = { saved: cfg.saveName + '.park' };
        console.log('[bipops] Park saved');
      } catch (e) {
        code = '500 Internal Server Error'; body = { error: String(e) };
      }
      socks.forEach(function (sk) { try { reply(sk, code, body); } catch (e) {} });
    });

    function players() {
      var self = network.currentPlayer ? network.currentPlayer.id : 0;
      return network.players.filter(function (p) { return p.id !== self; }).length;
    }
    function reply(sock, code, obj) {
      var body = JSON.stringify(obj);
      sock.end('HTTP/1.0 ' + code + '\r\nContent-Type: application/json\r\nContent-Length: ' + body.length + '\r\nConnection: close\r\n\r\n' + body);
    }
    var listener = network.createListener();
    listener.on('connection', function (sock) {
      var buf = '';
      sock.on('data', function (d) {
        buf += d;
        if (buf.length > 4096) { sock.destroy(null); return; }
        if (buf.indexOf('\r\n\r\n') < 0 && buf.indexOf('\n\n') < 0) return;
        var m = /^(GET|POST) (\/[a-z]*)/.exec(buf);
        var path = m ? m[2] : '';
        if (path === '/status') {
          reply(sock, '200 OK', { players: players(), park: park.name, ticks: date.ticksElapsed });
        } else if (path === '/save') {
          pending.push(sock);
        } else {
          reply(sock, '404 Not Found', { error: 'not found' });
        }
      });
      sock.on('error', function () {});
    });
    listener.listen(cfg.port, '127.0.0.1');
    if (cfg.defaultGroup !== null && network.getGroup(cfg.defaultGroup)) network.defaultGroup = cfg.defaultGroup;
    console.log('[bipops] OpenRCT2 server ready on port ' + cfg.gamePort);

    // "!admin <password>" in chat makes the sender an admin. The message is never shown or logged.
    context.subscribe('network.chat', function (e) {
      var m = /^\s*!admin(\s+(.*))?$/.exec(e.message);
      if (!m) return;
      e.message = '';
      var id = e.player;
      if (!cfg.adminPassword) { network.sendMessage('No admin password is set for this server.', [id]); return; }
      tries[id] = (tries[id] || 0) + 1;
      if (tries[id] > 5) { network.sendMessage('Too many wrong admin passwords. Rejoin to try again.', [id]); return; }
      if ((m[2] || '').replace(/\s+$/, '') !== cfg.adminPassword) { network.sendMessage('Wrong admin password.', [id]); return; }
      network.getPlayer(id).group = 0;
      tries[id] = 0;
      network.sendMessage('You are now an admin of this server.', [id]);
      console.log('[bipops] A player was made admin');
    });
    context.subscribe('network.leave', function (e) { delete tries[e.player]; });
  }
});
