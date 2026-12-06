# -*- coding: utf-8 -*-
"""Ren'Py runtime: local text cache and scalar-only, session-bound commands."""
import os
import re
import json
import time
import uuid
import math

class Runtime(object):
    # 这些是引擎控制状态，不是游戏剧情变量；编辑会破坏菜单、光标或版本分支。
    RESERVED = frozenset(('PY2', 'main_menu', 'mouse_visible', 'suppress_overlay'))

    def __init__(self, directory, config):
        self.directory = directory
        self.config = config
        self.session = uuid.uuid4().hex
        self.dictionary = {}
        self.target_set = set()
        self.missing = []
        self.missing_set = set()
        self.missing_dirty = True
        self.locks = {}
        self.ack = None
        self.error = None
        self.last = 0
        self.dict_stat = None
        self.after_edit = None
        self.reload()

    def path(self, name):
        path = os.path.join(self.directory, name)
        if os.path.islink(self.directory) or os.path.islink(path):
            raise ValueError('辅助文件不能是符号链接')
        return path

    def read(self, name):
        path = self.path(name)
        if os.path.getsize(path) > 32 * 1024 * 1024:
            raise ValueError('辅助文件过大')
        with open(path, 'rb') as stream:
            return json.loads(stream.read().decode('utf-8'))

    def write(self, name, value):
        path = self.path(name)
        temporary = self.path(name.replace('.json', '.tmp'))
        with open(temporary, 'wb') as stream:
            stream.write(json.dumps(value, ensure_ascii=False, allow_nan=False).encode('utf-8'))
        getattr(os, "replace", os.rename)(temporary, path)

    def reload(self):
        try:
            file_path = self.path('translations.json')
            st = os.stat(file_path)
            sig = (st.st_mtime, st.st_size)
            if sig == self.dict_stat:
                return
            dictionary = self.read('translations.json')
        except Exception as exception:
            # 译文损坏或超限时保留已有字典，不阻断游戏与独立作弊功能。
            self.error = str(exception)
            return
        if isinstance(dictionary, dict) and all(isinstance(k, str) and isinstance(v, str) for k, v in dictionary.items()):
            self.dictionary = dictionary
            self.target_set = set(dictionary.values())
            self.dict_stat = sig
            before = len(self.missing)
            self.missing = [x for x in self.missing if x not in dictionary and x not in self.target_set]
            if len(self.missing) != before:
                self.missing_set = set(self.missing)
                self.missing_dirty = True

    def translate(self, text):
        if not isinstance(text, str) or not self.config.get('translation'):
            return text
        if text in self.dictionary:
            return self.dictionary[text]
        if 0 < len(text) <= 4096 and any(x.isalpha() for x in text) and text not in self.missing_set and text not in self.target_set:
            self.missing.append(text)
            self.missing_set.add(text)
            if len(self.missing) > 5000:
                dropped = self.missing.pop(0)
                self.missing_set.discard(dropped)
            self.missing_dirty = True
        return text

    @staticmethod
    def scalar(value):
        return type(value) in (bool, int, float, str) and (not isinstance(value, str) or len(value) <= 4096) and (not isinstance(value, (int, float)) or (math.isfinite(value) and abs(value) <= 10**12))

    # 嵌套一层：`store.变量` 是 dict/list 时，把里面的标量也暴露出来，
    # 路径写成 `名字.键` 或 `名字[序号]`。更深层不展开，避免把整个游戏状态搬进面板。
    def flatten(self, store, limit=10000):
        rows = {}
        for name, value in vars(store).items():
            if name.startswith('_') or name in self.RESERVED:
                continue
            if self.scalar(value):
                rows[name] = value
            elif isinstance(value, dict):
                for key, item in list(value.items())[:2000]:
                    if isinstance(key, (str, int)) and self.scalar(item):
                        rows['%s.%s' % (name, key)] = item
            elif isinstance(value, list):
                for index, item in enumerate(value[:200]):
                    if self.scalar(item):
                        rows['%s[%d]' % (name, index)] = item
        return dict(sorted(rows.items())[:limit])

    def place(self, store, path, value):
        match = re.match(r'^([A-Za-z_]\w*)(?:\.([^.\[\]]+)|\[(\d+)\])?$', path)
        if not match:
            raise ValueError('变量路径无效')
        name, key, index = match.group(1), match.group(2), match.group(3)
        if key is None and index is None:
            # 顶层变量：直接写 store。
            setattr(store, name, value)
            return
        container = getattr(store, name)
        if index is not None:
            if not isinstance(container, list):
                raise ValueError('目标不是列表')
            container[int(index)] = value
        else:
            if not isinstance(container, dict):
                raise ValueError('目标不是字典')
            for existing in container:
                if str(existing) == key:
                    container[existing] = value
                    return
            raise ValueError('键不存在')

    def reset(self, *args):
        self.locks.clear()
        self.session = uuid.uuid4().hex
        self.ack = None
        self.error = None

    def tick(self, store, ready=True):
        if time.time() - self.last < .25:
            return
        self.last = time.time()
        try:
            self.reload()
            if self.missing_dirty:
                self.write('missing.json', self.missing)
                self.missing_dirty = False
            if not self.config.get('cheats'):
                return
            variables = self.flatten(store)
            changed = False
            for key, value in list(self.locks.items()):
                if not ready or key not in variables or type(variables[key]) is not type(value):
                    del self.locks[key]
                else:
                    changed = changed or variables[key] != value
                    try:
                        self.place(store, key, value)
                        variables[key] = value
                    except Exception:
                        del self.locks[key]
            command_path = self.path('command.json')
            if os.path.exists(command_path):
                command = self.read('command.json')
                identifier = command.get('id')
                if identifier != self.ack and command.get('session') == self.session and command.get('identity') == self.config.get('identity') and time.time() <= command.get('expires', 0) <= time.time() + 10:
                    self.ack = identifier
                    self.error = None
                    try:
                        if not ready:
                            raise ValueError('请先进入游戏')
                        action, key, value = command.get('action'), command.get('key'), command.get('value')
                        if action == 'reset':
                            self.locks.clear()
                        elif key not in variables:
                            raise ValueError('变量不存在或不是简单值')
                        elif action == 'unlock':
                            self.locks.pop(key, None)
                        elif action in ('set', 'lock'):
                            if type(variables[key]) is float and type(value) in (int, float):
                                value = float(value)
                            if not self.scalar(value) or type(value) is not type(variables[key]):
                                raise ValueError('目标值的类型与原变量不一致')
                            self.place(store, key, value)
                            variables[key] = value
                            changed = True
                            if action == 'lock':
                                self.locks[key] = value
                            else:
                                self.locks.pop(key, None)
                        else:
                            raise ValueError('不支持的操作')
                    except Exception as exception:
                        self.error = str(exception)
            if changed and self.after_edit:
                self.after_edit()
            self.write('state.json', dict(identity=self.config['identity'], session=self.session, updated=time.time(), ready=ready,
                variables=[dict(key=k, name=k, value=v, locked=k in self.locks) for k, v in sorted(variables.items())], ack=self.ack, error=self.error))
        except Exception as exception:
            self.error = str(exception)


