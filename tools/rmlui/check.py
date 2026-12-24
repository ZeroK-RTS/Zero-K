#!/usr/bin/env python3
"""Finds the usual mistakes in Zero-K's RmlUi widgets, documents and styles.

Run: python3 tools/rmlui/check.py [repository]
Reads files only and needs nothing but Python. Prints file:line, the kind of
mistake and what is wrong. Exits with 1 if it found something.
"""

import collections
import os
import re
import sys
import xml.parsers.expat

EVENT_ATTR = 'data-event-'
VIEWS = {'attr', 'attrif', 'class', 'if', 'visible', 'rml', 'style', 'text', 'value', 'checked', 'alias', 'for', 'event', 'model'}

PROPERTIES = set('''
margin margin-top margin-right margin-bottom margin-left padding padding-top padding-right padding-bottom padding-left
border border-top border-right border-bottom border-left border-width border-color border-radius
border-top-width border-right-width border-bottom-width border-left-width
border-top-color border-right-color border-bottom-color border-left-color
border-top-left-radius border-top-right-radius border-bottom-right-radius border-bottom-left-radius
display position top right bottom left inset float clear box-sizing z-index width min-width max-width height min-height max-height
line-height vertical-align overflow overflow-x overflow-y clip visibility text-overflow
background background-color color caret-color image-color opacity
font font-family font-style font-weight font-size font-kerning letter-spacing font-effect
text-align text-decoration text-transform white-space word-break gap row-gap column-gap
cursor drag tab-index focus nav nav-up nav-right nav-down nav-left scrollbar-margin overscroll-behavior pointer-events
perspective perspective-origin perspective-origin-x perspective-origin-y
transform transform-origin transform-origin-x transform-origin-y transform-origin-z transition animation
decorator mask-image filter backdrop-filter box-shadow fill-image
align-content align-items align-self flex flex-flow flex-basis flex-direction flex-grow flex-shrink flex-wrap justify-content
'''.split())
LENGTHS = {'top', 'right', 'bottom', 'left', 'width', 'height', 'min-width', 'max-width', 'min-height', 'max-height', 'font-size'}
AT_RULES = {'keyframes', 'media', 'decorator', 'spritesheet'}

# What rts/Rml/SolLua/bind in the engine gives to elements and documents.
ELEMENT_METHODS = set('''
AddEventListener AppendChild Blur Click DispatchEvent Focus GetAttribute GetElementById GetElementsByTagName QuerySelector
QuerySelectorAll Matches HasAttribute HasChildNodes InsertBefore IsClassSet RemoveAttribute RemoveChild ReplaceChild ScrollIntoView
SetAttribute SetClass GetElementsByClassName Clone Closest SetPseudoClass IsPseudoClassSet ArePseudoClassesSet
GetActivePseudoClasses IsPointWithinElement ProcessDefaultAction IsVisible GetValue GetChild
PullToFront PushToBack Show Hide Close CreateElement CreateTextNode ReloadStyleSheet LoadInlineScript LoadExternalScript
UpdateDocument AppendToStyleSheet
'''.split())

# Only on the real widgetHandler, which widgets with handler = true get, and only on the wrapper that all others get.
HANDLER_ONLY = {'knownWidgets', 'widgets', 'commands', 'customCommands', 'EnableWidget', 'DisableWidget', 'ToggleWidget', 'RemoveWidgetCallIn'}
WRAPPER_ONLY = {'RemoveCallIn', 'GetCommands', 'AddAction', 'RemoveAction', 'AddLayoutCommand', 'IsMouseOwner', 'DisownMouse'}

LUA_TOKEN = re.compile(r'''
	(?P<skip>--\[(?P<c>=*)\[.*?\](?P=c)\]|--[^\n]*|\s+)
	|(?P<str>\[(?P<s>=*)\[.*?\](?P=s)\]|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')
	|(?P<name>[A-Za-z_]\w*)
	|(?P<num>0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+)
	|(?P<op>\.\.\.|\.\.|[=~<>]=|.)
''', re.S | re.X)

