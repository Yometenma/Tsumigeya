(function () {
    'use strict';
    if (window.__tsumigeyaSaveBridgeInstalled) return;
    window.__tsumigeyaSaveBridgeInstalled = true;

    var TOKEN = window.__TSUMIGEYA_TOKEN__ || '';
    if (!TOKEN) return;

    function apiURL(name) {
        return '/__tsumigeya__/save/' + encodeURIComponent(name);
    }

    function syncGetText(name) {
        var xhr = new XMLHttpRequest();
        xhr.open('GET', apiURL(name), false);
        xhr.setRequestHeader('X-Tsumigeya-Token', TOKEN);
        xhr.send();
        if (xhr.status === 200) return xhr.responseText;
        return null;
    }

    function syncPutText(name, text) {
        var xhr = new XMLHttpRequest();
        xhr.open('PUT', apiURL(name), false);
        xhr.setRequestHeader('X-Tsumigeya-Token', TOKEN);
        xhr.setRequestHeader('Content-Type', 'application/octet-stream');
        xhr.send(text);
        if (xhr.status < 200 || xhr.status >= 300) {
            throw new Error('Save failed: HTTP ' + xhr.status);
        }
    }

    function syncDelete(name) {
        var xhr = new XMLHttpRequest();
        xhr.open('DELETE', apiURL(name), false);
        xhr.setRequestHeader('X-Tsumigeya-Token', TOKEN);
        xhr.send();
    }

    function mvFileName(savefileId) {
        if (savefileId < 0) return 'config.rpgsave';
        if (savefileId === 0) return 'global.rpgsave';
        return 'file' + savefileId + '.rpgsave';
    }

    function hookStorageManager() {
        if (typeof window.StorageManager === 'undefined') return false;
        var SM = window.StorageManager;
        if (SM.__tsumigeyaBridged) return true;
        SM.__tsumigeyaBridged = true;

        // RPG Maker MZ（Promise 异步存档 API）
        if (typeof SM.saveZip === 'function' && typeof SM.loadZip === 'function') {
            SM.isLocalMode = function () { return true; };
            SM.saveZip = function (saveName, zip) {
                var fileName = saveName + '.rmmzsave';
                return fetch(apiURL(fileName), {
                    method: 'PUT',
                    headers: {
                        'X-Tsumigeya-Token': TOKEN,
                        'Content-Type': 'application/octet-stream'
                    },
                    body: zip
                }).then(function (res) {
                    if (!res.ok) throw new Error('MZ save failed: HTTP ' + res.status);
                });
            };
            SM.loadZip = function (saveName) {
                var fileName = saveName + '.rmmzsave';
                return fetch(apiURL(fileName), {
                    headers: { 'X-Tsumigeya-Token': TOKEN }
                }).then(function (res) {
                    if (!res.ok) throw new Error('MZ load failed: HTTP ' + res.status);
                    return res.text();
                });
            };
            SM.exists = function (saveName) {
                return syncGetText(saveName + '.rmmzsave') !== null;
            };
            SM.remove = function (saveName) {
                syncDelete(saveName + '.rmmzsave');
            };
            return true;
        }

        // RPG Maker MV（同步存档 API）
        if (typeof SM.saveToWebStorage === 'function') {
            SM.isLocalMode = function () { return true; };
            SM.saveToLocalFile = function (savefileId, json) {
                var data = LZString.compressToBase64(json);
                syncPutText(mvFileName(savefileId), data);
            };
            SM.loadFromLocalFile = function (savefileId) {
                var data = syncGetText(mvFileName(savefileId));
                return data ? LZString.decompressFromBase64(data) : null;
            };
            SM.localFileExists = function (savefileId) {
                return syncGetText(mvFileName(savefileId)) !== null;
            };
            SM.removeLocalFile = function (savefileId) {
                syncDelete(mvFileName(savefileId));
            };
            SM.backup = function (savefileId) {
                var name = mvFileName(savefileId);
                var data = syncGetText(name);
                if (data !== null) syncPutText(name + '.bak', data);
            };
            SM.backupExists = function (savefileId) {
                return syncGetText(mvFileName(savefileId) + '.bak') !== null;
            };
            SM.cleanBackup = function (savefileId) {
                syncDelete(mvFileName(savefileId) + '.bak');
            };
            SM.restoreBackup = function (savefileId) {
                var name = mvFileName(savefileId);
                var data = syncGetText(name + '.bak');
                if (data !== null) {
                    syncPutText(name, data);
                    syncDelete(name + '.bak');
                }
            };
            return true;
        }
        return false;
    }

    if (!hookStorageManager()) {
        var timer = setInterval(function () {
            if (hookStorageManager()) clearInterval(timer);
        }, 30);
        window.addEventListener('load', function () {
            hookStorageManager();
        });
    }
}());
