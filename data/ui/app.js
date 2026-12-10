'use strict';

const $ = (sel, root = document) => root.querySelector(sel);
const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));
const clone = (value) => JSON.parse(JSON.stringify(value));

const SECTIONS = {
  appearance: {
    title: 'Appearance',
    lede: 'Palette, spacing and motion. Every change is previewed before it is saved.',
  },
  bar: {
    title: 'Bar',
    lede: 'One bar per monitor, drawn by the compositor. Modules read from the system, not from a web service.',
  },
  layout: {
    title: 'Layout',
    lede: 'Tiling rules applied when windows map. Each workspace keeps its own layout.',
  },
  shortcuts: {
    title: 'Shortcuts',
    lede: 'Keyboard bindings are checked for duplicates and invalid keys before they are written.',
  },
  notifications: {
    title: 'Notifications',
    lede: 'How Kairo shows desktop notifications. Applications talk to the standard notification bus.',
  },
  advanced: {
    title: 'Advanced',
    lede: 'The whole configuration, in one place. Validated on write, with a backup of the previous file.',
  },
  about: {
    title: 'About',
    lede: 'A small desktop with few moving parts: Zig, wlroots, Rofi, and plain JSON.',
  },
};

const ACTIONS = [
  ['spawn', 'Run command'],
  ['launcher', 'Open launcher'],
  ['close', 'Close window'],
  ['focusnext', 'Focus next window'],
  ['focusprev', 'Focus previous window'],
  ['movenext', 'Move window next'],
  ['moveprev', 'Move window previous'],
  ['workspace', 'View workspace'],
  ['movetoworkspace', 'Move window to workspace'],
  ['nextworkspace', 'Next workspace'],
  ['prevworkspace', 'Previous workspace'],
  ['togglelayout', 'Cycle layout'],
  ['layout', 'Set layout'],
  ['fullscreen', 'Toggle fullscreen'],
  ['togglefloat', 'Toggle floating'],
  ['togglebar', 'Toggle bar'],
  ['togglegaps', 'Toggle gaps'],
  ['resize', 'Resize master area'],
  ['screenshot', 'Screenshot'],
  ['lock', 'Lock session'],
  ['volumeup', 'Volume up'],
  ['volumedown', 'Volume down'],
  ['mute', 'Mute'],
  ['brightnessup', 'Brightness up'],
  ['brightnessdown', 'Brightness down'],
  ['reload', 'Reload configuration'],
  ['quit', 'Exit Kairo'],
];

const ARG_ACTIONS = new Set(['spawn', 'workspace', 'movetoworkspace', 'layout', 'resize']);
const ARG_HINTS = {
  spawn: 'command, e.g. foot',
  workspace: 'workspace number',
  movetoworkspace: 'workspace number',
  layout: 'tile, monocle, dwindle, grid…',
  resize: 'delta, e.g. 0.05',
};
const MODULES = ['workspaces', 'title', 'clock', 'audio', 'network', 'battery', 'tray', 'cpu', 'memory', 'launcher'];

let state = null;
let config = null;
let saved = null;
let dirty = false;
let capturing = null;
let toastTimer = null;

/* ---------- data helpers ---------- */

function getPath(object, path) {
  return path.split('.').reduce((acc, key) => (acc == null ? undefined : acc[key]), object);
}

function setPath(object, path, value) {
  const parts = path.split('.');
  let cursor = object;
  for (let i = 0; i < parts.length - 1; i += 1) {
    if (cursor[parts[i]] == null || typeof cursor[parts[i]] !== 'object') cursor[parts[i]] = {};
    cursor = cursor[parts[i]];
  }
  cursor[parts[parts.length - 1]] = value;
}

function hexToRgb(hex) {
  let value = String(hex || '').trim().replace('#', '');
  if (value.length === 3) value = value.split('').map((c) => c + c).join('');
  if (!/^[0-9a-f]{6}$/i.test(value)) return null;
  return {
    r: parseInt(value.slice(0, 2), 16),
    g: parseInt(value.slice(2, 4), 16),
    b: parseInt(value.slice(4, 6), 16),
  };
}

function toHex(rgb) {
  return '#' + [rgb.r, rgb.g, rgb.b].map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
}

