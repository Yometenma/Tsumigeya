(function () {
    'use strict';
    var assist = window.TsumigeyaAssist;
    if (!assist) return;

    var locks = Object.create(null);
    var scanned = null;
    var api = assist.cheats = { generation: 0 };

    // MARK: - 安全变速（缩放 performance.now / Date.now / rAF 时间戳）
    var origPerfNow = performance.now.bind(performance);
    var origDateNow = Date.now.bind(Date);
    var origRAF = window.requestAnimationFrame ? window.requestAnimationFrame.bind(window) : null;
    var speedRate = 1.0;
    var baseRealPerf = origPerfNow();
    var baseVirtPerf = baseRealPerf;
    var baseRealDate = origDateNow();
    var baseVirtDate = baseRealDate;

    function virtualPerfNow() {
        return baseVirtPerf + (origPerfNow() - baseRealPerf) * speedRate;
    }
    function virtualDateNow() {
        return Math.floor(baseVirtDate + (origDateNow() - baseRealDate) * speedRate);
    }

    try {
        performance.now = virtualPerfNow;
        Date.now = virtualDateNow;
        if (origRAF) {
            window.requestAnimationFrame = function (cb) {
                return origRAF(function () {
                    return cb(virtualPerfNow());
                });
            };
        }
    } catch (_) {}

    api.getSpeed = function () { return speedRate; };
    api.setSpeed = function (rate) {
        var r = Number(rate);
        if (!isFinite(r) || r < 0.25 || r > 10) throw Error('倍率需在 0.25 到 10 之间。');
        baseVirtPerf = virtualPerfNow();
        baseRealPerf = origPerfNow();
        baseVirtDate = virtualDateNow();
        baseRealDate = origDateNow();
        speedRate = r;
        return speedRate;
    };

    // MARK: - 全局数值扫描与对象浏览
    var BUILTIN_KEYS = Object.create(null);
    [
        'window', 'self', 'document', 'name', 'location', 'customElements', 'history',
        'navigation', 'locationbar', 'menubar', 'personalbar', 'scrollbars', 'statusbar',
        'toolbar', 'status', 'closed', 'frames', 'length', 'top', 'opener', 'parent',
        'frameElement', 'navigator', 'origin', 'external', 'screen', 'innerWidth',
        'innerHeight', 'scrollX', 'pageXOffset', 'scrollY', 'pageYOffset', 'visualViewport',
        'screenX', 'screenY', 'outerWidth', 'outerHeight', 'devicePixelRatio', 'clientInformation',
        'screenLeft', 'screenTop', 'styleMedia', 'performance', 'crypto', 'indexedDB',
        'sessionStorage', 'localStorage', 'caches', 'console', 'TsumigeyaAssist', 'nw', 'require',
        'process', 'Buffer', 'global', 'chrome', 'webkit', 'speechSynthesis', 'scheduler'
    ].forEach(function (k) { BUILTIN_KEYS[k] = true; });

    function safeKey(k) {
        return k !== '__proto__' && k !== 'constructor' && k !== 'prototype' && k.indexOf('.') < 0;
    }

    function isScalar(v) {
        return typeof v === 'boolean'
            || (typeof v === 'number' && isFinite(v) && Math.abs(v) <= 1e12)
            || (typeof v === 'string' && v.length <= 2048);
    }

    function isNodeLike(v) {
        if (!v || typeof v !== 'object') return false;
        if (typeof Node === 'function' && v instanceof Node) return true;
        if (v === window || v === document) return true;
        if (typeof v.nodeType === 'number' && typeof v.nodeName === 'string') return true;
        return false;
    }

    api.listNumbers = function (maxCount) {
        var limit = maxCount || 6000;
        var results = [];
        var seen = typeof WeakSet === 'function' ? new WeakSet() : null;

        function visit(obj, prefix, depth) {
            if (!obj || typeof obj !== 'object' || depth > 3 || results.length >= limit) return;
            if (isNodeLike(obj)) return;
            if (seen) {
                if (seen.has(obj)) return;
                seen.add(obj);
            }
            var keys;
            try { keys = Object.keys(obj); } catch (_) { return; }
            for (var i = 0; i < keys.length && results.length < limit; i++) {
                var k = keys[i];
                if (!safeKey(k)) continue;
                if (depth === 0 && (BUILTIN_KEYS[k] || k.indexOf('on') === 0 || k.indexOf('webkit') === 0)) continue;
                var desc;
                try { desc = Object.getOwnPropertyDescriptor(obj, k); } catch (_) { continue; }
                if (!desc || !Object.prototype.hasOwnProperty.call(desc, 'value')) continue;
                var val = desc.value;
                var path = prefix ? (prefix + '.' + k) : k;
                if (typeof val === 'number' && isFinite(val) && Math.abs(val) <= 1e12) {
                    results.push({
                        key: path,
                        name: path,
                        value: val,
                        locked: Object.prototype.hasOwnProperty.call(locks, path)
                    });
                } else if (val && typeof val === 'object' && depth < 3) {
                    if (Array.isArray(val) && val.length > 64) continue;
                    visit(val, path, depth + 1);
                }
            }
        }
        visit(window, '', 0);
        return results;
    };

    function resolvePath(path) {
        var clean = String(path || '').trim();
        if (!clean) throw Error('路径不能为空。');
        var parts = clean.split('.');
        if (!parts.every(safeKey)) throw Error('路径包含不安全键名。');
        var obj = window;
        for (var i = 0; i < parts.length - 1; i++) {
            obj = obj[parts[i]];
            if (obj === null || obj === undefined || typeof obj !== 'object') {
                throw Error('无法访问路径：' + parts.slice(0, i + 1).join('.'));
            }
        }
        return { parent: obj, prop: parts[parts.length - 1] };
    }

    api.inspect = function (path) {
        var clean = String(path || '').trim();
        var target = window;
        if (clean) {
            var resolved = resolvePath(clean);
            target = resolved.parent[resolved.prop];
        }
        if (target === null || target === undefined || typeof target !== 'object') {
            return [{ key: clean, value: target, type: typeof target, editable: isScalar(target) }];
        }
        var keys = Object.keys(target).filter(function (k) {
            return safeKey(k) && (clean !== '' || (!BUILTIN_KEYS[k] && k.indexOf('on') !== 0));
        }).slice(0, 300);
        return keys.map(function (k) {
            var v;
            try { v = target[k]; } catch (_) { v = '[不可读]'; }
            var full = clean ? (clean + '.' + k) : k;
            return {
                key: full,
                label: k,
                value: isScalar(v) ? v : (Array.isArray(v) ? '[Array(' + v.length + ')]' : '[' + typeof v + ']'),
                type: typeof v,
                editable: isScalar(v),
                expandable: !!(v && typeof v === 'object' && !isNodeLike(v))
            };
        });
    };

    api.set = function (path, value) {
        var resolved = resolvePath(path);
        var current = resolved.parent[resolved.prop];
        if (!isScalar(value)) throw Error('仅支持数字、布尔值或短文本。');
        if (current !== undefined && typeof current !== typeof value) {
            throw Error('目标类型与原值不一致。');
        }
        resolved.parent[resolved.prop] = value;
        delete locks[path];
    };

    api.lock = function (path, value) {
        api.set(path, value);
        locks[path] = value;
    };

    api.unlock = function (path) {
        delete locks[path];
    };

    api.reset = function () {
        locks = Object.create(null);
        scanned = null;
        api.generation++;
    };

    api.scan = function (mode, value) {
        var rows = api.listNumbers();
        if (mode === 'unknown' || mode === 'exact') {
            scanned = rows.filter(function (r) { return mode === 'unknown' || r.value === value; });
        } else {
            if (!scanned) throw Error('请先建立数值搜索范围。');
            var tests = {
                changed: function (a, b) { return a !== b; },
                unchanged: function (a, b) { return a === b; },
                increased: function (a, b) { return a > b; },
                decreased: function (a, b) { return a < b; }
            };
            if (!tests[mode]) throw Error('搜索方式无效。');
            var map = Object.create(null);
            rows.forEach(function (r) { map[r.key] = r; });
            scanned = scanned.map(function (old) {
                var cur = map[old.key];
                return cur && tests[mode](cur.value, old.value) ? cur : null;
            }).filter(Boolean);
        }
        return scanned;
    };

    // MARK: - localStorage 编辑
    api.listStorage = function () {
        var items = [];
        try {
            for (var i = 0; i < localStorage.length; i++) {
                var k = localStorage.key(i);
                var v = localStorage.getItem(k) || '';
                items.push({ key: k, value: v, length: v.length });
            }
        } catch (_) {}
        return items.sort(function (a, b) { return a.key.localeCompare(b.key); });
    };

    api.setStorage = function (key, value) {
        if (!key) throw Error('键名不能为空。');
        localStorage.setItem(key, String(value));
    };

    api.removeStorage = function (key) {
        localStorage.removeItem(key);
    };

    setInterval(function () {
        Object.keys(locks).forEach(function (path) {
            try {
                var resolved = resolvePath(path);
                resolved.parent[resolved.prop] = locks[path];
            } catch (_) {
                delete locks[path];
            }
        });
    }, 250);
}());