found = []


def report(path, line, kind, text):
	found.append((path, line, kind, text))


class Token(str):
	__slots__ = ('kind', 'line')


def tokenize(src):
	tokens = []
	line, last = 1, 0
	for m in LUA_TOKEN.finditer(src):
		if m.lastgroup is None or m.group('skip') is not None:
			continue
		line += src.count('\n', last, m.start())
		last = m.start()
		kind = next(k for k in ('str', 'name', 'num', 'op') if m.group(k) is not None)
		text = m.group(kind)
		if kind == 'str':
			text = re.sub(r'^\[(=*)\[(.*)\]\1\]$', r'\2', text, flags=re.S) if text[0] == '[' else text[1:-1]
		token = Token(text)
		token.kind, token.line = kind, line
		tokens.append(token)
	return tokens


class Lua:
	"""One widget: its tokens, function nesting, bracket pairs and data model."""

	def __init__(self, path, src):
		self.path = path
		self.t = tokenize(src)
		self.depth, self.close = [], {}
		blocks, brackets = [], []
		functions = 0
		for i, tok in enumerate(self.t):
			if tok.kind == 'name':
				if tok == 'function':
					blocks.append(tok)
					functions += 1
				elif tok in ('if', 'do', 'repeat'):
					blocks.append(tok)
				elif tok in ('end', 'until') and blocks:
					functions -= blocks.pop() == 'function'
			elif tok.kind == 'op':
				if tok in '([{':
					brackets.append(i)
				elif tok in ')]}' and brackets:
					self.close[brackets.pop()] = i
			self.depth.append(functions)
		self.constants = {}
		for i in range(len(self.t) - 2):
			if self.t[i].kind == 'name' and self.op(i + 1, '=') and self.t[i + 2].kind == 'str' and not self.op(i + 3, '..'):
				self.constants.setdefault(str(self.t[i]), str(self.t[i + 2]))
		self.keys, self.functions, self.types = set(), {}, {}
		self.models = {}
		self.model_var = self.handle = None
		self.open_ended = False  # some model keys are computed, so unknown keys prove nothing

	def op(self, i, text):
		return 0 <= i < len(self.t) and self.t[i].kind == 'op' and self.t[i] == text

	def name(self, i, text=None):
		return 0 <= i < len(self.t) and self.t[i].kind == 'name' and (text is None or self.t[i] == text)

	def seq(self, i, *texts):
		return i + len(texts) <= len(self.t) and all(a is None or self.t[i + k] == a for k, a in enumerate(texts))

	def calls(self, method):
		return [i for i in range(1, len(self.t) - 1) if self.t[i] == method and self.name(i) and self.t[i - 1] in (':', '.') and self.op(i + 1, '(')]

	def value(self, i):
		tok = self.t[i]
		return str(tok) if tok.kind == 'str' else self.constants.get(str(tok))

	def add_key(self, key, i):
		"""Remembers the model entry whose value starts at token i."""
		self.keys.add(key)
		if self.name(i, 'function'):
			args = [str(a) for a in self.t[i + 2:self.close.get(i + 1, i + 2)] if a != ',']
			self.functions[key] = args
		elif self.t[i].kind in ('str', 'num'):
			self.types.setdefault(key, self.t[i].kind)

	def read_table(self, start):
		i = start + 1
		end = self.close.get(start, start)
		while i < end:
			if self.name(i) and self.op(i + 1, '='):
				self.add_key(str(self.t[i]), i + 2)
				i += 2
			elif self.op(i, '[') and self.t[i + 1].kind == 'str' and self.op(i + 3, '='):
				self.add_key(str(self.t[i + 1]), i + 4)
				i += 4
			block = 0
			while i < end and not (block == 0 and self.t[i] in (',', ';') and self.t[i].kind == 'op'):
				if self.name(i) and self.t[i] in ('function', 'if', 'do', 'repeat'):
					block += 1
				elif self.name(i) and self.t[i] in ('end', 'until'):
					block -= 1
				i = self.close.get(i, i) + 1 if self.op(i, '{') or self.op(i, '(') else i + 1
			i += 1

	def read_model(self):
		for i in self.calls('OpenDataModel'):
			model = self.value(i + 2)
			if model:
				self.models[model] = self.t[i].line
			k = i - 2
			while self.t[k - 1] in ('.', ':'):
				k -= 2
			if self.op(k - 1, '=') and self.name(k - 2):
				self.handle = str(self.t[k - 2])
			else:
				report(self.path, self.t[i].line, 'handle', 'the handle that OpenDataModel returns is thrown away')
			if self.op(i + 4, '{'):
				self.read_table(i + 4)
			elif self.name(i + 4):
				self.model_var = str(self.t[i + 4])
		if not self.model_var:
			return
		var = self.model_var
		declared = False
		for i in range(len(self.t) - 3):
			if not self.name(i, var) or self.t[i - 1] in ('.', ':'):
				if self.name(i, 'function') and self.seq(i + 1, var, '.'):
					self.keys.add(str(self.t[i + 3]))
					self.functions[str(self.t[i + 3])] = [str(a) for a in self.t[i + 5:self.close.get(i + 4, i + 5)] if a != ',']
				continue
			if self.op(i + 1, '=') and self.op(i + 2, '{'):
				self.read_table(i + 2)
				if self.name(i - 1, 'local') and not declared:
					for k in range(i + 3, self.close.get(i + 2, i)):
						if self.name(k, var) and self.t[k - 1] not in ('.', ':') and self.op(k + 1, '.'):
							report(self.path, self.t[k].line, 'scope', f'"{var}" is still nil inside its own "local {var} = {{"; declare it first')
							break
			elif self.op(i + 1, '.') and self.op(i + 3, '=') and self.depth[i] == 0:
				self.add_key(str(self.t[i + 2]), i + 4)
			elif self.op(i + 1, '[') and not (self.t[i + 2].kind == 'str' and self.op(i + 3, ']')):
				self.open_ended = True
			declared = declared or self.name(i - 1, 'local')

	def read_window(self, files):
		"""Reads the parameters of RmlWindow.New from LuaUI/Headers/rmlui/window.lua."""
		for i in self.calls('New'):
			if self.t[i - 2] != 'RmlWindow' or not self.op(i + 4, '{'):
				continue
			for k in range(i + 5, self.close.get(i + 4, i)):
				if not self.op(k + 1, '='):
					continue
				if self.name(k, 'modelName') and self.value(k + 2):
					self.models[self.value(k + 2)] = self.t[k].line
				elif self.name(k, 'model') and self.op(k + 2, '{'):
					self.read_table(k + 2)
				elif self.name(k, 'translations'):
					self.keys.add('t')
				elif self.name(k, 'document') and self.value(k + 2) and self.value(k + 2).lower() not in files:
					report(self.path, self.t[k].line, 'path', f'there is no file "{self.value(k + 2)}"')
			if self.models:
				for k in self.calls('Set'):
					if self.t[k + 2].kind == 'str' and self.op(k + 3, ',') and self.t[k + 2] not in self.keys:
						report(self.path, self.t[k].line, 'model key', f'"{self.t[k + 2]}" is not in the data model, so this assignment is an error')

	def dirty_keys(self):
		keys = set()
		for i in range(len(self.t) - 3):
			if self.name(i) and self.t[i] in ('__SetDirty', 'MarkDirty') and self.op(i + 1, '('):
				keys.update(str(a) for a in self.t[i + 2:self.close.get(i + 1, i + 2)] if a.kind == 'str')
			elif self.handle and self.name(i, self.handle) and self.op(i + 1, '.'):
				keys.add(str(self.t[i + 2]))
		return keys


