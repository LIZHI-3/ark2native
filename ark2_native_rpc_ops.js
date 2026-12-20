// ARK2 native RPC + command discovery for h5frida (Frida 15.x, arm64 iOS).
// Load from H5GG's h5frida test page or paste into Frida CLI.
// It calls FunctionCall methods already present in the working dylib and hooks
// FunctionCall::ProcessEventCall to discover the game's RPC/console commands.
(function () {
  var MODULE_RE = /最新|免卡密|界面优化|修复版/;
  var OFF_SUICIDE = 0x1f178;
  var OFF_EXEC_CMD = 0x1e5fc;
  var OFF_FC_SLOT = 0x606b80;
  var OFF_FC_INSTANCE = 0x5f0828;

  var OFF = {
    revive: 0x1d6a0, unlockNotes: 0x1ccb8,
    stealAimedDino: 0x1fdc0, pickupAimedStructure: 0x20114, destroyAimedStructure: 0x20188,
    requestImplant: 0x1c190, unclaimDino: 0x1c2e4,
    pickupStructure: 0x1fe34, destroyStructure: 0x1ffa4,
    teleportPlayer: 0x1eaf0, bedTeleport: 0x1ac00,
    openInventory: 0x1fc7c, stealItems: 0x1a960, transferItems: 0x1aab0,
    requestDino: 0x1c030, relog: 0x1d9cc, dropItems: 0x1c444,
    requestItems: 0x1bc40, whistleAggro: 0x1d898, oneClickPVE: 0x1d190,
    goWhitePlatform: 0x1d404, unclaimEnemyMultiseat: 0x1f614, mountClosestBallista: 0x1f2ac
  };
  var OFF_CLAIM_HELPER = 0x41c9c;
  var OFF_PROCESS_EVENT = 0x1a758;
  var OFF_GET_CONTROLLER = 0x22d40;
  var OFF_GAMEUTILS_INSTANCE = 0x5f61f8;
  var OFF_SERVER_RESURRECT = 0x305d50;

  var discoveredEvents = {};
  var discoveredOrder = [];
  var sentCommands = [];
  var hookInstalled = false;
  var hookError = "";

  function findModule() {
    var mods = Process.enumerateModules ? Process.enumerateModules() : Process.enumerateModulesSync();
    for (var i = 0; i < mods.length; i++) {
      var m = mods[i];
      if (MODULE_RE.test(m.name) || MODULE_RE.test(m.path)) return m;
    }
    throw new Error("未找到 ARK2 原生 dylib；已加载模块: " + mods.map(function (m) { return m.name; }).join(", "));
  }
  function checkBytes(base, off, expected) {
    var got = Array.from(new Uint8Array(base.add(off).readByteArray(expected.length)));
    if (got.join(",") !== expected.join(",")) throw new Error("dylib 版本不匹配 @" + off.toString(16) + " got=" + got.join(","));
  }
  function functionCallInstance(base) {
    var mod = findModule(), slot = base.add(OFF_FC_SLOT).readPointer();
    if (slot.isNull() || slot.compare(base) < 0 || slot.compare(base.add(mod.size)) >= 0) return base.add(OFF_FC_INSTANCE);
    return slot;
  }
  function makeStdString(s) {
    var data = Memory.allocUtf8String(s), obj = Memory.alloc(24);
    obj.writePointer(data);
    obj.add(8).writeU64(s.length);
    obj.add(16).writeU64((s.length + 1) | 1);
    return obj;
  }
  function execCmd(cmd) {
    var m = findModule(), base = m.base;
    checkBytes(base, OFF_EXEC_CMD, [0xfc, 0xe5, 0x01, 0xd1]);
    new NativeFunction(base.add(OFF_EXEC_CMD), "void", ["pointer", "pointer"])(functionCallInstance(base), makeStdString(cmd));
    sentCommands.push({ t: Date.now(), cmd: String(cmd) });
    if (sentCommands.length > 80) sentCommands.shift();
    return cmd;
  }
  function callVoid(base, off) {
    new NativeFunction(base.add(off), "void", ["pointer"])(functionCallInstance(base));
  }
  function callPtr(base, off, ptr) {
    new NativeFunction(base.add(off), "void", ["pointer", "pointer"])(functionCallInstance(base), ptr);
  }
  function callU64(base, off, value) {
    new NativeFunction(base.add(off), "void", ["pointer", "uint64"])(functionCallInstance(base), value);
  }
  function toStringArg(x) {
    var s = String(x == null ? "" : x).replace(/^\s+|\s+$/g, "");
    if (!s) return null;
    if (/^0x[0-9a-f]+$/i.test(s)) return ptr(s);
    if (/^[0-9]+$/.test(s)) {
      // decimal pointer string: split into hi/lo to avoid float precision loss
      var big = new UInt64(s);
      return ptr(big);
    }
    return null;
  }
  function readWideName(p) {
    try {
      var out = "";
      for (var i = 0; i < 80; i++) {
        var c = p.add(i * 4).readU32();
        if (c === 0) break;
        if (c < 32 || c > 126) return "";
        out += String.fromCharCode(c);
      }
      return out;
    } catch (e) { return ""; }
  }
  function installDiscoveryHook() {
    if (hookInstalled) return true;
    try {
      var m = findModule(), base = m.base;
      Interceptor.attach(base.add(OFF_PROCESS_EVENT), {
        onEnter: function (args) {
          try {
            var name = readWideName(args[2]);
            if (!name || name.length < 3) return;
            if (!/^(Server|Flag|Admin|Cheat|Console|Add|Set|Kill|Give|Unlock|Teleport|Summon|Destroy|Exec|Request|Player|Dino|Tribe)/i.test(name)) return;
            if (!discoveredEvents[name]) { discoveredEvents[name] = 0; discoveredOrder.push(name); }
            discoveredEvents[name]++;
          } catch (eHook) {}
        }
      });
      hookInstalled = true;
      return true;
    } catch (e) {
      hookError = String(e);
      return false;
    }
  }

  rpc.exports = {
    ping: function () {
      try {
        var m = findModule(), base = m.base;
        checkBytes(base, OFF_SUICIDE, [0xff, 0xc3, 0x01, 0xd1]);
        checkBytes(base, OFF_EXEC_CMD, [0xfc, 0xe5, 0x01, 0xd1]);
        var hooked = installDiscoveryHook();
        return "module=" + m.name + " base=" + base + " size=0x" + m.size.toString(16) +
          " fc=" + functionCallInstance(base) + " hook=" + (hooked ? "on" : hookError);
      } catch (e) { return "ERROR: " + e; }
    },
    suicide: function () {
      try {
        var m = findModule(), base = m.base;
        checkBytes(base, OFF_SUICIDE, [0xff, 0xc3, 0x01, 0xd1]);
        callVoid(base, OFF_SUICIDE);
        return "ServerSuicide queued";
      } catch (e) { return "ERROR: " + e; }
    },
    teleport: function (x, y, z) {
      try {
        var nx = Number(x), ny = Number(y), nz = Number(z);
        if (!isFinite(nx) || !isFinite(ny) || !isFinite(nz)) throw new Error("坐标无效");
        return "sent: " + execCmd("SPI " + Math.round(nx) + " " + Math.round(ny) + " " + Math.round(nz) + " 0");
      } catch (e) { return "ERROR: " + e; }
    },
    consoleCommand: function (cmd) {
      try {
        if (typeof cmd !== "string" || !cmd.length) throw new Error("命令为空");
        return "sent: " + execCmd(cmd);
      } catch (e) { return "ERROR: " + e; }
    },
    ops: function (action, arg) {
      try {
        var a = String(action || "").toLowerCase();
        var m = findModule(), base = m.base;
        checkBytes(base, OFF_SUICIDE, [0xff, 0xc3, 0x01, 0xd1]);
        var p = toStringArg(arg);
        if (a === "revive") { callVoid(base, OFF.revive); return "queued: ReviveDinosaur (HUD target)"; }
        if (a === "unlocknotes" || a === "unlockallnotes") { callVoid(base, OFF.unlockNotes); return "queued: UnlockAllNotes"; }
        if (a === "stealaimeddino") { callVoid(base, OFF.stealAimedDino); return "queued: StealAimedDino"; }
        if (a === "pickupaimedstructure") { callVoid(base, OFF.pickupAimedStructure); return "queued: PickupAimedStructure"; }
        if (a === "destroyaimedstructure") { callVoid(base, OFF.destroyAimedStructure); return "queued: DestroyAimedStructure"; }
        if (a === "unclaimenemymultiseat") { callVoid(base, OFF.unclaimEnemyMultiseat); return "queued: UnclaimEnemyMultiseatDinos"; }
        if (a === "dropitems") { callVoid(base, OFF.dropItems); return "queued: DropItems"; }
        if (a === "requestitems") { callVoid(base, OFF.requestItems); return "queued: RequestItems"; }
        if (a === "whistleaggro") { callVoid(base, OFF.whistleAggro); return "queued: WhistleAggressive"; }
        if (a === "oneclickpve") { callVoid(base, OFF.oneClickPVE); return "queued: OneClickPVE"; }
        if (a === "gowhiteplatform") { callVoid(base, OFF.goWhitePlatform); return "queued: GoToWhitePlatform"; }
        if (a === "mountclosestballista") { callVoid(base, OFF.mountClosestBallista); return "queued: MountClosestBallista"; }
        if (a === "relog") { callVoid(base, OFF.relog); return "queued: Relog"; }
        if (a === "requestimplant") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.requestImplant, p); return "queued: RequestImplant @0x" + p.toString(16); }
        if (a === "unclaimdino") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.unclaimDino, p); return "queued: UnclaimDino @0x" + p.toString(16); }
        if (a === "claimdino") { if (!p) throw new Error("actor 无效"); new NativeFunction(base.add(OFF_CLAIM_HELPER), "void", ["pointer"])(p); return "sent: ClaimDino @0x" + p.toString(16); }
        if (a === "destroystructure") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.destroyStructure, p); return "queued: DestroyStructure @0x" + p.toString(16); }
        if (a === "pickupstructure") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.pickupStructure, p); return "queued: PickupStructure @0x" + p.toString(16); }
        if (a === "openinventory") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.openInventory, p); return "queued: OpenInventory @0x" + p.toString(16); }
        if (a === "stealitems") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.stealItems, p); return "queued: StealItems @0x" + p.toString(16); }
        if (a === "transferitems") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.transferItems, p); return "queued: TransferItems @0x" + p.toString(16); }
        if (a === "requestdino") { if (!p) throw new Error("actor 无效"); callPtr(base, OFF.requestDino, p); return "queued: RequestDino @0x" + p.toString(16); }
        if (a === "teleporttoplayer") { if (!p) throw new Error("actor 无效"); callU64(base, OFF.teleportPlayer, p); return "sent: ServerTeleportToPlayerLocation @0x" + p.toString(16); }
        if (a === "bedteleport") { if (!p) throw new Error("bed id 无效"); new NativeFunction(base.add(OFF.bedTeleport), "void", ["pointer", "int"])(functionCallInstance(base), p.toInt32()); return "queued: BedTeleport " + p.toInt32(); }
        if (a === "reviveactor") {
          if (!p) throw new Error("actor 无效");
          var dinoId = p.add(0xae0).readS32();
          if (!dinoId) throw new Error("DinoID 为 0");
          var gu = base.add(OFF_GAMEUTILS_INSTANCE).readPointer();
          if (gu.isNull()) throw new Error("GameUtils 实例为空");
          var controller = new NativeFunction(base.add(OFF_GET_CONTROLLER), "pointer", ["pointer"])(gu);
          if (controller.isNull()) throw new Error("controller 为空（不在游戏中）");
          var idBuf = Memory.alloc(4); idBuf.writeS32(dinoId);
          new NativeFunction(base.add(OFF_PROCESS_EVENT), "void", ["pointer", "pointer", "pointer", "pointer"])(
            functionCallInstance(base), controller, base.add(OFF_SERVER_RESURRECT), idBuf);
          return "sent: ServerResurrectDino id=" + dinoId + " (actor=0x" + p.toString(16) + ")";
        }
        return "ERROR: unknown action '" + action + "'";
      } catch (e) { return "ERROR: " + e; }
    },
    discoveredCommands: function () {
      try {
        var r = installDiscoveryHook();
        var events = discoveredOrder.map(function (n) { return { name: n, count: discoveredEvents[n] }; });
        return JSON.stringify({ ok: r, hookError: hookError, events: events, sentCommands: sentCommands.slice(-20) });
      } catch (e) { return JSON.stringify({ ok: false, hookError: String(e), events: [], sentCommands: sentCommands }); }
    },
    clearDiscoveredCommands: function () {
      discoveredEvents = {}; discoveredOrder = []; sentCommands = [];
      return "cleared";
    }
  };
})();