function mix(a, b, amount) {
  const ca = hexToRgb(a);
  const cb = hexToRgb(b);
  if (!ca || !cb) return a;
  return toHex({
    r: ca.r + (cb.r - ca.r) * amount,
    g: ca.g + (cb.g - ca.g) * amount,
    b: ca.b + (cb.b - ca.b) * amount,
  });
}

function luminance(hex) {
  const rgb = hexToRgb(hex);
  if (!rgb) return 0;
  const channel = (v) => {
    const c = v / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * channel(rgb.r) + 0.7152 * channel(rgb.g) + 0.0722 * channel(rgb.b);
}

function inkOn(hex) {
  return luminance(hex) > 0.45 ? '#0b0e13' : '#ffffff';
}

function alpha(hex, value) {
  const rgb = hexToRgb(hex);
  if (!rgb) return 'rgba(122,162,247,0.15)';
  return `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, ${value})`;
}

function normalizeHexInput(value) {
  const trimmed = String(value || '').trim();
  if (!/^#?[0-9a-f]{3}$/i.test(trimmed) && !/^#?[0-9a-f]{6}$/i.test(trimmed)) return null;
  const withHash = trimmed.startsWith('#') ? trimmed : '#' + trimmed;
  const rgb = hexToRgb(withHash);
  return rgb ? toHex(rgb) : null;
}

async function api(path, options = {}) {
  const response = await fetch(path, {
    cache: 'no-store',
    headers: { 'Content-Type': 'application/json' },
    ...options,
  });
  const text = await response.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch {
    data = null;
  }
  if (!response.ok) {
    const error = new Error((data && (data.message || (data.errors && data.errors[0]))) || `request failed (${response.status})`);
    error.status = response.status;
    error.data = data;
    throw error;
  }
  return data;
}

/* ---------- feedback ---------- */

function toast(message, isError = false) {
  const node = $('#toast');
  node.textContent = message;
  node.classList.toggle('error', isError);
  node.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => node.classList.remove('show'), 3200);
}

function showBanner(message, items = []) {
  const banner = $('#banner');
  banner.replaceChildren();
  const title = document.createElement('strong');
  title.textContent = message;
  banner.appendChild(title);
  if (items.length) {
    const list = document.createElement('ul');
    items.forEach((item) => {
      const li = document.createElement('li');
      li.textContent = item;
      list.appendChild(li);
    });
    banner.appendChild(list);
  }
  banner.hidden = false;
}

function hideBanner() {
  const banner = $('#banner');
  banner.hidden = true;
  banner.replaceChildren();
}

/* ---------- render ---------- */

function formatOutput(path, value) {
  if (path === 'layout.main_factor') return `${Math.round(Number(value) * 100)}%`;
  if (path === 'appearance.animation_ms') return `${value} ms`;
  if (path === 'notifications.timeout_ms') return `${(Number(value) / 1000).toFixed(Number(value) % 1000 === 0 ? 0 : 1)}s`;
  if (path === 'bar.battery_warn') return `${value}%`;
  if (path === 'workspaces.count') return String(value);
  if (path === 'bar.height') return `${value} px`;
  return String(value);
}

function renderOutputs() {
  if (!config) return;
  $$('[data-for]').forEach((output) => {
    const path = output.dataset.for;
    const value = getPath(config, path);
    output.textContent = formatOutput(path, value);
  });
}

function syncControls() {
  $$('[data-bind]').forEach((element) => {
    const value = getPath(config, element.dataset.bind);
    if (element.type === 'checkbox') element.checked = Boolean(value);
    else element.value = value == null ? '' : value;
  });
  renderOutputs();
  $$('[data-set]').forEach((button) => {
    const current = String(getPath(config, button.dataset.set));
    const active = current === button.dataset.value;
    button.setAttribute('aria-checked', String(active));
  });
  const accent = normalizeHexInput(config.appearance.accent) || '#7aa2f7';
  $('#accent-picker').value = accent;
  $('#accent').value = config.appearance.accent;
}

function renderThemes() {
  const host = $('#themes');
  host.replaceChildren();
  (state.themes || []).forEach((theme) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'theme';
    button.setAttribute('role', 'radio');
    button.setAttribute('aria-checked', String(theme.name === config.appearance.theme));
    button.title = `Apply ${theme.label}`;

    const swatches = document.createElement('span');
    swatches.className = 'swatches';
    [theme.background, theme.surface, theme.accent, theme.accent_alt, theme.danger].forEach((color) => {
      const swatch = document.createElement('span');
      swatch.style.background = color;
      swatches.appendChild(swatch);
    });

    const meta = document.createElement('span');
    meta.className = 'meta';
    const label = document.createElement('strong');
    label.textContent = theme.label;
    const mode = document.createElement('em');
    mode.textContent = theme.dark ? 'dark' : 'light';
    meta.appendChild(label);
    meta.appendChild(mode);

    button.appendChild(swatches);
    button.appendChild(meta);
    button.addEventListener('click', () => applyTheme(theme));
    host.appendChild(button);
  });
}

