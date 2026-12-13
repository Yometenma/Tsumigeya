(function () {
    'use strict';
    var assist = window.TsumigeyaAssist, api = assist && assist.cheats;
    if (!api) return;

    var host = document.createElement('div');
    host.id = 'tsumigeya-assist-panel';
    host.style.cssText = 'position:fixed;z-index:2147483647;top:12px;right:12px;left:auto;bottom:auto;margin:0;padding:0;border:0;background:transparent;overflow:visible;font:13px/1.45 -apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC","Hiragino Sans GB",system-ui,sans-serif;';
    ['keydown', 'keyup', 'keypress', 'mousedown', 'mouseup', 'click', 'dblclick', 'wheel', 'contextmenu'].forEach(function (type) {
        host.addEventListener(type, function (e) { e.stopPropagation(); });
    });
    var root = host.attachShadow ? host.attachShadow({ mode: 'open' }) : host;

    var style = document.createElement('style');
    style.textContent = [
        ':host{color:#f4f4f6;color-scheme:dark;font-size:13px;line-height:1.45;-webkit-font-smoothing:antialiased}',
        '*{box-sizing:border-box}',
        '#toggle{display:inline-flex;align-items:center;gap:7px;padding:7px 13px;border-radius:999px;border:1px solid rgba(255,255,255,.16);background:rgba(20,20,24,.88);backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);color:#f4f4f6;font-size:12.5px;font-weight:600;cursor:pointer;box-shadow:0 6px 20px rgba(0,0,0,.45);user-select:none}',
        '#panel{position:relative;display:flex;flex-direction:column;width:min(580px,92vw);height:min(540px,84vh);min-width:340px;min-height:300px;background:rgba(22,22,26,.96);backdrop-filter:blur(18px);-webkit-backdrop-filter:blur(18px);border:1px solid rgba(255,255,255,.12);border-radius:14px;box-shadow:0 20px 60px rgba(0,0,0,.65);overflow:hidden}',
        '#panel[hidden]{display:none!important}',
        '.topbar{display:flex;align-items:center;justify-content:space-between;gap:8px;padding:10px 14px;background:#121215;border-bottom:1px solid rgba(255,255,255,.08);user-select:none}',
        '.topbar-title{font-size:13.5px;font-weight:650;margin:0;color:#f4f4f6}',
        '.tabs{display:flex;gap:4px;padding:8px 14px;background:#141418;border-bottom:1px solid rgba(255,255,255,.07);flex-wrap:wrap}',
        '.tabs button{padding:5px 11px;border-radius:8px;border:1px solid transparent;background:transparent;color:#a1a1aa;font-size:12px;cursor:pointer}',
        '.tabs button.active{background:#24242b;color:#fff;border-color:rgba(255,255,255,.12);font-weight:600}',
        '.body{flex:1;min-height:0;overflow-y:auto;padding:12px 14px;background:#17171b}',
        'section[hidden]{display:none!important}',
        '.card{background:#1d1d22;border:1px solid rgba(255,255,255,.085);border-radius:10px;padding:11px 12px;margin-bottom:10px;display:flex;flex-direction:column;gap:8px}',
        '.row{display:flex;flex-wrap:wrap;gap:6px;align-items:center}',
        'button,input,textarea{font:inherit;color:#f4f4f6;border-radius:7px;border:1px solid rgba(255,255,255,.12);background:#232329;padding:5px 9px;outline:none}',
        'input,textarea{background:#1b1b20}',
        'button{cursor:pointer}',
        'button.primary{background:#f4f4f6;color:#111114;border-color:#f4f4f6;font-weight:600}',
        'button.active{background:rgba(34,197,94,.2);color:#86efac;border-color:rgba(34,197,94,.4)}',
        '.list{max-height:260px;overflow:auto;border:1px solid rgba(255,255,255,.08);border-radius:8px;background:#141418}',
        '.item-row{display:flex;align-items:center;gap:6px;padding:6px 9px;border-bottom:1px solid rgba(255,255,255,.045)}',
        '.item-key{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-family:ui-monospace,Menlo,monospace;font-size:12px}',
        '.note{font-size:12px;color:#a1a1aa}',
        '.footer{padding:7px 14px;background:#121215;border-top:1px solid rgba(255,255,255,.08);font-size:12px;color:#d4d4d8}'
    ].join('\n');
    root.appendChild(style);

    var toggleBtn = document.createElement('button');
    toggleBtn.id = 'toggle';
    toggleBtn.textContent = '游戏辅助';
    root.appendChild(toggleBtn);

    var panel = document.createElement('div');
    panel.id = 'panel';
    panel.hidden = true;
    panel.innerHTML = [
        '<div class="topbar">',
        '  <h3 class="topbar-title">通用 Web 修改器</h3>',
        '  <div class="row"><button id="btn-reset">重置锁定</button><button id="btn-close">收起</button></div>',
        '</div>',
        '<div class="tabs">',
        '  <button data-tab="speed" class="active">变速</button>',
        '  <button data-tab="scan">数值查找</button>',
        '  <button data-tab="inspect">对象浏览</button>',
        '  <button data-tab="storage">本地存储</button>',
        '</div>',
        '<div class="body">',
        '  <section data-pane="speed">',
        '    <div class="card">',
        '      <div class="note">通过缩放页面计时器加速或减速游戏节奏（部分 WebGL/WASM 引擎可能使用独立时钟）。</div>',
        '      <div class="row" id="speed-presets"></div>',
        '    </div>',
        '  </section>',
        '  <section data-pane="scan" hidden>',
        '    <div class="card">',
        '      <div class="row">',
        '        <input id="scan-val" type="number" placeholder="目标数值" style="width:130px">',
        '        <button id="scan-exact" class="primary">精确查找</button>',
        '        <button id="scan-unknown">未知初值</button>',
        '      </div>',
        '      <div class="row">',
        '        <button id="scan-inc">增加了</button>',
        '        <button id="scan-dec">减少了</button>',
        '        <button id="scan-chg">改变了</button>',
        '        <button id="scan-same">未改变</button>',
        '      </div>',
        '    </div>',
        '    <div class="list" id="scan-list"></div>',
        '  </section>',
        '  <section data-pane="inspect" hidden>',
        '    <div class="card">',
        '      <div class="row">',
        '        <input id="inspect-path" placeholder="全局路径，留空查看 window 顶层" style="flex:1">',
        '        <button id="inspect-go" class="primary">查看</button>',
        '      </div>',
        '    </div>',
        '    <div class="list" id="inspect-list"></div>',
        '  </section>',
        '  <section data-pane="storage" hidden>',
        '    <div class="card">',
        '      <div class="row">',
        '        <button id="storage-refresh" class="primary">刷新 localStorage</button>',
        '      </div>',
        '    </div>',
        '    <div class="list" id="storage-list"></div>',
        '  </section>',
        '</div>',
        '<div class="footer" id="status">就绪</div>'
    ].join('\n');
    root.appendChild(panel);

    function $(sel) { return panel.querySelector(sel); }
    function setStatus(msg) { $('#status').textContent = msg; }

    function setOpen(open) {
        panel.hidden = !open;
        toggleBtn.hidden = open;
    }
    assist.togglePanel = function () { setOpen(panel.hidden); };

    toggleBtn.addEventListener('click', function () { setOpen(true); });
    $('#btn-close').addEventListener('click', function () { setOpen(false); });
    $('#btn-reset').addEventListener('click', function () {
        api.reset();
        renderScan([]);
        setStatus('已重置所有锁定与扫描结果。');
    });

    // Tab 切换
    panel.querySelectorAll('.tabs button').forEach(function (btn) {
        btn.addEventListener('click', function () {
            var tab = btn.getAttribute('data-tab');
            panel.querySelectorAll('.tabs button').forEach(function (b) { b.classList.toggle('active', b === btn); });
            panel.querySelectorAll('[data-pane]').forEach(function (p) { p.hidden = p.getAttribute('data-pane') !== tab; });
            if (tab === 'storage') renderStorage();
            if (tab === 'inspect') renderInspect();
        });
    });

    // 变速按钮
    var presets = [0.5, 1, 1.5, 2, 3, 5];
    var speedWrap = $('#speed-presets');
    function renderSpeed() {
        speedWrap.innerHTML = '';
        var cur = api.getSpeed();
        presets.forEach(function (r) {
            var b = document.createElement('button');
            b.textContent = r + 'x';
            if (Math.abs(cur - r) < 0.01) b.className = 'active';
            b.addEventListener('click', function () {
                try {
                    api.setSpeed(r);
                    renderSpeed();
                    setStatus('当前倍率：' + r + 'x');
                } catch (e) { setStatus(e.message); }
            });
            speedWrap.appendChild(b);
        });
    }
    renderSpeed();

    // 数值扫描渲染
    function renderScan(rows) {
        var box = $('#scan-list');
        box.innerHTML = '';
        if (!rows || !rows.length) {
            box.innerHTML = '<div class="item-row"><span class="note">暂无结果</span></div>';
            return;
        }
        rows.slice(0, 120).forEach(function (row) {
            var el = document.createElement('div');
            el.className = 'item-row';
            var keySpan = document.createElement('span');
            keySpan.className = 'item-key';
            keySpan.title = row.key;
            keySpan.textContent = row.key;

            var inp = document.createElement('input');
            inp.type = 'number';
            inp.value = String(row.value);
            inp.style.width = '90px';

            var setBtn = document.createElement('button');
            setBtn.textContent = '修改';
            setBtn.addEventListener('click', function () {
                try {
                    api.set(row.key, Number(inp.value));
                    setStatus('已修改 ' + row.key + ' = ' + inp.value);
                } catch (e) { setStatus(e.message); }
            });

            var lockBtn = document.createElement('button');
            lockBtn.textContent = row.locked ? '解锁' : '锁定';
            lockBtn.addEventListener('click', function () {
                try {
                    if (row.locked) {
                        api.unlock(row.key);
                        row.locked = false;
                        lockBtn.textContent = '锁定';
                        setStatus('已解锁 ' + row.key);
                    } else {
                        api.lock(row.key, Number(inp.value));
                        row.locked = true;
                        lockBtn.textContent = '解锁';
                        setStatus('已锁定 ' + row.key + ' = ' + inp.value);
                    }
                } catch (e) { setStatus(e.message); }
            });

            el.appendChild(keySpan);
            el.appendChild(inp);
            el.appendChild(setBtn);
            el.appendChild(lockBtn);
            box.appendChild(el);
        });
    }

    function runScan(mode) {
        try {
            var val = Number($('#scan-val').value);
            if (mode === 'exact' && !isFinite(val)) throw Error('请输入有效数字。');
            var res = api.scan(mode, val);
            renderScan(res);
            setStatus('匹配到 ' + res.length + ' 项' + (res.length > 120 ? '（仅显示前 120 项）' : ''));
        } catch (e) { setStatus(e.message); }
    }
    $('#scan-exact').addEventListener('click', function () { runScan('exact'); });
    $('#scan-unknown').addEventListener('click', function () { runScan('unknown'); });
    $('#scan-inc').addEventListener('click', function () { runScan('increased'); });
    $('#scan-dec').addEventListener('click', function () { runScan('decreased'); });
    $('#scan-chg').addEventListener('click', function () { runScan('changed'); });
    $('#scan-same').addEventListener('click', function () { runScan('unchanged'); });

    // 对象浏览
    function renderInspect() {
        var box = $('#inspect-list');
        box.innerHTML = '';
        try {
            var rows = api.inspect($('#inspect-path').value);
            if (!rows.length) {
                box.innerHTML = '<div class="item-row"><span class="note">无可显示属性</span></div>';
                return;
            }
            rows.forEach(function (row) {
                var el = document.createElement('div');
                el.className = 'item-row';
                var k = document.createElement('span');
                k.className = 'item-key';
                k.textContent = row.label || row.key;
                el.appendChild(k);

                if (row.editable) {
                    var inp = document.createElement('input');
                    inp.value = String(row.value);
                    inp.style.width = '110px';
                    var save = document.createElement('button');
                    save.textContent = '写入';
                    save.addEventListener('click', function () {
                        try {
                            var v = row.type === 'number' ? Number(inp.value) : (row.type === 'boolean' ? inp.value === 'true' : inp.value);
                            api.set(row.key, v);
                            setStatus('已写入 ' + row.key);
                        } catch (e) { setStatus(e.message); }
                    });
                    el.appendChild(inp);
                    el.appendChild(save);
                } else if (row.expandable) {
                    var enter = document.createElement('button');
                    enter.textContent = '进入 ' + row.value;
                    enter.addEventListener('click', function () {
                        $('#inspect-path').value = row.key;
                        renderInspect();
                    });
                    el.appendChild(enter);
                } else {
                    var vSpan = document.createElement('span');
                    vSpan.className = 'note';
                    vSpan.textContent = String(row.value);
                    el.appendChild(vSpan);
                }
                box.appendChild(el);
            });
        } catch (e) { setStatus(e.message); }
    }
    $('#inspect-go').addEventListener('click', renderInspect);

    // localStorage 编辑
    function renderStorage() {
        var box = $('#storage-list');
        box.innerHTML = '';
        var items = api.listStorage();
        if (!items.length) {
            box.innerHTML = '<div class="item-row"><span class="note">localStorage 为空</span></div>';
            return;
        }
        items.forEach(function (item) {
            var el = document.createElement('div');
            el.className = 'item-row';
            var k = document.createElement('span');
            k.className = 'item-key';
            k.title = item.key;
            k.textContent = item.key + ' (' + item.length + ')';

            var inp = document.createElement('input');
            inp.value = item.value.slice(0, 500);
            inp.style.width = '140px';

            var save = document.createElement('button');
            save.textContent = '保存';
            save.addEventListener('click', function () {
                try {
                    api.setStorage(item.key, inp.value);
                    setStatus('已保存 localStorage[' + item.key + ']');
                } catch (e) { setStatus(e.message); }
            });
            el.appendChild(k);
            el.appendChild(inp);
            el.appendChild(save);
            box.appendChild(el);
        });
    }
    $('#storage-refresh').addEventListener('click', renderStorage);

    window.addEventListener('keydown', function (e) {
        if (e.shiftKey && e.key === 'F8') {
            e.preventDefault();
            assist.togglePanel();
        }
    });

    function mount() {
        if (document.body) document.body.appendChild(host);
        else document.addEventListener('DOMContentLoaded', function () { document.body.appendChild(host); });
    }
    mount();
}());