def check_widget(lua, files):
	t, path = lua.t, lua.path

	def bad(i, kind, text):
		report(path, t[i].line, kind, text)

	if not any(lua.seq(i, 'widget', op, 'GetInfo') for i in range(len(t)) for op in (':', '.')):
		report(path, 1, 'no GetInfo', 'every file in LuaUI/Widgets/ is loaded as a widget; shared code belongs in LuaUI/Headers/rmlui/')
		return
	lua.read_window(files)
	window_models = dict(lua.models)  # the window helper opens, shows and closes these itself
	lua.read_model()

	for i in range(len(t)):
		if 'rmlui' in path and not path.endswith('gui_rmlui_switch.lua') and lua.seq(i, 'alwaysStart', '=', 'true'):
			bad(i, 'load', 'alwaysStart overrides enabled = false, so the port runs next to the original')
	declared = any(lua.name(i, 'options') and lua.op(i + 1, '=') for i in range(len(t)))
	for i in range(1, len(t)):
		if not declared and lua.seq(i, 'options', '.') and t[i - 1] not in ('.', ':'):
			bad(i, 'options', 'the widget has no options table')
	handler = any(lua.seq(i, 'handler', '=', 'true') for i in range(len(t)))
	elements, model_tables = set(), set()
	for i in range(1, len(t) - 2):
		if t[i].kind != 'name':
			continue
		if t[i] == 'WG' and lua.depth[i] == 0 and lua.op(i + 1, '.') and t[i - 1] not in ('.', '(', '=', 'or', 'and', 'not', 'if'):
			k = i + 1
			while lua.op(k, '.'):
				k += 2
			if lua.op(k, '=') and not lua.seq(k + 1, 'WG', '.', str(t[i + 2]), 'or'):
				bad(i, 'load', f'WG.{t[i + 2]} is overwritten when the file loads, even if the widget is off')
		if t[i] in ('GetElementById', 'LoadDocument', 'QuerySelector') and lua.op(i + 1, '('):
			k = i - 1
			while lua.name(k - 1) or lua.op(k, ':') or lua.op(k, '.'):
				k -= 1
				if lua.op(k - 1, '='):
					elements.add(str(t[k - 2]))
					break
		if t[i] == 'Include' and lua.op(i + 1, '(') and t[i + 2].kind == 'str' and t[i + 3] in (')', ','):
			if t[i + 2].lower() not in files:
				bad(i, 'path', f'VFS.Include: there is no file "{t[i + 2]}"; paths start at the root of the game')
		if t[i] == 'widgetHandler' and t[i + 1] in (':', '.'):
			if handler and t[i + 2] in WRAPPER_ONLY:
				bad(i, 'handler', f'widgetHandler:{t[i + 2]} does not exist for widgets with handler = true')
			elif handler and lua.seq(i + 2, 'RemoveWidget', '(', ')'):
				bad(i, 'handler', 'RemoveWidget() needs the widget for widgets with handler = true')
			elif not handler and t[i + 2] in HANDLER_ONLY:
				bad(i, 'handler', f'widgetHandler.{t[i + 2]} exists only for widgets with handler = true')

	tested = {(str(t[i]), str(t[i + 2])) for i in range(len(t) - 3) if lua.op(i + 1, '.') and lua.name(i + 3) and t[i + 3] in ('then', 'and')}
	for i in range(1, len(t) - 2):
		if lua.op(i, ':') and lua.name(i - 1) and t[i - 1] in elements and lua.op(i + 2, '(') and t[i + 1] not in ELEMENT_METHODS \
				and (str(t[i - 1]), str(t[i + 1])) not in tested:
			bad(i, 'method', f'elements have no {t[i + 1]}(); use .style for properties')
		if lua.name(i) and lua.op(i + 1, '='):
			model_tables.discard(str(t[i]))
			if lua.handle and lua.seq(i + 2, lua.handle, '.') and not lua.op(i + 5, '.') and not lua.op(i + 5, ':') and not lua.types.get(str(t[i + 4])):
				model_tables.add(str(t[i]))
		if lua.op(i, '#') and lua.name(i + 1):
			if t[i + 1] in model_tables or (lua.handle and lua.seq(i + 1, lua.handle, '.')):
				bad(i, 'length', f'# of a table read through the handle is always 0; take it from {lua.handle}:__GetTable()')
	for i in lua.calls('__GetTable'):
		if not lua.op(i + 2, ')'):
			bad(i, 'handle', '__GetTable takes no key and returns the whole model')

	removed = {lua.value(i + 2) for i in lua.calls('RemoveDataModel')}
	for model, line in lua.models.items():
		if model not in removed and model not in window_models:
			report(path, line, 'leak', f'data model "{model}" is never removed')
	loads = lua.calls('LoadDocument')
	if loads and not lua.calls('Close'):
		bad(loads[0], 'leak', 'the document is never closed')
	if len(lua.models) > len(window_models) and not loads:
		report(path, min(lua.models.values()), 'hidden', 'opens a data model but never loads a document')
	elif loads and not lua.calls('Show'):
		bad(loads[0], 'hidden', 'the document is never shown')
	for i in loads:
		doc = lua.value(i + 2)
		if doc and doc.lower() not in files:
			bad(i, 'path', f'LoadDocument: there is no file "{doc}"')

	if lua.keys and lua.handle and not lua.open_ended:
		for i in range(1, len(t) - 3):
			if lua.name(i, lua.handle) and t[i - 1] not in ('.', ':') and lua.op(i + 1, '.') and lua.op(i + 3, '=') and t[i + 2] not in lua.keys:
				bad(i, 'model key', f'"{t[i + 2]}" is not in the data model, so this assignment is an error')


