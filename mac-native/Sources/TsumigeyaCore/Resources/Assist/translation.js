(function () {
    'use strict';
    var assist = window.TsumigeyaAssist;
    try {
        var dictionary = assist.read('translations.json');
        if (!dictionary || Array.isArray(dictionary) || typeof dictionary !== 'object') throw new Error('译文不是字典');
        var has = Object.prototype.hasOwnProperty;
        var targets = Object.create(null), templates = [], missing = Object.create(null), missingOrder = [], missingHead = 0;
        var dirty = false, fileSystem = null, directory = null, captureSuppressed = 0, dictionaryStat = null, configStat = null;
        var MISSING_LIMIT = 5000;
        var opts = assist.options || {};
        var fontScale = typeof opts.fontScale === 'number' && opts.fontScale > 0 && opts.fontScale <= 1 ? opts.fontScale : 0.92;
        var fontFamily = typeof opts.fontFamily === 'string' ? opts.fontFamily.trim() : '';
        var wordWrap = opts.wordWrap !== false;
        var displayMode = (opts.displayMode === 'bilingual' || opts.displayMode === 'original') ? opts.displayMode : 'translated';
        var NO_LINE_START = /^[，。！？、；：）】》」』”’.,!?;:\)\]\}\-—…]/;
        var ESCAPE_RE = /^(\\[A-Za-z]+(?:\[[^\]\r\n]*\])?|\\[{}.!|><^$\\])/;

        function reindex() {
            targets = Object.create(null);
            templates = [];
            Object.keys(dictionary).forEach(function (key) {
                var value = dictionary[key];
                if (typeof value !== 'string') return;
                targets[value] = true;
                if (key.indexOf('%') < 0 || !/%\d+/.test(key) || !/%\d+/.test(value)) return;
                var parts = key.split(/(%\d+)/), names = [], pattern = '^';
                for (var i = 0; i < parts.length; i++) {
                    if (/^%\d+$/.test(parts[i])) { names.push(parts[i]); pattern += '([\\s\\S]+?)'; }
                    else pattern += parts[i].replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
                }
                try { templates.push({ re: new RegExp(pattern + '$'), names: names, target: value, length: key.length }); }
                catch (e) { /* 单个模板不合法不影响其它译文。 */ }
            });
            templates.sort(function (a, b) { return b.length - a.length; });
        }
        reindex();

        try {
            if (typeof require === 'function') {
                fileSystem = require('fs');
                if (assist.base.indexOf('file:') === 0) directory = require('url').fileURLToPath(assist.base);
                else if (typeof nw !== 'undefined' && nw.App && nw.App.startPath) {
                    directory = require('path').join(nw.App.startPath, decodeURIComponent(new URL(assist.base).pathname));
                    if (directory.slice(-1) !== require('path').sep) directory += require('path').sep;
                }
                if (!directory || fileSystem.lstatSync(require('path').resolve(directory)).isSymbolicLink()) throw new Error('辅助目录无效');
                var prior = directory + 'missing.json';
                if (fileSystem.existsSync(prior) && !fileSystem.lstatSync(prior).isSymbolicLink()) {
                    var previous = JSON.parse(fileSystem.readFileSync(prior, 'utf8'));
                    if (Array.isArray(previous)) previous.slice(0, MISSING_LIMIT).forEach(function (text) {
                        if (typeof text === 'string' && text.length <= 4096 && !missing[text]) { missing[text] = true; missingOrder.push(text); }
                    });
                }
            }
        } catch (ignored) { fileSystem = null; }

        function capture(text) {
            if (captureSuppressed || missing[text] || targets[text] || !text.length || text.length > 4096 ||
                !/[\u3040-\u30ff\u3400-\u9fffA-Za-z]/.test(text)) return;
            if (missingOrder.length - missingHead >= MISSING_LIMIT) {
                delete missing[missingOrder[missingHead]];
                missingHead++;
                if (missingHead > MISSING_LIMIT) { missingOrder = missingOrder.slice(missingHead); missingHead = 0; }
            }
            missing[text] = true; missingOrder.push(text); dirty = true;
        }

        function applyConfig(next) {
            if (!next || typeof next !== 'object') return;
            if (typeof next.fontScale === 'number' && next.fontScale > 0 && next.fontScale <= 1) fontScale = next.fontScale;
            if (typeof next.fontFamily === 'string') fontFamily = next.fontFamily.trim();
            if (typeof next.wordWrap === 'boolean') wordWrap = next.wordWrap;
            if (next.displayMode === 'translated' || next.displayMode === 'bilingual' || next.displayMode === 'original') {
                displayMode = next.displayMode;
            }
        }

        setInterval(function () {
            if (!fileSystem || !directory) {
                if (dirty && window.TsumigeyaIOSBridge && typeof window.TsumigeyaIOSBridge.syncMissing === 'function') {
                    var batch = Object.keys(missing);
                    if (batch.length) {
                        dirty = false;
                        window.TsumigeyaIOSBridge.syncMissing(batch, function (next) {
                            if (next && !Array.isArray(next) && typeof next === 'object') addDictionary(next);
                        });
                    }
                }
                return;
            }
            try {
                if (fileSystem.lstatSync(require('path').resolve(directory)).isSymbolicLink()) return;
                var dictionaryFile = directory + 'translations.json';
                if (!fileSystem.lstatSync(dictionaryFile).isSymbolicLink()) {
                    var stat = fileSystem.statSync(dictionaryFile);
                    if (!dictionaryStat || stat.mtimeMs !== dictionaryStat.mtimeMs || stat.size !== dictionaryStat.size) {
                        dictionaryStat = { mtimeMs: stat.mtimeMs, size: stat.size };
                        var next = JSON.parse(fileSystem.readFileSync(dictionaryFile, 'utf8'));
                        if (next && !Array.isArray(next) && typeof next === 'object') addDictionary(next);
                    }
                }
                var configFile = directory + 'config.json';
                if (fileSystem.existsSync(configFile) && !fileSystem.lstatSync(configFile).isSymbolicLink()) {
                    var cstat = fileSystem.statSync(configFile);
                    if (!configStat || cstat.mtimeMs !== configStat.mtimeMs || cstat.size !== configStat.size) {
                        configStat = { mtimeMs: cstat.mtimeMs, size: cstat.size };
                        applyConfig(JSON.parse(fileSystem.readFileSync(configFile, 'utf8')));
                    }
                }
                if (dirty) {
                    var destination = directory + 'missing.json', temp = directory + 'missing.tmp';
                    if ((fileSystem.existsSync(destination) && fileSystem.lstatSync(destination).isSymbolicLink()) ||
                        (fileSystem.existsSync(temp) && fileSystem.lstatSync(temp).isSymbolicLink())) return;
                    fileSystem.writeFileSync(temp, JSON.stringify(Object.keys(missing)), { encoding: 'utf8', flag: 'w' });
                    fileSystem.renameSync(temp, destination); dirty = false;
                }
            } catch (e) { /* 写入或热更新失败不影响游戏；下一次轮询重试。 */ }
        }, 1500);

        function addDictionary(next) {
            dictionary = next; reindex();
            var compact = false;
            Object.keys(missing).forEach(function (text) {
                if (has.call(dictionary, text) || targets[text]) { delete missing[text]; compact = true; dirty = true; }
            });
            if (compact) {
                var kept = [];
                for (var i = missingHead; i < missingOrder.length; i++) if (missing[missingOrder[i]]) kept.push(missingOrder[i]);
                missingOrder = kept; missingHead = 0;
            }
        }

        function fromTemplate(text) {
            for (var i = 0; i < templates.length; i++) {
                var template = templates[i], match = template.re.exec(text);
                if (!match) continue;
                return template.target.replace(/%(\d+)/g, function (whole, number) {
                    var slot = template.names.indexOf('%' + number);
                    return slot >= 0 ? match[slot + 1] : whole;
                });
            }
            return null;
        }

        function lookup(text) {
            if (typeof text !== 'string') return text;
            if (has.call(dictionary, text) && typeof dictionary[text] === 'string') return dictionary[text];
            if (text.indexOf('\n') >= 0) {
                var lines = text.split('\n');
                var anyChanged = false;
                var mapped = lines.map(function (line) {
                    var out = lookup(line);
                    if (out !== line) anyChanged = true;
                    return out;
                });
                if (anyChanged) return mapped.join('\n');
                return text;
            }
            var applied = fromTemplate(text);
            if (applied !== null) return applied;
            capture(text);
            return text;
        }

        function translate(text, isDialogue) {
            if (typeof text !== 'string') return text;
            if (displayMode === 'original') return text;
            var out = lookup(text);
            if (isDialogue && displayMode === 'bilingual' && out !== text) {
                return out + '\n' + text;
            }
            return out;
        }

        // 按窗口可用宽度对译文自动折行，保护控制符不被截断并避免中文标点落到行首。
        function wrapText(text, maxWidth, measureFn) {
            if (typeof text !== 'string' || !text || !(maxWidth > 0) || typeof measureFn !== 'function') return text;
            var paragraphs = text.split('\n');
            var output = [];
            for (var p = 0; p < paragraphs.length; p++) {
                var para = paragraphs[p];
                if (!para || measureFn(para) <= maxWidth) { output.push(para); continue; }
                var line = '', lineWidth = 0, i = 0;
                while (i < para.length) {
                    var rest = para.slice(i);
                    var esc = ESCAPE_RE.exec(rest);
                    if (esc) {
                        var code = esc[1];
                        line += code;
                        i += code.length;
                        if (/^\\I\[\d+\]$/i.test(code)) lineWidth += 34;
                        continue;
                    }
                    var ch = para.charAt(i);
                    var chWidth = measureFn(ch);
                    if (line.length > 0 && lineWidth + chWidth > maxWidth && !NO_LINE_START.test(ch)) {
                        output.push(line);
                        line = ch;
                        lineWidth = chWidth;
                    } else {
                        line += ch;
                        lineWidth += chWidth;
                    }
                    i++;
                }
                if (line.length > 0) output.push(line);
            }
            return output.join('\n');
        }

        function showModeToast(mode) {
            if (typeof document === 'undefined' || !document.body) return;
            var label = mode === 'bilingual' ? '双语模式 (⇧F9)' : (mode === 'original' ? '原文模式 (⇧F9)' : '译文模式 (⇧F9)');
            var el = document.getElementById('tsumigeya-tr-toast');
            if (!el) {
                el = document.createElement('div');
                el.id = 'tsumigeya-tr-toast';
                el.style.cssText = 'position:fixed;top:14px;left:14px;z-index:2147483647;padding:6px 12px;border-radius:8px;background:rgba(20,22,26,0.85);color:#fff;font:13px/1.4 -apple-system,"PingFang SC",sans-serif;pointer-events:none;transition:opacity 0.25s;box-shadow:0 4px 12px rgba(0,0,0,0.35);';
                document.body.appendChild(el);
            }
            el.textContent = label;
            el.style.opacity = '1';
            clearTimeout(el._timer);
            el._timer = setTimeout(function () { el.style.opacity = '0'; }, 1600);
        }

        function setDisplayMode(mode) {
            if (mode !== 'translated' && mode !== 'bilingual' && mode !== 'original') return;
            displayMode = mode;
            showModeToast(mode);
        }

        function cycleDisplayMode() {
            var order = ['translated', 'bilingual', 'original'];
            var next = order[(order.indexOf(displayMode) + 1) % order.length];
            setDisplayMode(next);
        }

        if (typeof window.addEventListener === 'function') {
            window.addEventListener('keydown', function (ev) {
                if (ev && ev.shiftKey && ev.key === 'F9') {
                    cycleDisplayMode();
                    if (typeof ev.preventDefault === 'function') ev.preventDefault();
                }
            });
        }

        assist.translate = translate;
        assist.wrapText = wrapText;
        assist.setDisplayMode = setDisplayMode;
        assist.getDisplayMode = function () { return displayMode; };

        var fields = ['name', 'nickname', 'profile', 'description', 'message1', 'message2', 'message3', 'message4'];
        function database(object) {
            captureSuppressed++;
            try { translateDatabase(object); } finally { captureSuppressed--; }
        }
        function translateDatabase(object) {
            var knownDatabase = ['$dataActors', '$dataClasses', '$dataSkills', '$dataItems', '$dataWeapons', '$dataArmors', '$dataEnemies', '$dataStates', '$dataMapInfos'].some(function (name) { return window[name] === object; });
            if (knownDatabase && Array.isArray(object)) object.forEach(function (row) {
                if (!row || typeof row !== 'object') return;
                fields.forEach(function (key) { if (typeof row[key] === 'string') row[key] = translate(row[key], false); });
            });
            if (object === window.$dataSystem) {
                ['gameTitle', 'currencyUnit'].forEach(function (key) { object[key] = translate(object[key], false); });
                ['elements', 'skillTypes', 'weaponTypes', 'armorTypes', 'equipTypes'].forEach(function (key) {
                    if (Array.isArray(object[key])) object[key] = object[key].map(function (v) { return translate(v, false); });
                });
                function terms(value) {
                    if (typeof value === 'string') return translate(value, false);
                    if (Array.isArray(value)) return value.map(terms);
                    if (value && typeof value === 'object') Object.keys(value).forEach(function (k) { value[k] = terms(value[k]); });
                    return value;
                }
                if (object.terms) terms(object.terms);
            }
            if (object === window.$dataMap) {
                object.displayName = translate(object.displayName, false);
                (object.events || []).forEach(function (event) { if (event) (event.pages || []).forEach(function (p) { commands(p.list); }); });
            }
            if (object === window.$dataCommonEvents) (object || []).forEach(function (e) { if (e) commands(e.list); });
            if (object === window.$dataTroops) {
                (object || []).forEach(function (t) {
                    if (!t) return;
                    if (typeof t.name === 'string') t.name = translate(t.name, false);
                    (t.pages || []).forEach(function (p) { commands(p.list); });
                });
            }
        }
        function commands(list) {
            if (!Array.isArray(list)) return;
            var i = 0;
            while (i < list.length) {
                var cmd = list[i], p = cmd && cmd.parameters;
                if (!p) { i++; continue; }
                if (cmd.code === 401 || cmd.code === 405) {
                    var start = i, lines = [];
                    while (i < list.length && list[i] && list[i].code === cmd.code && list[i].parameters && typeof list[i].parameters[0] === 'string') {
                        lines.push(list[i].parameters[0]);
                        i++;
                    }
                    var merged = lines.join('\n');
                    if (displayMode !== 'original' && has.call(dictionary, merged) && typeof dictionary[merged] === 'string') {
                        var translatedBlock = displayMode === 'bilingual' && dictionary[merged] !== merged
                            ? (dictionary[merged] + '\n' + merged) : dictionary[merged];
                        var outLines = translatedBlock.split('\n');
                        for (var k = 0; k < lines.length; k++) {
                            if (k < lines.length - 1) list[start + k].parameters[0] = k < outLines.length ? outLines[k] : '';
                            else list[start + k].parameters[0] = k < outLines.length ? outLines.slice(k).join('\n') : '';
                        }
                    } else {
                        for (var j = start; j < i; j++) {
                            list[j].parameters[0] = translate(list[j].parameters[0], true);
                        }
                    }
                    continue;
                }
                if (cmd.code === 102 && Array.isArray(p[0])) p[0] = p[0].map(function (c) { return translate(c, false); });
                if (cmd.code === 101 && p.length > 4) p[4] = translate(p[4], false);
                if ([320, 324, 325].indexOf(cmd.code) >= 0) p[1] = translate(p[1], false);
                i++;
            }
        }
        function hook(object, key, wrap) {
            if (!object || typeof object[key] !== 'function') return;
            var original = object[key]; object[key] = wrap(original);
        }
        function fitting(original) {
            return function (text, x, y, maxWidth, align) {
                var translated = translate(text, false);
                if (translated === text || !(maxWidth > 0)) return original.call(this, translated, x, y, maxWidth, align);
                var width = this.measureTextWidth(translated);
                var saved = this.fontSize;
                if (typeof saved === 'number' && width > maxWidth) {
                    var size = Math.floor(saved * maxWidth / width);
                    if (size >= 8 && size < saved) {
                        this.fontSize = size;
                        try { return original.call(this, translated, x, y, maxWidth, align); }
                        finally { this.fontSize = saved; }
                    }
                }
                return original.call(this, translated, x, y, maxWidth, align);
            };
        }
        function install() {
            if (!window.DataManager || !window.Bitmap || !window.Window_Base) return false;
            hook(Bitmap.prototype, 'initialize', function (original) { return function () {
                var result = original.apply(this, arguments);
                if (typeof this.fontFace === 'string') {
                    var prefix = fontFamily ? ('"' + fontFamily.replace(/"/g, '') + '",') : '';
                    this.fontFace = prefix + this.fontFace + ',"PingFang SC","Hiragino Sans",sans-serif';
                }
                return result;
            }; });
            hook(DataManager, 'onLoad', function (original) { return function (object) { original.apply(this, arguments); database(object); }; });
            hook(Bitmap.prototype, 'drawText', fitting);
            var rawMeasureTextWidth = Bitmap.prototype.measureTextWidth;
            hook(Bitmap.prototype, 'measureTextWidth', function (original) { return function (text) {
                return original.call(this, translate(text, false));
            }; });
            hook(Window_Base.prototype, 'resetFontSettings', function (original) { return function () {
                var result = original.apply(this, arguments);
                var contents = this.contents;
                if (fontScale !== 1 && contents && typeof contents.fontSize === 'number') {
                    contents.fontSize = Math.max(8, Math.round(contents.fontSize * fontScale));
                }
                return result;
            }; });
            hook(Window_Base.prototype, 'convertEscapeCharacters', function (original) { return function (text) {
                var translated = translate(text, false);
                var converted = original.call(this, translated);
                if (wordWrap && displayMode !== 'original' && window.Window_Message && this instanceof window.Window_Message && this.contents && typeof this.contentsWidth === 'function') {
                    var faceOffset = (window.$gameMessage && typeof $gameMessage.faceName === 'function' && $gameMessage.faceName()) ? 168 : 0;
                    var maxW = this.contentsWidth() - faceOffset - 12;
                    if (maxW > 80) {
                        var self = this;
                        converted = wrapText(converted, maxW, function (s) { return rawMeasureTextWidth.call(self.contents, s); });
                    }
                }
                return converted;
            }; });
            if (window.Window_Command) hook(Window_Command.prototype, 'addCommand', function (original) { return function () {
                var args = Array.prototype.slice.call(arguments); args[0] = translate(args[0], false); return original.apply(this, args);
            }; });
            if (window.Game_Message) {
                hook(Game_Message.prototype, 'add', function (original) { return function (text) { return original.call(this, translate(text, true)); }; });
                hook(Game_Message.prototype, 'setChoices', function (original) { return function () {
                    var args = Array.prototype.slice.call(arguments); args[0] = args[0].map(function (c) { return translate(c, false); }); return original.apply(this, args);
                }; });
            }
            ['$dataActors', '$dataClasses', '$dataSkills', '$dataItems', '$dataWeapons', '$dataArmors', '$dataEnemies', '$dataStates', '$dataSystem', '$dataMapInfos', '$dataMap', '$dataCommonEvents', '$dataTroops'].forEach(function (name) {
                if (window[name]) database(window[name]);
            });
            assist.translationReady = true; return true;
        }
        if (!install()) {
            var attempts = 0, timer = setInterval(function () {
                try { if (install() || ++attempts > 300) clearInterval(timer); }
                catch (e) { clearInterval(timer); assist.errors.push('翻译初始化失败：' + e.message); }
            }, 100);
        }
    } catch (e) { assist.errors.push('翻译失败：' + e.message); }
}());
