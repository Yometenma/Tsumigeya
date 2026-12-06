(function () {
    'use strict';
    var assist = window.TsumigeyaAssist, api = assist && assist.cheats;
    if (!api) return;

    var host = document.createElement('div');
    host.id = 'tsumigeya-assist-panel';
    host.style.cssText = 'position:fixed;z-index:2147483647;top:12px;right:12px;left:auto;bottom:auto;margin:0;padding:0;border:0;background:transparent;overflow:visible;font:13px/1.45 -apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC","Hiragino Sans GB",system-ui,sans-serif;';
    var root = host.attachShadow ? host.attachShadow({ mode: 'open' }) : host;

    var style = document.createElement('style');
    style.textContent = [
        ':host{color:#f4f4f6;color-scheme:dark;font-size:13px;line-height:1.45;-webkit-font-smoothing:antialiased}',
        '*{box-sizing:border-box}',
        '::-webkit-scrollbar{width:7px;height:7px}',
        '::-webkit-scrollbar-track{background:transparent}',
        '::-webkit-scrollbar-thumb{background:rgba(255,255,255,.16);border-radius:99px}',

        '#toggle{display:inline-flex;align-items:center;gap:7px;padding:7px 13px;border-radius:999px;border:1px solid rgba(255,255,255,.16);background:rgba(20,20,24,.88);backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);color:#f4f4f6;font-size:12.5px;font-weight:600;cursor:pointer;box-shadow:0 6px 20px rgba(0,0,0,.45);user-select:none}',
        '#toggle:hover{background:rgba(34,34,40,.95);border-color:rgba(255,255,255,.28)}',

        '#panel{position:relative;display:flex;flex-direction:column;width:min(580px,92vw);height:min(560px,86vh);min-width:400px;min-height:320px;max-width:96vw;max-height:94vh;background:rgba(22,22,26,.96);backdrop-filter:blur(18px);-webkit-backdrop-filter:blur(18px);border:1px solid rgba(255,255,255,.12);border-radius:14px;box-shadow:0 20px 60px rgba(0,0,0,.65),inset 0 1px 0 rgba(255,255,255,.08);overflow:hidden;transition:opacity .15s}',
        '.resizer{position:absolute;z-index:20;touch-action:none}',
        '.resizer-e{top:0;right:0;width:6px;height:100%;cursor:ew-resize}',
        '.resizer-s{left:0;bottom:0;width:100%;height:6px;cursor:ns-resize}',
        '.resizer-se{right:0;bottom:0;width:14px;height:14px;cursor:nwse-resize;background:linear-gradient(135deg,transparent 50%,rgba(255,255,255,.28) 50%,rgba(255,255,255,.28) 62%,transparent 62%,transparent 76%,rgba(255,255,255,.28) 76%,rgba(255,255,255,.28) 88%,transparent 88%);border-bottom-right-radius:10px}',
        '#panel[hidden]{display:none!important}',
        '#panel.ghost{opacity:.58}',
        '#panel.ghost:hover{opacity:.94}',

        '.topbar{display:flex;align-items:center;justify-content:space-between;gap:8px;padding:10px 14px;background:#121215;border-bottom:1px solid rgba(255,255,255,.08);cursor:move;user-select:none;flex-shrink:0}',
        '.topbar-left{display:flex;align-items:center;gap:8px;min-width:0}',
        '.topbar-title{font-size:13.5px;font-weight:650;margin:0;color:#f4f4f6;white-space:nowrap}',
        '.kbd{font-size:11px;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;color:#a1a1aa;background:#202026;border:1px solid rgba(255,255,255,.09);padding:1px 6px;border-radius:5px}',
        '.conn-pill{display:inline-flex;align-items:center;gap:5px;font-size:11.5px;color:#a1a1aa;background:#1c1c21;border:1px solid rgba(255,255,255,.08);padding:2px 8px;border-radius:999px}',
        '.conn-dot{width:7px;height:7px;border-radius:50%;background:#71717a}',
        '.conn-pill.on{color:#86efac;border-color:rgba(34,197,94,.28);background:rgba(34,197,94,.1)}',
        '.conn-pill.on .conn-dot{background:#22c55e}',
        '.topbar-right{display:flex;align-items:center;gap:6px}',

        '.tabs{display:flex;gap:4px;padding:8px 14px;background:#141418;border-bottom:1px solid rgba(255,255,255,.07);flex-shrink:0}',
        '.tabs button{padding:5px 12px;border-radius:8px;border:1px solid transparent;background:transparent;color:#a1a1aa;font-size:12.5px;font-weight:500}',
        '.tabs button:hover{color:#f4f4f6;background:rgba(255,255,255,.06)}',
        '.tabs button.active{background:#24242b;color:#fff;border-color:rgba(255,255,255,.11);font-weight:600}',

        '.body{flex:1;min-height:0;overflow-y:auto;padding:13px 14px;background:#17171b}',
        'section[hidden]{display:none!important}',
        '.stack{display:flex;flex-direction:column;gap:11px}',

        '.card{background:#1d1d22;border:1px solid rgba(255,255,255,.085);border-radius:11px;padding:12px 13px;display:flex;flex-direction:column;gap:9px}',
        '.card-head{display:flex;align-items:center;justify-content:space-between;gap:8px}',
        '.card-title{font-size:12.5px;font-weight:650;color:#e4e4e7;margin:0}',
        '.card-sub{font-size:11.5px;color:#71717a}',
        '.row{display:flex;flex-wrap:wrap;gap:6px;align-items:center}',
        '.note{font-size:12px;color:#a1a1aa;line-height:1.5}',

        'button,input{font:inherit;color:#f4f4f6;border-radius:7px;border:1px solid rgba(255,255,255,.12);background:#232329;padding:5px 9px;outline:none;transition:background .12s,border-color .12s}',
        'input{background:#1b1b20;padding:5px 8px}',
        'input:focus{border-color:rgba(255,255,255,.36);background:#202026}',
        'input::placeholder{color:#71717a}',
        'input[type=checkbox]{padding:0;width:15px;height:15px;accent-color:#22c55e;cursor:pointer}',
        'button{cursor:pointer;font-weight:500;white-space:nowrap}',
        'button:hover{background:#2d2d36;border-color:rgba(255,255,255,.2)}',
        'button.primary{background:#f4f4f6;color:#111114;border-color:#f4f4f6;font-weight:600}',
        'button.primary:hover{background:#fff}',
        'button.accent{background:rgba(34,197,94,.16);color:#86efac;border-color:rgba(34,197,94,.35)}',
        'button.danger{background:rgba(239,68,68,.12);color:#fca5a5;border-color:rgba(239,68,68,.28)}',
        'button.danger.armed{background:#dc2626;color:#fff;border-color:#ef4444}',
        'button.ghost{background:transparent;border-color:rgba(255,255,255,.1);color:#a1a1aa}',
        'button.ghost:hover{background:rgba(255,255,255,.06);color:#f4f4f6}',
        'button.sm{padding:3px 8px;font-size:12px;border-radius:6px}',

        '.pills{display:inline-flex;gap:4px;flex-wrap:wrap}',
        '.pills button{padding:3px 9px;font-size:11.5px;border-radius:999px;background:#1c1c22;border-color:rgba(255,255,255,.09);color:#a1a1aa}',
        '.pills button.active{background:#2d2d37;color:#fff;border-color:rgba(255,255,255,.24)}',

        '.list{max-height:270px;overflow:auto;border:1px solid rgba(255,255,255,.08);border-radius:9px;background:#141418}',
        '.var-row{display:flex;align-items:center;gap:8px;padding:7px 10px;border-bottom:1px solid rgba(255,255,255,.045)}',
        '.var-row:last-child{border-bottom:0}',
        '.var-row:hover{background:#1f1f26}',
        '.var-row.locked{background:rgba(34,197,94,.06)}',
        '.var-key{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;color:#e4e4e7}',
        '.var-row.locked .var-key{color:#86efac}',
        '.var-input{width:110px;padding:3px 7px;font-size:12px}',
        '.empty{padding:18px;text-align:center;color:#71717a;font-size:12px}',

        '.footer{display:flex;align-items:center;justify-content:space-between;gap:10px;padding:7px 14px;background:#121215;border-top:1px solid rgba(255,255,255,.08);min-height:32px;flex-shrink:0}',
        '.status{font-size:12px;color:#d4d4d8;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;flex:1}',
        '.status.ok{color:#86efac}',
        '.status.err{color:#fca5a5}',
        '.status.warn{color:#fcd34d}',
        '.footer-tip{font-size:11px;color:#71717a;white-space:nowrap}'
    ].join('');
    root.appendChild(style);

    function el(tag, text, parent) {
        var node = document.createElement(tag);
        if (text !== undefined) node.textContent = text;
        (parent || root).appendChild(node);
        return node;
    }

    var toggle = el('button', '游戏辅助');
    toggle.id = 'toggle';
    toggle.type = 'button';
    toggle.title = '展开或收起修改器（⌃⇧G / ⇧F8）';

    var panel = el('div');
    panel.id = 'panel';
    panel.hidden = true;

    // 顶栏
    var topbar = el('div', undefined, panel); topbar.className = 'topbar';
    var topLeft = el('div', undefined, topbar); topLeft.className = 'topbar-left';
    el('h3', '游戏辅助', topLeft).className = 'topbar-title';
    el('span', '⇧F8', topLeft).className = 'kbd';
    var connPill = el('span', undefined, topLeft); connPill.className = 'conn-pill';
    el('span', '', connPill).className = 'conn-dot';
    var connText = el('span', '未进入游戏', connPill);
    var topRight = el('div', undefined, topbar); topRight.className = 'topbar-right';
    var ghostBtn = el('button', '半透明', topRight); ghostBtn.type = 'button'; ghostBtn.className = 'ghost sm';
    ghostBtn.onclick = function () { panel.classList.toggle('ghost'); };
    var closeBtn = el('button', '收起', topRight); closeBtn.type = 'button'; closeBtn.className = 'ghost sm';

    // 拖动支持；mouseup 挂在捕获阶段，避免被 host 的 stopPropagation 吞掉。
    (function enableDrag(handle) {
        if (typeof window.addEventListener !== 'function') return;
        var dragging = false, sx = 0, sy = 0, ol = 0, ot = 0;
        function stopDrag() { dragging = false; }
        handle.addEventListener('mousedown', function (e) {
            if (e.button !== undefined && e.button !== 0) return;
            if (e.target && e.target.tagName === 'BUTTON') return;
            if (typeof host.getBoundingClientRect !== 'function') return;
            var rect = host.getBoundingClientRect();
            dragging = true; sx = e.clientX; sy = e.clientY; ol = rect.left; ot = rect.top;
            host.style.left = ol + 'px'; host.style.top = ot + 'px'; host.style.right = 'auto';
            e.preventDefault();
        });
        window.addEventListener('mousemove', function (e) {
            if (!dragging) return;
            if (typeof e.buttons === 'number' && (e.buttons & 1) === 0) { stopDrag(); return; }
            host.style.left = Math.max(0, Math.min((window.innerWidth || 1024) - 120, ol + (e.clientX - sx))) + 'px';
            host.style.top = Math.max(0, Math.min((window.innerHeight || 768) - 60, ot + (e.clientY - sy))) + 'px';
        }, true);
        window.addEventListener('mouseup', stopDrag, true);
        window.addEventListener('blur', stopDrag);
    }(topbar));
    (function enableResize(container, posTarget, minW, minH) {
        if (typeof window.addEventListener !== 'function') return;
        [['e', true, false], ['s', false, true], ['se', true, true]].forEach(function (spec) {
            var grip = el('div', undefined, container);
            grip.className = 'resizer resizer-' + spec[0];
            var resizing = false, sx = 0, sy = 0, sw = 0, sh = 0;
            function stopResize() { resizing = false; }
            grip.addEventListener('mousedown', function (e) {
                if (e.button !== undefined && e.button !== 0) return;
                if (typeof container.getBoundingClientRect !== 'function') return;
                var rect = container.getBoundingClientRect();
                var pRect = typeof posTarget.getBoundingClientRect === 'function' ? posTarget.getBoundingClientRect() : rect;
                posTarget.style.left = pRect.left + 'px'; posTarget.style.top = pRect.top + 'px'; posTarget.style.right = 'auto'; posTarget.style.bottom = 'auto';
                resizing = true; sx = e.clientX; sy = e.clientY; sw = rect.width; sh = rect.height;
                e.preventDefault(); e.stopPropagation();
            });
            window.addEventListener('mousemove', function (e) {
                if (!resizing) return;
                if (typeof e.buttons === 'number' && (e.buttons & 1) === 0) { stopResize(); return; }
                var maxW = Math.max(minW, (window.innerWidth || 1024) - 24);
                var maxH = Math.max(minH, (window.innerHeight || 768) - 24);
                if (spec[1]) container.style.width = Math.max(minW, Math.min(maxW, sw + (e.clientX - sx))) + 'px';
                if (spec[2]) container.style.height = Math.max(minH, Math.min(maxH, sh + (e.clientY - sy))) + 'px';
            }, true);
            window.addEventListener('mouseup', stopResize, true);
            window.addEventListener('blur', stopResize);
        });
    }(panel, host, 400, 320));

    // Tab 栏
    var tabBar = el('div', undefined, panel); tabBar.className = 'tabs';
    var body = el('div', undefined, panel); body.className = 'body';
    var footer = el('div', undefined, panel); footer.className = 'footer';
    var status = el('div', '', footer); status.className = 'status';
    el('span', 'sf 为跨存档系统变量', footer).className = 'footer-tip';

    function say(text, tone) {
        status.textContent = text;
        status.className = 'status' + (tone ? ' ' + tone : '');
    }
    function run(fn) {
        try { return fn(); }
        catch (e) { say(e.message || String(e), 'err'); return undefined; }
    }
    function button(parent, text, fn, cls) {
        var b = el('button', text, parent);
        b.type = 'button';
        if (cls) b.className = cls;
        b.onclick = function () { run(fn); };
        return b;
    }
    function riskButton(parent, text, confirmText, fn, cls) {
        var armed = false, timer = null;
        var b = el('button', text, parent);
        b.type = 'button';
        b.className = cls || 'danger sm';
        function disarm() {
            armed = false;
            if (timer) { clearTimeout(timer); timer = null; }
            b.textContent = text;
            b.classList.remove('armed');
        }
        b.onclick = function () {
            if (!armed) {
                armed = true; b.textContent = confirmText || ('确认' + text + '？');
                b.classList.add('armed');
                say('再次点击按钮确认执行，3 秒后自动取消。', 'warn');
                timer = setTimeout(disarm, 3500);
                return;
            }
            disarm(); run(fn);
        };
        return b;
    }
    function card(parent, title, sub) {
        var c = el('div', undefined, parent); c.className = 'card';
        if (title) {
            var h = el('div', undefined, c); h.className = 'card-head';
            el('h4', title, h).className = 'card-title';
            if (sub) el('span', sub, h).className = 'card-sub';
        }
        return c;
    }
    function row(parent) { var r = el('div', undefined, parent); r.className = 'row'; return r; }

    var sections = {}, tabBtns = {}, activeTab = 'vars';
    function addTab(id, title) {
        var s = el('section', undefined, body); s.hidden = true; sections[id] = s;
        var b = el('button', title, tabBar); b.type = 'button';
        b.onclick = function () { switchTab(id); };
        tabBtns[id] = b;
        return s;
    }
    function switchTab(id) {
        activeTab = id;
        Object.keys(sections).forEach(function (k) {
            sections[k].hidden = k !== id;
            tabBtns[k].classList.toggle('active', k === id);
        });
        if (id === 'vars') run(renderVars);
        else run(refreshWhere);
    }

    // Tab 1: 变量与搜索
    var varsTab = addTab('vars', '变量与搜索');
    var varStack = el('div', undefined, varsTab); varStack.className = 'stack';

    var scanCard = card(varStack, '数值搜索器', '仅扫描数值型变量');
    var scanRow1 = row(scanCard);
    var target = el('input', undefined, scanRow1);
    target.placeholder = '输入已知数值'; target.type = 'number'; target.style.width = '128px';
    button(scanRow1, '已知数值', function () { candidates = api.scan('exact', Number(target.value)); renderVars(); say('已按数值筛选。', 'ok'); }, 'primary sm');
    button(scanRow1, '未知数值', function () { candidates = api.scan('unknown'); renderVars(); say('已建立数值基线。', 'ok'); }, 'sm');
    button(scanRow1, '显示全部', function () { candidates = null; renderVars(); say('已显示全部变量。'); }, 'ghost sm');
    var scanRow2 = row(scanCard);
    [['increased', '增加'], ['decreased', '减少'], ['changed', '变化'], ['unchanged', '未变化']].forEach(function (pair) {
        button(scanRow2, pair[1], function () { candidates = api.scan(pair[0]); renderVars(); }, 'sm');
    });

    var listCard = card(varStack, '实时变量');
    var filterRow = row(listCard);
    var search = el('input', undefined, filterRow);
    search.placeholder = '搜索变量名或数值…'; search.style.flex = '1'; search.style.minWidth = '140px';
    search.oninput = function () { run(renderVars); };
    var scope = 'all', scopeBtns = {};
    var pills = el('div', undefined, filterRow); pills.className = 'pills';
    [['all', '全部'], ['f', '游戏 f'], ['sf', '系统 sf'], ['locked', '已锁定']].forEach(function (pair) {
        var b = el('button', pair[1], pills); b.type = 'button';
        if (pair[0] === 'all') b.classList.add('active');
        b.onclick = function () {
            scope = pair[0];
            Object.keys(scopeBtns).forEach(function (k) { scopeBtns[k].classList.toggle('active', k === scope); });
            run(renderVars);
        };
        scopeBtns[pair[0]] = b;
    });
    var listMetaRow = row(listCard);
    var listMeta = el('span', '', listMetaRow); listMeta.className = 'note'; listMeta.style.flex = '1';
    riskButton(listMetaRow, '解除全部锁定', '确认解锁？', function () { api.reset(); renderVars(); say('已解除全部锁定。', 'ok'); }, 'danger sm');

    var listBox = el('div', undefined, listCard); listBox.className = 'list';
    var candidates = null, generation = api.generation;

    function updateConn() {
        var ready = api.ready();
        connPill.classList.toggle('on', ready);
        connText.textContent = ready ? '已连接' : '未进入游戏';
    }

    function renderVars() {
        updateConn();
        if (generation !== api.generation) { candidates = null; generation = api.generation; }
        listBox.textContent = '';
        if (!api.ready()) {
            listMeta.textContent = '请先进入游戏。';
            el('div', '进入游戏后自动列出可读写变量。', listBox).className = 'empty';
            return;
        }
        var rows = api.list();
        if (candidates) rows = rows.filter(function (r) { return candidates.some(function (c) { return c.key === r.key; }); });
        if (scope === 'f') rows = rows.filter(function (r) { return r.key.indexOf('f.') === 0; });
        else if (scope === 'sf') rows = rows.filter(function (r) { return r.key.indexOf('sf.') === 0; });
        else if (scope === 'locked') rows = rows.filter(function (r) { return r.locked; });
        var q = search.value.trim().toLowerCase();
        if (q) rows = rows.filter(function (r) { return r.key.toLowerCase().indexOf(q) >= 0 || String(r.value).toLowerCase().indexOf(q) >= 0; });

        listMeta.textContent = '匹配 ' + rows.length + ' 条' + (rows.length > 100 ? '（显示前 100 条）' : '') + ' · 回车可直接写入';
        if (!rows.length) { el('div', '没有符合条件的变量。', listBox).className = 'empty'; return; }

        rows.slice(0, 100).forEach(function (entry) {
            var wrap = el('div', undefined, listBox);
            wrap.className = entry.locked ? 'var-row locked' : 'var-row';
            var keyEl = el('span', entry.key, wrap); keyEl.className = 'var-key'; keyEl.title = entry.key;

            if (typeof entry.value === 'boolean') {
                button(wrap, entry.value ? '开 (true)' : '关 (false)', function () {
                    api.set(entry.key, !entry.value);
                    renderVars();
                    say(entry.key + ' → ' + (!entry.value), 'ok');
                }, entry.value ? 'accent sm' : 'sm');
                button(wrap, entry.locked ? '解锁' : '锁定', function () {
                    if (entry.locked) { api.unlock(entry.key); say('已解锁 ' + entry.key, 'ok'); }
                    else { api.lock(entry.key, entry.value); say('已锁定 ' + entry.key, 'ok'); }
                    renderVars();
                }, entry.locked ? 'accent sm' : 'ghost sm');
                return;
            }

            var inp = el('input', undefined, wrap);
            inp.className = 'var-input';
            inp.type = typeof entry.value === 'number' ? 'number' : 'text';
            inp.value = String(entry.value);
            function commit(lock) {
                var parsed = inp.type === 'number' ? Number(inp.value) : inp.value;
                if (inp.type === 'number' && (!inp.value.trim() || !isFinite(parsed))) throw Error('请输入有效数值。');
                (lock ? api.lock : api.set)(entry.key, parsed);
                renderVars();
                say((lock ? '已锁定 ' : '已修改 ') + entry.key + ' = ' + parsed, 'ok');
            }
            inp.addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); run(function () { commit(false); }); } });
            button(wrap, '写入', function () { commit(false); }, 'primary sm');
            button(wrap, entry.locked ? '解锁' : '锁定', function () {
                if (entry.locked) { api.unlock(entry.key); renderVars(); say('已解锁 ' + entry.key, 'ok'); }
                else commit(true);
            }, entry.locked ? 'accent sm' : 'sm');
        });
    }

    // Tab 2: 场景跳转
    var sceneTab = addTab('scene', '场景跳转');
    var sceneStack = el('div', undefined, sceneTab); sceneStack.className = 'stack';
    var whereCard = card(sceneStack, '当前位置');
    var whereText = el('div', '尚未读取。', whereCard); whereText.className = 'note';
    button(row(whereCard), '刷新当前位置', function () { refreshWhere(); }, 'sm');

    var jumpCard = card(sceneStack, '跳转到指定场景', '当前未保存进度可能丢失');
    var jumpRow1 = row(jumpCard);
    var sceneInput = el('input', undefined, jumpRow1);
    sceneInput.placeholder = '场景文件，例如 scenario/first.ks'; sceneInput.style.flex = '1';
    var jumpRow2 = row(jumpCard);
    var labelInput = el('input', undefined, jumpRow2);
    labelInput.placeholder = '标签（可留空，如 *start）'; labelInput.style.flex = '1';
    riskButton(jumpRow2, '执行跳转', '确认跳转？', function () {
        var info = api.jump(sceneInput.value, labelInput.value);
        say(info ? ('已跳到 ' + (info.scenario || '未知场景') + ' ' + (info.label || '')) : '已请求跳转。', 'ok');
        refreshWhere();
    }, 'danger sm');

    function refreshWhere() {
        updateConn();
        var info = api.where();
        if (!info) { whereText.textContent = '请先进入游戏。'; return; }
        whereText.textContent = '场景：' + (info.scenario || '（未知）') + ' · 标签：' + (info.label || '（无）') + ' · 第 ' + (info.line || 0) + ' 行';
    }

    function open() {
        panel.hidden = !panel.hidden;
        toggle.hidden = !panel.hidden;
        if (!panel.hidden) {
            updateConn();
            switchTab(activeTab);
        }
    }
    toggle.onclick = open;
    closeBtn.onclick = open;

    setInterval(function () { if (!panel.hidden && generation !== api.generation && activeTab === 'vars') run(renderVars); }, 500);
    ['keydown', 'keyup', 'keypress', 'mousedown', 'mouseup', 'click', 'wheel', 'touchstart', 'touchend'].forEach(function (n) {
        host.addEventListener(n, function (e) { e.stopPropagation(); });
    });
    function handleHotkey(e) {
        var code = e.code || '', key = e.key || '';
        var isToggle = (e.shiftKey && (code === 'F8' || key === 'F8'))
            || (e.shiftKey && (e.ctrlKey || e.altKey) && !e.metaKey && (code === 'KeyG' || key === 'G' || key === 'g'));
        if (isToggle) {
            e.preventDefault();
            if (typeof e.stopImmediatePropagation === 'function') e.stopImmediatePropagation();
            open();
        }
    }
    if (typeof window.addEventListener === 'function') window.addEventListener('keydown', handleHotkey, true);
    else document.addEventListener('keydown', handleHotkey, true);

    document.body.appendChild(host);
    if (typeof host.showPopover === 'function') {
        host.setAttribute('popover', 'manual');
        try { host.showPopover(); } catch (_) {}
    }
}());
