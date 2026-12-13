(function () {
    'use strict';
    var assist = window.TsumigeyaAssist, dictionary = assist.read('translations.json'), targets = {}, missing = [], missingDirty = false, fs = null, directory = null, hooked = false;
    var dictionaryStat = null, opts = assist.options || {};
    function rebuildTargets() {
        targets = {};
        if (!dictionary || typeof dictionary !== 'object') return;
        var keys = Object.keys(dictionary);
        for (var i = 0; i < keys.length; i++) {
            var val = dictionary[keys[i]];
            if (typeof val === 'string' && val.length) targets[val] = true;
        }
    }
    rebuildTargets();
    var displayMode = opts.displayMode === 'original' ? 'original' : 'translated';
    var fontScale = typeof opts.fontScale === 'number' && opts.fontScale > 0 && opts.fontScale <= 1 ? opts.fontScale : 0.92;
    var fontFamily = typeof opts.fontFamily === 'string' ? opts.fontFamily.trim() : '';
    try {
        fs = require('fs');
        directory = assist.base.indexOf('file:') === 0 ? require('url').fileURLToPath(assist.base) : require('path').join(nw.App.startPath, decodeURIComponent(new URL(assist.base).pathname));
        if (fs.lstatSync(directory).isSymbolicLink()) throw Error('辅助目录是符号链接');
    } catch (_) { fs = null; }

    function injectFontStyle() {
        if (typeof document === 'undefined' || !document.head) return;
        if (!fontFamily && fontScale === 1) return;
        var style = document.getElementById('tsumigeya-tyrano-style');
        if (!style) {
            style = document.createElement('style');
            style.id = 'tsumigeya-tyrano-style';
            document.head.appendChild(style);
        }
        var rules = [];
        if (fontFamily) rules.push('font-family:"' + fontFamily.replace(/"/g, '') + '","PingFang SC","Hiragino Sans",sans-serif !important;');
        if (fontScale !== 1) rules.push('line-height:1.45;');
        style.textContent = '.message_inner,.glink_button,.tyrano_button{' + rules.join('') + '}';
    }
    injectFontStyle();

    if (typeof window.addEventListener === 'function') {
        window.addEventListener('keydown', function (ev) {
            if (ev && ev.shiftKey && ev.key === 'F9') {
                displayMode = displayMode === 'original' ? 'translated' : 'original';
                if (typeof ev.preventDefault === 'function') ev.preventDefault();
            }
        });
    }

    function translate(text) {
        if (typeof text !== 'string' || displayMode === 'original') return text;
        if (Object.prototype.hasOwnProperty.call(dictionary, text) && typeof dictionary[text] === 'string') return dictionary[text];
        if (text.length && text.length <= 4096 && /[A-Za-z\u3040-\u9fff]/.test(text) && missing.indexOf(text) < 0 && !Object.prototype.hasOwnProperty.call(targets, text)) {
            missing.push(text);
            if (missing.length > 5000) missing.shift();
            missingDirty = true;
        }
        return text;
    }
    assist.translate = translate;
    function wrap(tags) {
        if (!tags) return;
        [['text', 'val'], ['glink', 'text'], ['ptext', 'text'], ['button', 'text']].forEach(function (entry) {
            var tag = tags[entry[0]]; if (!tag || typeof tag.start !== 'function' || tag.start.tsumigeyaTranslated) return;
            var start = tag.start;
            tag.start = function (parameters) {
                var kag = this.kag || (window.TYRANO && TYRANO.kag);
                if (entry[0] === 'text' && kag && kag.stat && (kag.stat.is_script || kag.stat.is_html)) return start.call(this, parameters);
                var copy = Object.assign({}, parameters);
                if (typeof copy[entry[1]] === 'string') copy[entry[1]] = translate(copy[entry[1]]);
                return start.call(this, copy);
            };
            tag.start.tsumigeyaTranslated = true;
        });
    }
    if (window.tyrano && tyrano.plugin && tyrano.plugin.kag) wrap(tyrano.plugin.kag.tag);
    function hook() {
        if (hooked || !window.TYRANO || !TYRANO.kag || !TYRANO.kag.ftag) return;
        var tags = TYRANO.kag.ftag.master_tag;
        if (!tags || !tags.text) return;
        wrap(tags); hooked = true; clearInterval(poll);
    }
    var poll = setInterval(hook, 100);
    hook();
    setInterval(function () {
        if (!fs || !directory) {
            if (missing.length && window.TsumigeyaIOSBridge && typeof window.TsumigeyaIOSBridge.syncMissing === 'function') {
                window.TsumigeyaIOSBridge.syncMissing(missing.slice(), function (next) {
                    if (next && !Array.isArray(next) && typeof next === 'object') {
                        dictionary = next;
                        rebuildTargets();
                        missing = missing.filter(function (s) { return !Object.prototype.hasOwnProperty.call(dictionary, s); });
                    }
                });
            }
            return;
        }
        try {
            var path = require('path'), names = ['translations.json', 'missing.json', 'missing.tmp'];
            if (fs.lstatSync(directory).isSymbolicLink()) return;
            if (names.some(function (n) { var p = path.join(directory, n); return fs.existsSync(p) && fs.lstatSync(p).isSymbolicLink(); })) return;
            var dictPath = path.join(directory, 'translations.json');
            var stat = fs.statSync(dictPath);
            if (!dictionaryStat || stat.mtimeMs !== dictionaryStat.mtimeMs || stat.size !== dictionaryStat.size) {
                dictionaryStat = { mtimeMs: stat.mtimeMs, size: stat.size };
                var next = JSON.parse(fs.readFileSync(dictPath, 'utf8'));
                if (next && !Array.isArray(next) && typeof next === 'object') {
                    dictionary = next;
                    rebuildTargets();
                }
                var before = missing.length;
                missing = missing.filter(function (s) { return !Object.prototype.hasOwnProperty.call(dictionary, s); });
                if (missing.length !== before) missingDirty = true;
            }
            if (missingDirty) {
                fs.writeFileSync(path.join(directory, 'missing.tmp'), JSON.stringify(missing));
                fs.renameSync(path.join(directory, 'missing.tmp'), path.join(directory, 'missing.json'));
                missingDirty = false;
            }
        } catch (_) { /* 游戏继续显示原文；下次轮询重试。 */ }
    }, 1500);
}());