def unmarked_writes(lua, bound):
	"""Writes to the plain model table that nothing in the widget ever marks dirty."""
	if not lua.model_var:
		return
	t, dirty, seen = lua.t, lua.dirty_keys(), set()
	for i in range(len(t) - 4):
		if lua.name(i, lua.model_var) and lua.depth[i] > 0:
			key = str(t[i + 2]) if lua.op(i + 1, '.') and lua.op(i + 3, '=') else \
				str(t[i + 2]) if lua.op(i + 1, '[') and t[i + 2].kind == 'str' and lua.op(i + 4, '=') else None
			if key in bound and key not in dirty and key not in seen:
				seen.add(key)
				report(lua.path, t[i].line, 'not dirty', f'"{key}" is written to the plain table and never marked dirty')


COMMENT = re.compile(r'/\*.*?\*/', re.S)


def check_styles(path, css, first_line, base, files):
	"""Checks one style sheet and returns the simple selectors of its rules, like '#window.visible'."""
	css = COMMENT.sub(lambda m: re.sub(r'[^\n]', ' ', m.group()), css)

	def bad(pos, kind, text):
		report(path, first_line + css.count('\n', 0, pos), kind, text)

	for m in re.finditer(r'@([\w-]+)', css):
		if m.group(1) not in AT_RULES:
			bad(m.start(), 'rcss', f'RCSS has no @{m.group(1)}')
	at_blocks = [m.span() for m in re.finditer(r'@(?:spritesheet|decorator)[^{]*\{[^}]*\}', css)]
	for m in re.finditer(r'(?<=[{;}])\s*([\w-]+)\s*:([^;{}]*)(?=[;}])', css):
		start = m.start(1)
		if any(a <= start < b for a, b in at_blocks):
			continue
		check_property(m.group(1), m.group(2), lambda kind, text: bad(start, kind, text), base, files)
	return {part for rule in re.findall(r'(?:^|[{};])([^{};]*)(?=\{)', css) for part in re.split(r'[\s,>+~]+', rule) if part}