function renderModules() {
  const zones = [
    ['#mods-left', 'bar.modules_left'],
    ['#mods-center', 'bar.modules_center'],
    ['#mods-right', 'bar.modules_right'],
  ];
  zones.forEach(([selector, path]) => {
    const host = $(selector);
    host.replaceChildren();
    const active = getPath(config, path) || [];
    MODULES.forEach((name) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'chip';
      button.textContent = name;
      button.setAttribute('aria-pressed', String(active.includes(name)));
      button.addEventListener('click', () => {
        const list = getPath(config, path) || [];
        const index = list.indexOf(name);
        if (index === -1) list.push(name);
        else list.splice(index, 1);
        setPath(config, path, list);
        renderModules();
        renderPreview();
        onEdited();
      });
      host.appendChild(button);
    });
  });
}

function comboLabel(binding) {
  const mods = String(binding.mods || '')
    .split('+')
    .filter(Boolean)
    .map((mod) => {
      const key = mod.toLowerCase();
      if (key === 'super' || key === 'mod4' || key === 'logo') return 'Super';
      if (key === 'ctrl' || key === 'control') return 'Ctrl';
      if (key === 'alt' || key === 'mod1') return 'Alt';
      if (key === 'shift') return 'Shift';
      return mod;
    });
  const key = binding.key || 'unset';
  return mods.concat(key).join(' + ');
}

function renderKeys() {
  const host = $('#keytable');
  host.replaceChildren();
  const list = Array.isArray(config.keys) ? config.keys : [];
  list.forEach((binding, index) => {
    const row = document.createElement('div');
    row.className = 'keyrow';

    const combo = document.createElement('button');
    combo.type = 'button';
    combo.className = 'keycombo';
    combo.textContent = comboLabel(binding);
    combo.title = 'Click, then press the new shortcut';
    combo.addEventListener('click', () => beginCapture(index, combo));

    const action = document.createElement('select');
    action.className = 'field action';
    action.setAttribute('aria-label', 'Action');
    ACTIONS.forEach(([value, label]) => {
      const option = document.createElement('option');
      option.value = value;
      option.textContent = label;
      if (value === binding.action) option.selected = true;
      action.appendChild(option);
    });
    if (!ACTIONS.some(([value]) => value === binding.action)) {
      const option = document.createElement('option');
      option.value = binding.action;
      option.textContent = binding.action;
      option.selected = true;
      action.appendChild(option);
    }
    action.addEventListener('change', () => {
      binding.action = action.value;
      if (ARG_ACTIONS.has(binding.action) && !binding.arg) {
        binding.arg = binding.action === 'layout' ? 'tile' : binding.action === 'spawn' ? 'foot' : '1';
      }
      renderKeys();
      onEdited();
    });

    const arg = document.createElement('input');
    arg.className = 'field arg';
    arg.type = 'text';
    arg.spellcheck = false;
    arg.value = binding.arg || '';
    arg.placeholder = ARG_HINTS[binding.action] || 'argument';
    arg.setAttribute('aria-label', 'Action argument');
    arg.hidden = !ARG_ACTIONS.has(binding.action);
    arg.addEventListener('input', () => {
      binding.arg = arg.value;
      onEdited();
    });

    const remove = document.createElement('button');
    remove.type = 'button';
    remove.className = 'remove';
    remove.textContent = '×';
    remove.title = 'Remove shortcut';
    remove.setAttribute('aria-label', `Remove ${comboLabel(binding)}`);
    remove.addEventListener('click', () => {
      config.keys.splice(index, 1);
      renderKeys();
      onEdited();
    });

    row.append(combo, action, arg, remove);
    host.appendChild(row);
  });
  $('#key-count').textContent = `${list.length} binding${list.length === 1 ? '' : 's'}`;
}