def _extract_runtime_texts(renpy, runtime):
    try:
        script = getattr(getattr(renpy, 'game', None), 'script', None)
        stmts = getattr(script, 'all_stmts', None)
        if not stmts:
            return
        seen = set()
        extracted = []
        for node in stmts:
            what = getattr(node, 'what', None)
            if isinstance(what, str) and 0 < len(what) <= 4096 and what not in seen:
                seen.add(what)
                extracted.append(what)
            items = getattr(node, 'items', None)
            if isinstance(items, (list, tuple)):
                for item in items:
                    if isinstance(item, (list, tuple)) and item and isinstance(item[0], str):
                        caption = item[0]
                        if 0 < len(caption) <= 4096 and caption not in seen:
                            seen.add(caption)
                            extracted.append(caption)
            if len(extracted) >= 80000:
                break
        if extracted:
            runtime.write('extracted.json', extracted)
    except Exception:
        pass


def install(renpy):
    directory = os.path.join(renpy.config.gamedir, '.tsumigeya-assist')
    with open(os.path.join(directory, 'config.json'), 'rb') as stream:
        runtime = Runtime(directory, json.loads(stream.read().decode('utf-8')))
    if runtime.config.get('translation'):
        _extract_runtime_texts(renpy, runtime)
    def after_edit():
        # 交互中外部写入的变量也要在本句存档后保留，不能被读档的语句回滚撤销。
        renpy.retain_after_load()
        renpy.restart_interaction()
    runtime.after_edit = after_edit
    original_text = renpy.config.replace_text
    def replace(text):
        return runtime.translate(original_text(text) if original_text else text)
    renpy.config.replace_text = replace
    def periodic():
        runtime.tick(renpy.store, ready=not renpy.store.main_menu)
    # 添加回调而不是取代游戏原有回调，所有状态留在模块中，不进入存档。
    renpy.config.periodic_callbacks.append(periodic)
    renpy.config.after_load_callbacks.append(runtime.reset)
    renpy.config.start_callbacks.append(runtime.reset)
    return runtime
