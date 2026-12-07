(function () {
    'use strict';
    var bridge = window.TsumigeyaIOSBridge;
    if (!bridge || !bridge.token) return;

    var inFlight = false;
    bridge.syncMissing = function (texts, onDictionary) {
        if (inFlight || !Array.isArray(texts) || !texts.length) return;
        inFlight = true;
        fetch('/__tsumigeya__/assist/missing', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Tsumigeya-Token': bridge.token
            },
            body: JSON.stringify(texts.slice(0, 60))
        }).then(function (res) {
            return res.ok ? res.json() : null;
        }).then(function (dict) {
            if (dict && typeof dict === 'object' && typeof onDictionary === 'function') {
                onDictionary(dict);
            }
        }).catch(function () {
            // 网络或翻译服务暂时不可用时静默重试，不阻断游戏画面。
        }).finally(function () {
            inFlight = false;
        });
    };
}());
