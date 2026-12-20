// Emscripten IDBFS ↔ Tsumigeya 沙盒 saveDirectory 双向存档桥接（Ren'Py / Godot WASM）。
(function () {
  'use strict';
  if (window.__TSUMIGEYA_WASM_SAVE_BRIDGE__) return;
  window.__TSUMIGEYA_WASM_SAVE_BRIDGE__ = true;

  var token = window.__TSUMIGEYA_TOKEN__ || '';
  if (!token || typeof indexedDB === 'undefined') return;

  var SAVE_PREFIXES = [
    '/home/web_user/.renpy/',
    '/game/saves/',
    '/userfs/',
    '/saves/'
  ];

  function extractRelativeSavePath(key) {
    if (typeof key !== 'string') return null;
    for (var i = 0; i < SAVE_PREFIXES.length; i++) {
      var prefix = SAVE_PREFIXES[i];
      if (key.indexOf(prefix) === 0 && key.length > prefix.length) {
        var rel = key.slice(prefix.length).replace(/^\/+/, '');
        if (!rel || rel.indexOf('..') !== -1 || rel.indexOf('\\') !== -1) return null;
        return { prefix: prefix, rel: rel };
      }
    }
    return null;
  }

  function encodePathSegments(rel) {
    return rel.split('/').map(encodeURIComponent).join('/');
  }

  function toUint8Array(contents) {
    if (!contents) return null;
    if (contents instanceof Uint8Array) return contents;
    if (ArrayBuffer.isView(contents)) {
      return new Uint8Array(contents.buffer, contents.byteOffset, contents.byteLength);
    }
    if (contents instanceof ArrayBuffer) return new Uint8Array(contents);
    return null;
  }

  var pendingWrites = new Map();
  var pendingDeletes = new Set();
  var flushTimer = null;

  function scheduleFlush() {
    if (flushTimer) return;
    flushTimer = setTimeout(function () {
      flushTimer = null;
      flushPending();
    }, 350);
  }

  function flushPending() {
    if (pendingWrites.size === 0 && pendingDeletes.size === 0) return;

    pendingWrites.forEach(function (bytes, rel) {
      pendingWrites.delete(rel);
      fetch('/__tsumigeya__/wasm-save/file/' + encodePathSegments(rel), {
        method: 'PUT',
        headers: {
          'X-Tsumigeya-Token': token,
          'Content-Type': 'application/octet-stream'
        },
        body: bytes,
        keepalive: true
      }).catch(function () {});
    });

    pendingDeletes.forEach(function (rel) {
      pendingDeletes.delete(rel);
      fetch('/__tsumigeya__/wasm-save/file/' + encodePathSegments(rel), {
        method: 'DELETE',
        headers: { 'X-Tsumigeya-Token': token },
        keepalive: true
      }).catch(function () {});
    });
  }

  function syncDiskIntoStore(db, mountPrefix) {
    if (!db || !db.objectStoreNames || !db.objectStoreNames.contains('FILE_DATA')) return;
    fetch('/__tsumigeya__/wasm-save/list', {
      headers: { 'X-Tsumigeya-Token': token }
    })
      .then(function (r) { return r.ok ? r.json() : []; })
      .then(function (entries) {
        if (!Array.isArray(entries) || entries.length === 0) return;
        entries.forEach(function (item) {
          if (!item || typeof item.path !== 'string') return;
          var key = mountPrefix + item.path;
          var diskMtime = typeof item.mtime === 'number' ? item.mtime * 1000 : 0;
          try {
            var tx = db.transaction(['FILE_DATA'], 'readonly');
            var req = tx.objectStore('FILE_DATA').get(key);
            req.onsuccess = function () {
              var existing = req.result;
              var existingTime = existing && existing.timestamp ? new Date(existing.timestamp).getTime() : 0;
              if (existing && existingTime >= diskMtime - 1000) return;

              fetch('/__tsumigeya__/wasm-save/file/' + encodePathSegments(item.path), {
                headers: { 'X-Tsumigeya-Token': token }
              })
                .then(function (r) { return r.ok ? r.arrayBuffer() : null; })
                .then(function (buf) {
                  if (!buf) return;
                  try {
                    var wtx = db.transaction(['FILE_DATA'], 'readwrite');
                    wtx.objectStore('FILE_DATA').put({
                      timestamp: new Date(diskMtime || Date.now()),
                      mode: 33206,
                      contents: new Uint8Array(buf)
                    }, key);
                  } catch (_) {}
                })
                .catch(function () {});
            };
          } catch (_) {}
        });
      })
      .catch(function () {});
  }

  var origPut = IDBObjectStore.prototype.put;
  IDBObjectStore.prototype.put = function (value, key) {
    try {
      if (this.name === 'FILE_DATA' && value && value.contents) {
        var parsed = extractRelativeSavePath(key);
        if (parsed) {
          var bytes = toUint8Array(value.contents);
          if (bytes) {
            pendingDeletes.delete(parsed.rel);
            pendingWrites.set(parsed.rel, bytes.slice());
            scheduleFlush();
          }
        }
      }
    } catch (_) {}
    return origPut.apply(this, arguments);
  };

  var origDelete = IDBObjectStore.prototype.delete;
  IDBObjectStore.prototype.delete = function (key) {
    try {
      if (this.name === 'FILE_DATA') {
        var parsed = extractRelativeSavePath(key);
        if (parsed) {
          pendingWrites.delete(parsed.rel);
          pendingDeletes.add(parsed.rel);
          scheduleFlush();
        }
      }
    } catch (_) {}
    return origDelete.apply(this, arguments);
  };

  var origOpen = indexedDB.open.bind(indexedDB);
  var syncedDatabases = new Set();
  indexedDB.open = function (name, version) {
    var req = arguments.length >= 2 ? origOpen(name, version) : origOpen(name);
    if (typeof name === 'string') {
      var mountPrefix = null;
      for (var i = 0; i < SAVE_PREFIXES.length; i++) {
        if (name === SAVE_PREFIXES[i].replace(/\/$/, '') || name.indexOf(SAVE_PREFIXES[i]) === 0) {
          mountPrefix = SAVE_PREFIXES[i];
          break;
        }
      }
      if (mountPrefix && !syncedDatabases.has(name)) {
        syncedDatabases.add(name);
        req.addEventListener('success', function () {
          try { syncDiskIntoStore(req.result, mountPrefix); } catch (_) {}
        });
      }
    }
    return req;
  };

  window.addEventListener('pagehide', flushPending);
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'hidden') flushPending();
  });
  window.__tsumigeyaFlushWasmSaves = flushPending;
})();
