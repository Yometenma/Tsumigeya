(function () {
    'use strict';
    if (window.__tsumigeyaTouch) return;

    function fireKey(type, key, code, keyCode, shiftKey) {
        var ev = new KeyboardEvent(type, {
            key: key,
            code: code,
            keyCode: keyCode,
            which: keyCode,
            shiftKey: !!shiftKey,
            bubbles: true,
            cancelable: true
        });
        Object.defineProperty(ev, 'keyCode', { get: function () { return keyCode; } });
        Object.defineProperty(ev, 'which', { get: function () { return keyCode; } });
        window.dispatchEvent(ev);
        document.dispatchEvent(ev);
        var canvas = document.querySelector('canvas');
        if (canvas) canvas.dispatchEvent(ev);
    }

    function requestNativeClose() {
        try {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.tsumigeyaClose) {
                window.webkit.messageHandlers.tsumigeyaClose.postMessage('exit');
            }
        } catch (_) {}
    }

    window.close = function () {
        requestNativeClose();
    };

    function hookSceneManagerExit() {
        if (typeof window.SceneManager === 'undefined') return false;
        var SM = window.SceneManager;
        if (SM.__tsumigeyaExitHooked) return true;
        SM.__tsumigeyaExitHooked = true;
        if (typeof SM.exit === 'function') {
            var origExit = SM.exit;
            SM.exit = function () {
                try { origExit.apply(this, arguments); } catch (_) {}
                requestNativeClose();
            };
        }
        if (typeof SM.terminate === 'function') {
            var origTerminate = SM.terminate;
            SM.terminate = function () {
                try { origTerminate.apply(this, arguments); } catch (_) {}
                requestNativeClose();
            };
        }
        return true;
    }
    if (!hookSceneManagerExit()) {
        var exitTimer = setInterval(function () {
            if (hookSceneManagerExit()) clearInterval(exitTimer);
        }, 120);
    }

    window.__tsumigeyaTouch = {
        keyDown: function (key, code, keyCode) {
            fireKey('keydown', key, code, keyCode, false);
        },
        keyUp: function (key, code, keyCode) {
            fireKey('keyup', key, code, keyCode, false);
        },
        toggleAssist: function () {
            fireKey('keydown', 'F8', 'F8', 119, true);
            fireKey('keyup', 'F8', 'F8', 119, true);
        },
        applyDisplay: function (mode, scale) {
            var styleId = 'tsumigeya-ios-display-style';
            var style = document.getElementById(styleId);
            if (!style) {
                style = document.createElement('style');
                style.id = styleId;
                document.head.appendChild(style);
            }
            var s = (typeof scale === 'number' && scale >= 0.5 && scale <= 1.5) ? scale : 1.0;
            var rules = [];
            if (mode === 'fill') {
                rules.push('canvas, #GameCanvas, #gameCanvas { width: 100vw !important; height: 100vh !important; max-width: none !important; max-height: none !important; object-fit: fill !important; transform: scale(' + s + ') !important; transform-origin: center center !important; }');
                rules.push('#tyrano_base { transform-origin: center center !important; }');
            } else if (mode === 'pixel') {
                rules.push('canvas, #GameCanvas, #gameCanvas { image-rendering: pixelated !important; transform: scale(' + s + ') !important; transform-origin: center center !important; }');
            } else {
                rules.push('canvas, #GameCanvas, #gameCanvas { image-rendering: auto; transform: scale(' + s + ') !important; transform-origin: center center !important; }');
            }
            style.textContent = rules.join('\n');

            if (typeof window.Graphics !== 'undefined') {
                try {
                    if (typeof Graphics._stretchEnabled !== 'undefined') {
                        Graphics._stretchEnabled = (mode !== 'pixel');
                    }
                    if (typeof Graphics._updateAllElements === 'function') {
                        Graphics._updateAllElements();
                    }
                } catch (_) {}
            }
        }
    };
}());