function renderPreview() {
  if (!config) return;
  const preview = $('#preview');
  const bar = $('#p-bar');
  const cfg = config;
  preview.classList.toggle('bar-bottom', cfg.bar.position === 'bottom');
  bar.hidden = !cfg.bar.enabled;
  bar.style.height = `${Math.round(cfg.bar.height * 0.8)}px`;
  bar.style.background = cfg.bar.background;
  bar.style.color = cfg.bar.foreground;
  preview.style.setProperty('--gap', `${Math.max(0, Math.min(20, cfg.layout.gaps_inner || 0))}px`);
  preview.style.setProperty('--bw', `${Math.max(0, Math.min(6, cfg.appearance.border_width || 0))}px`);
  preview.style.setProperty('--rad', `${Math.max(0, Math.min(18, cfg.appearance.corner_radius || 0))}px`);

  const host = $('#p-ws');
  host.replaceChildren();
  const count = Math.min(9, Math.max(1, cfg.workspaces.count || 9));
  const names = Array.isArray(cfg.workspaces.names) ? cfg.workspaces.names : [];
  for (let i = 0; i < count; i += 1) {
    const chip = document.createElement('span');
    chip.textContent = names[i] || String(i + 1);
    if (i === 0) chip.className = 'on';
    host.appendChild(chip);
  }
  renderClock();
}

function renderClock() {
  if (!config) return;
  const node = $('#p-clock');
  if (!node) return;
  node.textContent = formatClock(new Date(), config.bar.clock_format || '%H:%M');
}

function pad(value) {
  return String(value).padStart(2, '0');
}

function formatClock(date, pattern) {
  const hours24 = date.getHours();
  const hours12 = hours24 % 12 === 0 ? 12 : hours24 % 12;
  return pattern
    .replace(/%H/g, pad(hours24))
    .replace(/%I/g, pad(hours12))
    .replace(/%M/g, pad(date.getMinutes()))
    .replace(/%S/g, pad(date.getSeconds()))
    .replace(/%p/g, hours24 < 12 ? 'AM' : 'PM');
}

function applyUiTheme() {
  if (!config) return;
  const bg = config.appearance.background;
  const fg = config.appearance.foreground;
  const accent = normalizeHexInput(config.appearance.accent) || '#7aa2f7';
  const dark = luminance(bg) < 0.45;
  const theme = (state.themes || []).find((item) => item.name === config.appearance.theme);
  const root = document.documentElement;
  root.dataset.dark = String(dark);
  root.style.setProperty('--bg', bg);
  root.style.setProperty('--fg', fg);
  root.style.setProperty('--surface', mix(bg, fg, dark ? 0.06 : 0.045));
  root.style.setProperty('--field', mix(bg, fg, dark ? 0.10 : 0.075));
  root.style.setProperty('--border', mix(bg, fg, dark ? 0.17 : 0.19));
  root.style.setProperty('--muted', mix(bg, fg, dark ? 0.58 : 0.64));
  root.style.setProperty('--accent', accent);
  root.style.setProperty('--accent-ink', inkOn(accent));
  root.style.setProperty('--accent-soft', alpha(accent, 0.16));
  root.style.setProperty('--danger', (theme && theme.danger) || '#f7768e');
  root.style.setProperty('--bar-bg', config.bar.background);
  root.style.setProperty('--bar-fg', config.bar.foreground);
}

function renderRaw() {
  if (!config) return;
  const area = $('#raw-json');
  if (document.activeElement === area) return;
  area.value = JSON.stringify(config, null, 2);
}

function renderAbout() {
  if (!state) return;
  $('#version').textContent = `kairo ${state.version}`;
  $('#foot-version').textContent = `v${state.version}`;
  $('#about-version').textContent = state.version;
  $('#config-path').textContent = state.paths.config;
  $('#about-config').textContent = state.paths.config;
}

function renderAll() {
  syncControls();
  renderThemes();
  renderModules();
  renderKeys();
  applyUiTheme();
  renderPreview();
  renderRaw();
  renderAbout();
  markDirty();
}

function onEdited() {
  applyUiTheme();
  renderPreview();
  renderRaw();
  markDirty();
}