def check_property(prop, value, bad, base, files):
	if prop not in PROPERTIES:
		bad('rcss', f'RCSS has no property "{prop}"')
		return
	if 'url(' in value:
		bad('rcss', f'RCSS has no url(): "{value.strip()}"')
	if prop.startswith('border') and re.search(r'\b(solid|dashed|dotted|none)\b', value):
		bad('rcss', f'borders have no style: "{value.strip()}"')
	if prop == 'display' and value.strip() in ('grid', 'inline-grid'):
		bad('rcss', 'there is no display: grid')
	if re.search(r'rgba\([^)]*,\s*0?\.\d+\s*\)', value):
		bad('rcss', f'alpha goes from 0 to 255: "{value.strip()}"')
	if prop == 'decorator':
		for image in re.findall(r'\bimage\(\s*([^\s,)]+)', value):
			if '.' in image and resolve(base, image).lower() not in files:
				bad('path', f'there is no file "{resolve(base, image)}"')


def resolve(document, path):
	"""RmlUi's SystemInterface::JoinPath."""
	if path.startswith('/'):
		return path[1:]
	return os.path.normpath(os.path.join(os.path.dirname(document), path)).replace(os.sep, '/')


def identifiers(expression):
	expression = re.sub(r"'(?:\\.|[^'\\])*'", "''", expression)
	return [m.group(1) for m in re.finditer(r'(?<![\w.])([A-Za-z_]\w*)', expression)
		if m.group(1) not in ('true', 'false', 'ev') and not re.match(r'\s*\(', expression[m.end():]) and expression[:m.start()].rstrip()[-1:] != '|']


