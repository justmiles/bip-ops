// BipOps: turn a loaded park into an empty starting park. Runs only in single player
// (openrct2-cli <park> --headless) from a throwaway user-data dir, never on the server.
registerPlugin({
  name: 'bipops-newpark', version: '1.0', authors: ['BipOps'], type: 'local', licence: 'MIT', targetApiVersion: 100,
  main: function () {
    if (network.mode !== 'none') return;
    var SIZE = 130, MIN = 5, E = Math.floor(SIZE / 2), ENT_Y = 4, H = 14, failed = false;
    function log(s) { console.log('BIPOPS-GEN ' + s); }
    function act(name, args) {
      context.executeAction(name, args, function (res) {
        if (res && res.error) { failed = true; log(name + ' error ' + res.error + ' ' + (res.errorTitle || '') + ' ' + (res.errorMessage || '')); }
      });
    }
    function pick(type, want) {
      var all = objectManager.getAllObjects(type);
      for (var i = 0; i < all.length; i++) if (all[i].identifier.indexOf(want) >= 0) return all[i].index;
      return all.length ? all[0].index : 0;
    }
    var steps = [];
    map.rides.forEach(function (r) { steps.push(function () { act('ridedemolish', { ride: r.id, modifyType: 0 }); }); });
    steps.push(function () {
      ['guest', 'staff', 'balloon', 'duck', 'litter', 'money_effect', 'crashed_vehicle_particle'].forEach(function (t) {
        map.getAllEntities(t).forEach(function (e) { e.remove(); });
      });
      // Shrinking the map first removes the old park's guest spawns (out-of-range tiles are
      // cleared, spawns included); the plugin API cannot list them.
      act('mapchangesize', { targetSizeX: MIN, targetSizeY: MIN, shiftX: 0, shiftY: 0 });
    });
    steps.push(function () {
      act('mapchangesize', { targetSizeX: SIZE, targetSizeY: SIZE, shiftX: 0, shiftY: 0 });
    });
    steps.push(function () {
      var grass = pick('terrain_surface', 'grass'), rock = pick('terrain_edge', 'rock');
      for (var x = 0; x < map.size.x; x++) for (var y = 0; y < map.size.y; y++) {
        var tile = map.getTile(x, y);
        for (var i = tile.numElements - 1; i >= 0; i--) if (tile.getElement(i).type !== 'surface') tile.removeElement(i);
        var s = tile.getElement(0);
        s.baseHeight = H; s.clearanceHeight = H; s.slope = 0; s.waterHeight = 0;
        s.surfaceStyle = grass; s.edgeStyle = rock; s.grassLength = 0;
        // 0x02 = land owned (OwnershipFlag::landOwned in OpenRCT2 0.5).
        s.ownership = (x > 0 && y > ENT_Y && x < map.size.x - 1 && y < map.size.y - 1) ? 0x02 : 0;
      }
      act('cheatset', { type: 0, param1: 1, param2: 0 });
    });
    var path = pick('footpath_surface', 'tarmac'), rail = pick('footpath_railings', 'wood');
    // Path from the map edge to the entrance, and two tiles inside: guests only walk through
    // an entrance that has a path on both sides.
    [1, 2, 3, ENT_Y + 1, ENT_Y + 2].forEach(function (py) {
      steps.push(function () {
        act('footpathplace', { x: E * 32, y: py * 32, z: H * 8, direction: 0xFF, object: path, railingsObject: rail, slopeType: 0, slopeDirection: 0, constructFlags: 0 });
      });
    });
    steps.push(function () {
      act('parkentranceplace', { x: E * 32, y: ENT_Y * 32, z: H * 8, direction: 1, footpathSurfaceObject: path,
        entranceObject: pick('park_entrance', 'pkent'), footpathTypeIsLegacy: false });
    });
    steps.push(function () { act('peepspawnplace', { x: E * 32 + 16, y: 32 + 16, z: H * 8, direction: 3 }); });
    steps.push(function () {
      act('cheatset', { type: 0, param1: 0, param2: 0 });
      act('parksetdate', { year: 1, month: 0, day: 1 });
      park.setFlag('noMoney', true);
      park.setFlag('open', true);
      park.name = 'BipOps Park';
      scenario.name = 'BipOps Park';
      scenario.details = 'An empty park for building together.';
      scenario.objective.type = 'haveFun';
      scenario.status = 'inProgress';
      park.messages = [];
    });
    steps.push(function () {
      log('map=' + map.size.x + 'x' + map.size.y + ' rides=' + map.numRides + ' guests=' + map.getAllEntities('guest').length);
      if (failed) { log('failed'); return; }
      context.saveGame({ filename: 'bipops-new' });
      log('done');
    });
    var sub = context.subscribe('interval.tick', function () {
      var f = steps.shift();
      if (!f) { sub.dispose(); return; }
      try { f(); } catch (e) { failed = true; log('failed ' + e); steps = []; }
    });
  }
});