function markDirty() {
  dirty = Boolean(config && saved) && JSON.stringify(config) !== JSON.stringify(saved);
  $('#dirty').hidden = !dirty;
  $('#save').disabled = !dirty;
  $('#discard').disabled = !dirty;
  document.title = `${dirty ? '• ' : ''}Kairo Settings`;
}

/* ---------- actions ---------- */

async function load() {
  try {
    state = await api('/api/state');
    config = clone(state.config);
    saved = clone(state.config);
    hideBanner();
    renderAll();
  } catch (error) {
    showBanner('Cannot reach the Kairo settings service. Make sure `kairo settings` is running, then reload this page.');
  }
}

async function save() {
  if (!config) return;
  try {
    const result = await api('/api/config', { method: 'PUT', body: JSON.stringify(config) });
    saved = clone(config);
    markDirty();
    hideBanner();
    toast(result && result.backup ? 'Settings saved. The previous file was backed up.' : 'Settings saved.');
    await load();
  } catch (error) {
    if (error.data && Array.isArray(error.data.errors)) {
      showBanner('Check these before saving:', error.data.errors);
    } else {
      showBanner(`Could not save: ${error.message}`);
    }
  }
}

async function applyTheme(theme) {
  try {
    const result = await api('/api/theme', { method: 'POST', body: JSON.stringify({ name: theme.name }) });
    config = clone(result.config);
    saved = clone(result.config);
    hideBanner();
    renderAll();
    toast(`Theme changed to ${result.theme}.`);
  } catch (error) {
    showBanner(`Could not apply theme: ${error.message}`);
  }
}

function discard() {
  if (!saved) return;
  config = clone(saved);
  hideBanner();
  renderAll();
}

async function resetConfig() {
  const ok = window.confirm('Reset all Kairo settings to their defaults? The current file is backed up first.');
  if (!ok) return;
  try {
    await api('/api/reset', { method: 'POST', body: '{}' });
    await load();
    toast('Settings reset. A backup of the previous file was kept.');
  } catch (error) {
    showBanner(`Could not reset: ${error.message}`);
  }
}

async function reloadSession() {
  try {
    const result = await api('/api/reload', { method: 'POST', body: '{}' });
    toast(result.compositor ? 'Session reloaded.' : 'No running Kairo session found; saved for next login.', !result.compositor);
  } catch (error) {
    showBanner(`Could not reach the session: ${error.message}`);
  }
}

async function applyRaw() {
  let parsed;
  try {
    parsed = JSON.parse($('#raw-json').value);
  } catch (error) {
    showBanner(`JSON error: ${error.message}`);
    return;
  }
  try {
    await api('/api/config', { method: 'PUT', body: JSON.stringify(parsed) });
    await load();
    toast('Configuration applied.');
  } catch (error) {
    if (error.data && Array.isArray(error.data.errors)) showBanner('Server rejected this configuration:', error.data.errors);
    else showBanner(`Could not apply: ${error.message}`);
  }
}

/* ---------- keyboard capture ---------- */

const KEY_NAMES = {
  ' ': 'space',
  Enter: 'Return',
  Backspace: 'BackSpace',
  Tab: 'Tab',
  Delete: 'Delete',
  Insert: 'Insert',
  Home: 'Home',
  End: 'End',
  PageUp: 'Page_Up',
  PageDown: 'Page_Down',
  ArrowLeft: 'Left',
  ArrowRight: 'Right',
  ArrowUp: 'Up',
  ArrowDown: 'Down',
  '-': 'minus',
  '=': 'equal',
  ',': 'comma',
  '.': 'period',
  '/': 'slash',
  ';': 'semicolon',
  "'": 'apostrophe',
  '[': 'bracketleft',
  ']': 'bracketright',
  '\\': 'backslash',
  '`': 'grave',
};

function keyName(event) {
  const key = event.key;
  if (KEY_NAMES[key]) return KEY_NAMES[key];
  if (/^F([1-9]|1[0-2])$/.test(key)) return key;
  if (key.length === 1) return key.toLowerCase();
  return null;
}

function beginCapture(index, button) {
  if (!config || !Array.isArray(config.keys)) return;
  capturing = { index, button };
  button.classList.add('capturing');
  button.textContent = 'Press keys… (Esc to cancel)';
}