class Document:
	def __init__(self, path, src, files, models, styles):
		self.path, self.files, self.models, self.styles = path, files, models, styles
		self.stack = []
		self.selectors = set()
		self.class_uses = []
		self.bound = collections.defaultdict(set)
		self.has_font = False
		self.style = None
		self.parser = p = xml.parsers.expat.ParserCreate()
		p.ordered_attributes = False
		p.StartElementHandler, p.EndElementHandler, p.CharacterDataHandler = self.start, self.end, self.text
		p.UseForeignDTD(True)
		p.SkippedEntityHandler = lambda *_: None
		try:
			p.Parse(src.encode(), True)
		except xml.parsers.expat.ExpatError as e:
			report(path, e.lineno, 'xml', f'not well formed: {e}')
			return
		for line, name, tag, names in self.class_uses:
			if not any(self.matches(selector, name, tag, names) for selector in self.selectors):
				report(path, line, 'class', f'data-class-{name}: no style rule for .{name} fits this element')
		if not self.has_font:
			report(path, 1, 'font', 'no font-family: link the theme')

	@staticmethod
	def matches(selector, name, tag, names):
		selector = re.sub(r':[\w-]+(\([^)]*\))?', '', selector)
		parts = re.findall(r'[.#]?[\w-]+', selector)
		return '.' + name in parts and all(part in names or part == tag for part in parts)

	def bad(self, kind, text):
		report(self.path, self.parser.CurrentLineNumber, kind, text)

	def scope(self):
		for entry in reversed(self.stack):
			if entry['model']:
				return entry['model']
		return None

	def loop_names(self):
		return {name for entry in self.stack for name in entry['loop']}

	def expression(self, text, skip=()):
		"""Checks that all names in a data expression exist. Returns the top-level model keys it uses."""
		model = self.scope()
		if not model:
			self.bad('model', f'"{text}" is outside every data-model')
			return []
		lua = self.models.get(model)
		loops = self.loop_names()
		used = []
		for name in identifiers(text):
			if name in loops or name in skip:
				continue
			used.append(name)
			self.bound[model].add(name)
			if lua and name not in lua.keys and not lua.open_ended:
				self.bad('model key', f'"{name}" is not in data model "{model}"')
		return used

	def start(self, tag, attrs):
		entry = {'tag': tag, 'model': attrs.get('data-model'), 'loop': [], 'index': None}
		self.stack.append(entry)
		if tag == 'style':
			self.style = [self.parser.CurrentLineNumber, '']
		if entry['model'] and entry['model'] not in self.models:
			self.bad('model', f'no widget opens data model "{entry["model"]}"')
		if 'data-for' in attrs:
			names, _, source = attrs['data-for'].rpartition(':')
			names = [n.strip() for n in names.split(',') if n.strip()]
			self.expression(source)
			entry['loop'] = names + ([] if len(names) > 1 else ['it_index'])
			entry['index'] = entry['loop'][-1]
		names = {'.' + c for c in attrs.get('class', '').split()} | {'#' + attrs.get('id', '')}
		names |= {'.' + name[11:] for name in attrs if name.startswith('data-class-')}
		for name, value in attrs.items():
			if name.startswith('data-class-'):
				self.class_uses.append((self.parser.CurrentLineNumber, name[11:], tag, names))
			self.attribute(tag, name, value)

	def attribute(self, tag, name, value):
		if '{{' in value:
			self.bad('braces', f'{name}="{value}": {{{{ }}}} only works in text; use {name if name.startswith("data-") else "data-attr-" + name}="{value.strip("{} ")}"')
			return
		if name == 'title':
			self.bad('title', 'RmlUi ignores title; Zero-K uses the attribute tooltip')
		if tag == 'link' and name == 'href':
			path = resolve(self.path, value)
			if path.lower() not in self.files:
				self.bad('path', f'there is no file "{path}"')
			elif path in self.styles:
				self.selectors |= self.styles[path]['selectors']
				self.has_font = self.has_font or self.styles[path]['font']
		elif name == 'src' and tag in ('img', 'texture') and not re.match(r'[#$!%:]', value):
			path = resolve(self.path, value) if tag == 'img' else value
			if path.lower() not in self.files:
				self.bad('path', f'there is no file "{path}"')
		elif name == 'src' and tag == 'img':
			self.bad('path', f'"{value}" is an engine texture; use <texture>')
		elif name == 'style':
			for prop, _, text in (d.partition(':') for d in value.split(';') if d.strip()):
				check_property(prop.strip(), text, self.bad, self.path, self.files)
		elif name.startswith('data-') and name not in ('data-for', 'data-model'):
			self.binding(tag, name, value)

	def binding(self, tag, name, value):
		view, _, modifier = name[5:].partition('-')
		if view not in VIEWS:
			self.bad('event', f'RmlUi ignores {name}; events are data-event-{view}')
			view, modifier = 'event', view
		if view == 'event':
			self.event(value)
			return
		used = self.expression(value)
		lua = self.models.get(self.scope())
		simple = lua.types.get(value.strip()) if lua and used else None
		if view in ('class', 'if', 'visible') and simple == 'str':
			self.bad('bool', f'{name}="{value}": a text is never true; compare it with \'\'')
		if view == 'style':
			if modifier not in PROPERTIES:
				self.bad('rcss', f'RCSS has no property "{modifier}"')
			elif modifier in LENGTHS and simple == 'num':
				self.bad('rcss', f'{name}="{value}": a length needs a unit')
		if view == 'attr' and modifier == 'src' and tag == 'img' and not re.search(r"(^|\?)\s*'/", value):
			self.bad('path', f'<img> looks for "{value}" next to the document; write \'/\' + in front')

	def event(self, value):
		model = self.scope()
		lua = self.models.get(model)
		loops = {entry['index'] for entry in self.stack if entry['index']}
		calls = re.findall(r'(?<![\w|])([A-Za-z_]\w*)\s*\(((?:\'[^\']*\'|[^()\'])*)\)', value)
		if not calls and '=' not in value:
			self.bad('event', f'"{value}" calls nothing; write {value.strip()}()')
		self.expression(value, skip=() if calls or '=' in value else identifiers(value))
		for function, args in calls:
			args = [a.strip() for a in re.sub(r"'[^']*'", "''", args).split(',') if a.strip()]
			for arg in args:
				if arg in loops:
					self.bad('index', f'{function}({arg}): data-for counts from 0; pass {arg} + 1')
			if not lua:
				continue
			if function not in lua.functions:
				self.bad('model key', f'data model "{model}" has no function "{function}"')
				continue
			params = lua.functions[function]
			if args and '...' not in params and len(params) <= len(args):
				self.bad('arguments', f'{function}({", ".join(params)}) gets the event before the {len(args)} argument(s) given here')

	def text(self, data):
		if self.style is not None:
			self.style[1] += data
			return
		for expression in re.findall(r'\{\{(.*?)\}\}', data):
			self.expression(expression)

	def end(self, tag):
		if tag == 'style' and self.style is not None:
			line, css = self.style
			self.style = None
			self.selectors |= check_styles(self.path, css, line, self.path, self.files)
			self.has_font = self.has_font or 'font-family' in css
		self.stack.pop()