function endCapture() {
  if (!capturing) return;
  capturing = null;
  renderKeys();
}

document.addEventListener('keydown', (event) => {
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 's') {
    event.preventDefault();
    if (dirty) save();
    return;
  }
  if (!capturing) return;
  event.preventDefault();
  event.stopPropagation();
  if (event.key === 'Escape') {
    endCapture();
    return;
  }
  if (['Shift', 'Control', 'Alt', 'Meta'].includes(event.key)) return;
  const name = keyName(event);
  if (!name) return;
  const mods = [];
  if (event.metaKey) mods.push('super');
  if (event.ctrlKey) mods.push('ctrl');
  if (event.altKey) mods.push('alt');
  if (event.shiftKey) mods.push('shift');
  const binding = config.keys[capturing.index];
  binding.mods = mods.join('+');
  binding.key = name;
  endCapture();
  onEdited();
});

/* ---------- navigation ---------- */

function showSection(name, updateHash = true) {
  if (!SECTIONS[name]) name = 'appearance';
  $$('.panel').forEach((panel) => {
    panel.hidden = panel.id !== `s-${name}`;
  });
  $$('.nav button').forEach((button) => {
    const active = button.dataset.section === name;
    button.setAttribute('aria-current', active ? 'page' : 'false');
  });
  $('#page-title').textContent = SECTIONS[name].title;
  $('#page-lede').textContent = SECTIONS[name].lede;
  if (name === 'advanced') renderRaw();
  if (name === 'about') renderAbout();
  if (updateHash) {
    history.replaceState(null, '', `#${name}`);
  }
}

/* ---------- wiring ---------- */

function wire() {
  $$('.nav button').forEach((button) => {
    button.addEventListener('click', () => showSection(button.dataset.section));
  });

  $$('[data-bind]').forEach((element) => {
    const eventName = element.type === 'range' || element.type === 'text' || element.type === 'color' ? 'input' : 'change';
    element.addEventListener(eventName, () => {
      if (!config) return;
      const path = element.dataset.bind;
      let value;
      if (element.type === 'checkbox') value = element.checked;
      else if (element.type === 'range') value = Number(element.value);
      else value = element.value;
      setPath(config, path, value);
      if (path === 'appearance.accent') {
        const normalized = normalizeHexInput(value);
        if (normalized) {
          config.appearance.accent = normalized;
          $('#accent-picker').value = normalized;
        }
      }
      renderOutputs();
      onEdited();
    });
  });

  $('#accent-picker').addEventListener('input', (event) => {
    if (!config) return;
    config.appearance.accent = event.target.value;
    $('#accent').value = event.target.value;
    onEdited();
  });

  $$('[data-set]').forEach((button) => {
    button.addEventListener('click', () => {
      if (!config) return;
      setPath(config, button.dataset.set, button.dataset.value);
      syncControls();
      onEdited();
    });
  });

  $('#save').addEventListener('click', save);
  $('#discard').addEventListener('click', discard);
  $('#add-binding').addEventListener('click', () => {
    if (!config) return;
    if (!Array.isArray(config.keys)) config.keys = [];
    config.keys.push({ mods: 'super', key: 'n', action: 'spawn', arg: 'foot' });
    renderKeys();
    onEdited();
    const rows = $$('.keyrow');
    const last = rows[rows.length - 1];
    if (last) beginCapture(config.keys.length - 1, $('.keycombo', last));
  });

  $('#raw-json').addEventListener('change', () => {
    /* only applied explicitly */
  });
  $('#format-json').addEventListener('click', () => {
    try {
      const parsed = JSON.parse($('#raw-json').value);
      $('#raw-json').value = JSON.stringify(parsed, null, 2);
    } catch (error) {
      showBanner(`JSON error: ${error.message}`);
    }
  });
  $('#apply-json').addEventListener('click', applyRaw);
  $('#reload-session').addEventListener('click', reloadSession);
  $('#reset-config').addEventListener('click', resetConfig);

  window.addEventListener('beforeunload', (event) => {
    if (!dirty) return;
    event.preventDefault();
    event.returnValue = '';
  });

  setInterval(renderClock, 20000);
  const initial = location.hash.replace('#', '');
  showSection(SECTIONS[initial] ? initial : 'appearance', false);
  load();
}

wire();