def main():
	root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
	files = set()
	widgets, documents, sheets = [], [], []
	for folder, dirs, names in os.walk(root):
		dirs[:] = [d for d in dirs if not d.startswith('.')]
		base = os.path.relpath(folder, root).replace(os.sep, '/')
		base = '' if base == '.' else base + '/'
		for name in names:
			path = base + name
			files.add(path.lower())
			if name.endswith('.rml') and base.startswith('LuaUI/'):
				documents.append(path)
			elif name.endswith('.rcss') and base.startswith('LuaUI/'):
				sheets.append(path)
			elif name.endswith('.lua') and base == 'LuaUI/Widgets/':
				widgets.append(path)

	def read(path):
		with open(os.path.join(root, path), encoding='utf-8', errors='replace') as f:
			return f.read()

	models, checked, unsized = {}, [], set()
	for path in sorted(widgets):
		src = read(path)
		if 'rmlui' not in path and 'OpenDataModel' not in src and 'RmlWindow.New' not in src:
			continue
		lua = Lua(path, src)
		check_widget(lua, files)
		checked.append(lua)
		if 'rmlui' in path and 'LoadDocument' in src and not re.search(r'\bdocument\.style\.width\b', src):
			unsized.update(re.findall(r'[\w/]+\.rml\b', src))
		for model, line in lua.models.items():
			if model in models:
				report(path, line, 'model', f'data model "{model}" is also opened by {models[model].path}')
			models[model] = lua

	styles = {}
	for path in sorted(sheets):
		css = read(path)
		styles[path] = {'selectors': check_styles(path, css, 1, path, files), 'font': bool(re.search(r'\bfont-family\s*:', css))}
	bound = collections.defaultdict(set)
	for path in sorted(documents):
		if path in unsized and re.search(r'<body(?![^>]*\bclass=)', read(path)):
			report(path, 1, 'body', 'the body has no size, so right, bottom and % place panels off the screen: use class zk-screen')
		if path in unsized and '<texture' in read(path):
			report(path, 1, 'path', 'the engine draws nothing when a <texture> gets its src and its size at the same time; use <img src="/...">')
		for model, keys in Document(path, read(path), files, models, styles).bound.items():
			bound[model] |= keys
	for lua in checked:
		unmarked_writes(lua, set().union(*(bound[m] for m in lua.models)) if lua.models else set())

	for path, line, kind, text in sorted(found):
		print(f'{path}:{line}: [{kind}] {text}')
	print(f'{len(checked)} widgets, {len(documents)} documents, {len(sheets)} style sheets: {len(found)} mistakes')
	for kind, count in collections.Counter(f[2] for f in found).most_common():
		print(f'  {count:4} {kind}')
	return 1 if found else 0


if __name__ == '__main__':
	sys.exit(main())
