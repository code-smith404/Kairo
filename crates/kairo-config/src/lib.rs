//! Kairo configuration: a single TOML file describing the whole desktop,
//! with defaults, structural validation, a change watcher for hot reload
//! and a best-effort MangoWM INI migration.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

use kairo_common::{Color, TAG_COUNT};
use serde::{Deserialize, Serialize};

#[derive(Debug, thiserror::Error)]
pub enum ConfigError {
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("parse error in {path}: {message}")]
    Parse { path: PathBuf, message: String },
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    pub input: InputConfig,
    pub layout: LayoutConfig,
    pub appearance: AppearanceConfig,
    pub animations: AnimationsConfig,
    pub autostart: AutostartConfig,
    pub bindings: BindingsConfig,
    pub scratchpads: HashMap<String, ScratchpadConfig>,
    pub rules: RulesConfig,
    pub ipc: IpcConfig,
    pub xwayland: XWaylandConfig,
    pub launcher: LauncherConfig,
    pub logging: LoggingConfig,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct InputConfig {
    pub kb_layout: String,
    pub kb_options: Option<String>,
    pub repeat_rate: i32,
    pub repeat_delay: i32,
    pub natural_scroll: bool,
    pub touchpad_tap: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct LayoutConfig {
    pub default: String,
    pub main_factor: f32,
    pub master_count: usize,
    pub gap_inner: i32,
    pub gap_outer: i32,
    /// Optional layout override per tag: {"3" = "scroller"}.
    pub per_tag: HashMap<String, String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AppearanceConfig {
    pub border_width: i32,
    pub border_color_active: String,
    pub border_color_inactive: String,
    pub background: String,
    pub corner_radius: u32,
    pub shadows: bool,
    pub shadow_color: String,
    pub shadow_blur: u32,
    pub opacity_active: f32,
    pub opacity_inactive: f32,
    /// Experimental: only active where the renderer supports it.
    pub blur: bool,
    pub blur_strength: u32,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AnimationsConfig {
    pub enabled: bool,
    pub layer_animations: bool,
    pub type_open: String,
    pub type_close: String,
    pub duration_move: i64,
    pub duration_open: i64,
    pub duration_tag: i64,
    pub duration_close: i64,
    pub duration_focus: i64,
    pub fade_in: bool,
    pub fade_out: bool,
    pub fade_in_begin_opacity: f32,
    pub fade_out_begin_opacity: f32,
    pub zoom_initial_ratio: f32,
    pub zoom_end_ratio: f32,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AutostartConfig {
    pub commands: Vec<String>,
    pub environment: HashMap<String, String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct BindingsConfig {
    pub keyboard: Vec<KeyBinding>,
    pub mouse: Vec<MouseBinding>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct KeyBinding {
    pub mods: String,
    pub key: String,
    pub action: String,
    pub args: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct MouseBinding {
    pub mods: String,
    pub button: String,
    pub action: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ScratchpadConfig {
    pub command: String,
    /// Fractions of the output geometry, 0.0..=1.0.
    pub width: f32,
    pub height: f32,
    pub x: f32,
    pub y: f32,
    pub monitor: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct RulesConfig {
    pub window: Vec<WindowRule>,
    pub swallow: Vec<SwallowRule>,
}

/// A window rule; `app_id`/`title` are regular expressions, matching
/// MangoWM. All provided matchers must match for the rule to apply.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct WindowRule {
    pub app_id: Option<String>,
    pub title: Option<String>,
    /// Apply only on the window's first map.
    pub once: bool,
    pub floating: Option<bool>,
    pub floating_width: Option<i32>,
    pub floating_height: Option<i32>,
    pub fullscreen: Option<bool>,
    pub fake_fullscreen: Option<bool>,
    pub global: Option<bool>,
    pub overlay: Option<bool>,
    pub stay_focused: Option<bool>,
    pub open_silent: Option<bool>,
    pub tag_silent: Option<bool>,
    pub tag: Option<u8>,
    pub opacity: Option<f32>,
    pub no_animations: Option<bool>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct SwallowRule {
    pub parent_app_id: String,
    pub child_app_id: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct IpcConfig {
    pub enabled: bool,
    /// Instance signature; defaults to none (single instance socket name).
    pub signature: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct XWaylandConfig {
    pub enabled: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct LauncherConfig {
    /// Executed for the `launcher` action; rofi is the supported launcher.
    pub command: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct LoggingConfig {
    pub level: String,
    pub file: Option<String>,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            input: InputConfig::default(),
            layout: LayoutConfig::default(),
            appearance: AppearanceConfig::default(),
            animations: AnimationsConfig::default(),
            autostart: AutostartConfig::default(),
            bindings: BindingsConfig::default(),
            scratchpads: HashMap::new(),
            rules: RulesConfig::default(),
            ipc: IpcConfig::default(),
            xwayland: XWaylandConfig::default(),
            launcher: LauncherConfig::default(),
            logging: LoggingConfig::default(),
        }
    }
}

impl Default for InputConfig {
    fn default() -> Self {
        InputConfig {
            kb_layout: "us".to_string(),
            kb_options: None,
            repeat_rate: 25,
            repeat_delay: 600,
            natural_scroll: false,
            touchpad_tap: true,
        }
    }
}

impl Default for LayoutConfig {
    fn default() -> Self {
        LayoutConfig {
            default: "tile".to_string(),
            main_factor: 0.6,
            master_count: 1,
            gap_inner: 6,
            gap_outer: 6,
            per_tag: HashMap::new(),
        }
    }
}

impl Default for AppearanceConfig {
    fn default() -> Self {
        AppearanceConfig {
            border_width: 2,
            border_color_active: "#e0b060".to_string(),
            border_color_inactive: "#3c3c46".to_string(),
            background: "#101014".to_string(),
            corner_radius: 0,
            shadows: false,
            shadow_color: "#000000b0".to_string(),
            shadow_blur: 10,
            opacity_active: 1.0,
            opacity_inactive: 0.95,
            blur: false,
            blur_strength: 8,
        }
    }
}

impl Default for AnimationsConfig {
    fn default() -> Self {
        AnimationsConfig {
            enabled: true,
            layer_animations: true,
            type_open: "zoom".to_string(),
            type_close: "slide".to_string(),
            duration_move: 500,
            duration_open: 400,
            duration_tag: 300,
            duration_close: 300,
            duration_focus: 0,
            fade_in: true,
            fade_out: true,
            fade_in_begin_opacity: 0.5,
            fade_out_begin_opacity: 0.5,
            zoom_initial_ratio: 0.4,
            zoom_end_ratio: 0.8,
        }
    }
}

impl Default for AutostartConfig {
    fn default() -> Self {
        AutostartConfig {
            commands: Vec::new(),
            environment: HashMap::new(),
        }
    }
}

impl Default for BindingsConfig {
    fn default() -> Self {
        BindingsConfig {
            keyboard: kairo_input::default_bindings()
                .into_iter()
                .map(|s| KeyBinding {
                    mods: s.mods.to_string(),
                    key: s.key.to_string(),
                    action: s.action.to_string(),
                    args: s.args,
                })
                .collect(),
            mouse: kairo_input::default_mouse_bindings()
                .into_iter()
                .map(|(mods, button, action)| {
                    let action = match action {
                        kairo_input::MouseAction::MoveWindow => "move_window",
                        kairo_input::MouseAction::ResizeWindow => "resize_window",
                        kairo_input::MouseAction::Focus => "focus",
                    };
                    MouseBinding {
                        mods: mods.to_string(),
                        button: button.to_string(),
                        action: action.to_string(),
                    }
                })
                .collect(),
        }
    }
}

impl Default for KeyBinding {
    fn default() -> Self {
        KeyBinding {
            mods: "SUPER".to_string(),
            key: String::new(),
            action: String::new(),
            args: Vec::new(),
        }
    }
}

impl Default for MouseBinding {
    fn default() -> Self {
        MouseBinding {
            mods: "SUPER".to_string(),
            button: "left".to_string(),
            action: "move_window".to_string(),
        }
    }
}

impl Default for ScratchpadConfig {
    fn default() -> Self {
        ScratchpadConfig {
            command: String::new(),
            width: 0.5,
            height: 0.5,
            x: 0.25,
            y: 0.25,
            monitor: None,
        }
    }
}

impl Default for SwallowRule {
    fn default() -> Self {
        SwallowRule {
            parent_app_id: String::new(),
            child_app_id: String::new(),
        }
    }
}

impl Default for IpcConfig {
    fn default() -> Self {
        IpcConfig {
            enabled: true,
            signature: None,
        }
    }
}

impl Default for XWaylandConfig {
    fn default() -> Self {
        XWaylandConfig { enabled: true }
    }
}

impl Default for LauncherConfig {
    fn default() -> Self {
        LauncherConfig {
            command: "rofi -show drun".to_string(),
        }
    }
}

impl Default for LoggingConfig {
    fn default() -> Self {
        LoggingConfig {
            level: "info".to_string(),
            file: None,
        }
    }
}

impl Config {
    /// Load and parse a config file.
    pub fn load(path: &Path) -> Result<Config, ConfigError> {
        let text = std::fs::read_to_string(path)?;
        toml::from_str(&text).map_err(|e| ConfigError::Parse {
            path: path.to_path_buf(),
            message: e.to_string(),
        })
    }

    /// Load the config, writing a fully defaulted file when the path does
    /// not exist yet. Returns the config plus validation warnings.
    pub fn load_or_create_default(path: &Path) -> Result<(Config, Vec<String>), ConfigError> {
        if !path.exists() {
            if let Some(parent) = path.parent() {
                if !parent.as_os_str().is_empty() {
                    std::fs::create_dir_all(parent)?;
                }
            }
            std::fs::write(path, Config::default_toml())?;
        }
        let config = Config::load(path)?;
        Ok((config, config.validate()))
    }

    /// The default configuration serialized as TOML (used for the initial
    /// config file and documentation).
    pub fn default_toml() -> String {
        toml::to_string_pretty(&Config::default()).unwrap_or_default()
    }

    /// Structural validation. Returns human-readable warnings; an empty
    /// result means the config is structurally sound.
    pub fn validate(&self) -> Vec<String> {
        let mut warnings = Vec::new();
        if kairo_common::LayoutKind::from_name(&self.layout.default).is_none() {
            warnings.push(format!(
                "layout.default: unknown layout '{}'",
                self.layout.default
            ));
        }
        for (tag, name) in &self.layout.per_tag {
            let Ok(tag) = tag.parse::<u8>() else {
                warnings.push(format!("layout.per_tag: '{tag}' is not a tag number"));
                continue;
            };
            if tag < 1 || tag as usize > TAG_COUNT {
                warnings.push(format!(
                    "layout.per_tag: tag {tag} out of range 1..={TAG_COUNT}"
                ));
            } else if kairo_common::LayoutKind::from_name(name).is_none() {
                warnings.push(format!("layout.per_tag[{tag}]: unknown layout '{name}'"));
            }
        }
        if !(0.05..=0.95).contains(&self.layout.main_factor) {
            warnings.push("layout.main_factor outside 0.05..0.95".to_string());
        }
        if self.layout.gap_inner < 0 || self.layout.gap_outer < 0 {
            warnings.push("layout gaps must be >= 0".to_string());
        }
        let _ = color_from_hex(&self.appearance.background)
            .map_err(|e| warnings.push(format!("appearance.background: {e}")));
        let _ = color_from_hex(&self.appearance.border_color_active)
            .map_err(|e| warnings.push(format!("appearance.border_color_active: {e}")));
        let _ = color_from_hex(&self.appearance.border_color_inactive)
            .map_err(|e| warnings.push(format!("appearance.border_color_inactive: {e}")));
        let _ = color_from_hex(&self.appearance.shadow_color)
            .map_err(|e| warnings.push(format!("appearance.shadow_color: {e}")));
        if !(0.0..=1.0).contains(&self.appearance.opacity_active) {
            warnings.push("appearance.opacity_active must be within 0.0..=1.0".to_string());
        }
        if !(0.0..=1.0).contains(&self.appearance.opacity_inactive) {
            warnings.push("appearance.opacity_inactive must be within 0.0..=1.0".to_string());
        }
        for (name, duration) in [
            ("move", self.animations.duration_move),
            ("open", self.animations.duration_open),
            ("tag", self.animations.duration_tag),
            ("close", self.animations.duration_close),
            ("focus", self.animations.duration_focus),
        ] {
            if duration < 0 {
                warnings.push(format!("animations.duration_{name} must be >= 0"));
            }
        }
        for (name, sp) in &self.scratchpads {
            if sp.command.trim().is_empty() {
                warnings.push(format!("scratchpads.{name}: command is empty"));
            }
            for (field, v) in [
                ("width", sp.width),
                ("height", sp.height),
                ("x", sp.x),
                ("y", sp.y),
            ] {
                if !(0.0..=1.0).contains(&v) {
                    warnings.push(format!(
                        "scratchpads.{name}: {field} must be within 0.0..=1.0"
                    ));
                }
            }
        }
        for (i, rule) in self.rules.window.iter().enumerate() {
            if rule.app_id.is_none() && rule.title.is_none() {
                warnings.push(format!(
                    "rules.window[{i}]: no app_id or title matcher; matches every window"
                ));
            }
            if let Some(tag) = rule.tag {
                if tag < 1 || tag as usize > TAG_COUNT {
                    warnings.push(format!("rules.window[{i}]: tag {tag} out of range"));
                }
            }
            if let Some(op) = rule.opacity {
                if !(0.0..=1.0).contains(&op) {
                    warnings.push(format!("rules.window[{i}]: opacity {op} out of range"));
                }
            }
        }
        for (i, rule) in self.rules.swallow.iter().enumerate() {
            if rule.parent_app_id.trim().is_empty() || rule.child_app_id.trim().is_empty() {
                warnings.push(format!("rules.swallow[{i}]: empty app_id matcher"));
            }
        }
        for (i, kb) in self.bindings.keyboard.iter().enumerate() {
            if kb.key.trim().is_empty() {
                warnings.push(format!("bindings.keyboard[{i}]: empty key"));
            }
            if kb.action.trim().is_empty() {
                warnings.push(format!("bindings.keyboard[{i}]: empty action"));
            }
        }
        warnings
    }
}

/// Parse `#RGB`, `#RRGGBB`, `#RRGGBBAA` (and `0x...`) into a [`Color`].
pub fn color_from_hex(s: &str) -> Result<Color, String> {
    let t = s.trim();
    let t = t.strip_prefix('#').unwrap_or(t);
    let t = t
        .strip_prefix("0x")
        .or_else(|| t.strip_prefix("0X"))
        .unwrap_or(t);
    fn pair(h: &str, i: usize) -> Result<u8, String> {
        u8::from_str_radix(&h[i..i + 2], 16).map_err(|_| format!("invalid hex color '{h}'"))
    }
    let color = match t.len() {
        3 => {
            let chars: Vec<char> = t.chars().collect();
            let expand = |c: char| -> Result<u8, String> {
                u8::from_str_radix(&c.to_string(), 16)
                    .map(|v| v * 17)
                    .map_err(|_| format!("invalid hex color '{s}'"))
            };
            Color {
                r: expand(chars[0])?,
                g: expand(chars[1])?,
                b: expand(chars[2])?,
                a: 255,
            }
        }
        6 => Color {
            r: pair(t, 0)?,
            g: pair(t, 2)?,
            b: pair(t, 4)?,
            a: 255,
        },
        8 => Color {
            r: pair(t, 0)?,
            g: pair(t, 2)?,
            b: pair(t, 4)?,
            a: pair(t, 6)?,
        },
        _ => return Err(format!("invalid hex color '{s}'")),
    };
    Ok(color)
}

/// Polls a file's mtime+size for configuration hot reload. The first call
/// establishes the baseline and reports no change.
#[derive(Debug)]
pub struct FileWatcher {
    path: PathBuf,
    last: Option<(SystemTime, u64)>,
}

impl FileWatcher {
    pub fn new(path: impl Into<PathBuf>) -> Self {
        FileWatcher {
            path: path.into(),
            last: None,
        }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn changed(&mut self) -> bool {
        let current = std::fs::metadata(&self.path)
            .ok()
            .and_then(|md| md.modified().ok().map(|t| (t, md.len())));
        match (&self.last, &current) {
            (None, cur) => {
                self.last = cur.clone();
                false
            }
            (Some(prev), Some(cur)) => {
                let changed = prev != cur;
                if changed {
                    self.last = Some(*cur);
                }
                changed
            }
            (Some(_), None) => {
                self.last = None;
                true
            }
        }
    }
}

/// Best-effort MangoWM `config.conf` (INI) migration.
pub mod mango {
    use super::*;

    /// Result of a migration: the new config plus the raw lines that could
    /// not be mapped (reported to the user, never silently dropped).
    #[derive(Debug, Default)]
    pub struct MigrationReport {
        pub config: Config,
        pub unmapped: Vec<String>,
    }

    /// Map a MangoWM action name to the Kairo action name.
    fn map_action(name: &str) -> Option<&'static str> {
        Some(match name.to_ascii_lowercase().as_str() {
            "spawn" => "spawn",
            "killclient" | "kill" => "kill",
            "setlayout" => "set_layout",
            "setlayoutnext" => "next_layout",
            "setlayoutprev" => "prev_layout",
            "viewtags" => "view_tag",
            "toggletags" => "toggle_view_tag",
            "movetags" | "tagwindow" => "move_to_tag",
            "toggletagwindow" => "toggle_window_tag",
            "togglefloating" => "toggle_floating",
            "togglefullscreen" => "toggle_fullscreen",
            "togglefakefullscreen" => "toggle_fake_fullscreen",
            "togglemaximize" => "toggle_maximize",
            "minimize" => "minimize",
            "restore" => "restore",
            "toggleglobal" => "toggle_global",
            "toggleoverlay" => "toggle_overlay",
            "reload" => "reload",
            "quit" | "exit" => "quit",
            "focusmon" => "focus_output",
            "tagmon" => "move_window_to_output",
            _ => return None,
        })
    }

    fn set_bool(target: &mut bool, value: &str) -> bool {
        match value.trim() {
            "1" | "true" | "yes" | "on" => {
                *target = true;
                true
            }
            "0" | "false" | "no" | "off" => {
                *target = false;
                true
            }
            _ => false,
        }
    }

    fn apply_scalar(config: &mut Config, key: &str, value: &str) -> bool {
        match key {
            "animations" | "animation" => set_bool(&mut config.animations.enabled, value),
            "layer_animations" => set_bool(&mut config.animations.layer_animations, value),
            "animation_type_open" => {
                config.animations.type_open = value.to_string();
                true
            }
            "animation_type_close" => {
                config.animations.type_close = value.to_string();
                true
            }
            "animation_duration_open" => {
                value.parse().map(|v| config.animations.duration_open = v).is_ok()
            }
            "animation_duration_close" => {
                value.parse().map(|v| config.animations.duration_close = v).is_ok()
            }
            "animation_duration_move" => {
                value.parse().map(|v| config.animations.duration_move = v).is_ok()
            }
            "animation_duration_tag" => {
                value.parse().map(|v| config.animations.duration_tag = v).is_ok()
            }
            "animation_duration_focus" => {
                value.parse().map(|v| config.animations.duration_focus = v).is_ok()
            }
            "fade_in" => set_bool(&mut config.animations.fade_in, value),
            "fade_out" => set_bool(&mut config.animations.fade_out, value),
            "fade_in_begin_opacity" => {
                value.parse().map(|v| config.animations.fade_in_begin_opacity = v).is_ok()
            }
            "fade_out_begin_opacity" => {
                value.parse().map(|v| config.animations.fade_out_begin_opacity = v).is_ok()
            }
            "zoom_initial_ratio" => {
                value.parse().map(|v| config.animations.zoom_initial_ratio = v).is_ok()
            }
            "zoom_end_ratio" => value.parse().map(|v| config.animations.zoom_end_ratio = v).is_ok(),
            "gaps_in" | "gap_inner" => value.parse().map(|v| config.layout.gap_inner = v).is_ok(),
            "gaps_out" | "gap_outer" => value.parse().map(|v| config.layout.gap_outer = v).is_ok(),
            "mwfact" | "main_factor" | "master_factor" => {
                value.parse().map(|v: f32| config.layout.main_factor = v).is_ok()
            }
            "nmaster" | "master_count" => {
                value.parse().map(|v| config.layout.master_count = v).is_ok()
            }
            "default_layout" | "layout" => {
                if kairo_common::LayoutKind::from_name(value).is_some() {
                    config.layout.default = value.to_string();
                    true
                } else {
                    false
                }
            }
            "borderpx" | "border_width" => {
                value.parse().map(|v| config.appearance.border_width = v).is_ok()
            }
            "r_radius" | "corner_radius" => {
                value.parse().map(|v| config.appearance.corner_radius = v).is_ok()
            }
            "blur" => set_bool(&mut config.appearance.blur, value),
            "shadows" => set_bool(&mut config.appearance.shadows, value),
            "opacity" | "opacity_active" => {
                value.parse().map(|v: f32| config.appearance.opacity_active = v).is_ok()
            }
            "kb_layout" | "xkb_layout" => {
                config.input.kb_layout = value.to_string();
                true
            }
            "repeat_rate" => value.parse().map(|v| config.input.repeat_rate = v).is_ok(),
            "repeat_delay" => value.parse().map(|v| config.input.repeat_delay = v).is_ok(),
            "natural_scroll" | "natural_scrolling" => {
                set_bool(&mut config.input.natural_scroll, value)
            }
            _ => false,
        }
    }

    fn parse_bind(rest: &str) -> Option<crate::KeyBinding> {
        let mut parts = rest.split(',').map(str::trim).filter(|s| !s.is_empty());
        let mods_raw = parts.next()?;
        let key = parts.next()?.to_string();
        let action_raw = parts.next()?;
        let args: Vec<String> = parts.map(str::to_string).collect();
        let action = map_action(action_raw)?;
        // Normalize mods to Kairo syntax: uppercase names joined by '+'.
        let mods = mods_raw
            .split(|c| c == '+' || c == ',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| {
                if s.starts_with("code:") {
                    s.to_string()
                } else {
                    s.to_ascii_uppercase()
                }
            })
            .collect::<Vec<_>>()
            .join("+");
        Some(crate::KeyBinding {
            mods,
            key,
            action: action.to_string(),
            args,
        })
    }

    /// Migrate MangoWM INI config text. Every unmappable line is reported
    /// in `unmapped` verbatim.
    pub fn migrate_ini(src: &str) -> MigrationReport {
        let mut report = MigrationReport::default();
        for raw in src.lines() {
            let line = raw.trim();
            if line.is_empty()
                || line.starts_with('#')
                || line.starts_with(';')
                || line.starts_with('[')
            {
                continue;
            }
            if let Some(rest) = line
                .strip_prefix("bindl=")
                .or_else(|| line.strip_prefix("bind="))
            {
                match parse_bind(rest) {
                    Some(kb) => report.config.bindings.keyboard.push(kb),
                    None => report.unmapped.push(raw.to_string()),
                }
                continue;
            }
            let Some((key, value)) = line.split_once('=') else {
                report.unmapped.push(raw.to_string());
                continue;
            };
            if !apply_scalar(&mut report.config, key.trim(), value.trim()) {
                report.unmapped.push(raw.to_string());
            }
        }
        report
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_toml_round_trip() {
        let text = Config::default_toml();
        let parsed: Config = toml::from_str(&text).expect("default TOML must parse");
        assert_eq!(parsed, Config::default());
        assert!(!text.is_empty());
    }

    #[test]
    fn defaults_include_mango_compatible_bindings() {
        let cfg = Config::default();
        assert!(cfg
            .bindings
            .keyboard
            .iter()
            .any(|b| b.mods == "ALT" && b.key == "Return" && b.action == "spawn"));
        assert_eq!(cfg.launcher.command, "rofi -show drun");
    }

    #[test]
    fn partial_file_gets_defaults() {
        let dir = std::env::temp_dir().join(format!("kairo-cfg-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("partial.toml");
        std::fs::write(&path, "[appearance]\ncorner_radius = 8\n").unwrap();
        let cfg = Config::load(&path).unwrap();
        assert_eq!(cfg.appearance.corner_radius, 8);
        assert_eq!(cfg.layout.default, "tile");
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn invalid_toml_is_an_error() {
        let dir = std::env::temp_dir().join(format!("kairo-cfg-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("bad.toml");
        std::fs::write(&path, "this is not toml [[[").unwrap();
        assert!(matches!(Config::load(&path), Err(ConfigError::Parse { .. })));
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn validation_reports_problems() {
        let mut cfg = Config::default();
        cfg.layout.default = "nonsense".into();
        cfg.appearance.background = "zzz".into();
        cfg.appearance.opacity_active = 2.0;
        let w = cfg.validate();
        assert!(w.iter().any(|s| s.contains("layout.default")), "{w:?}");
        assert!(w.iter().any(|s| s.contains("background")), "{w:?}");
        assert!(w.iter().any(|s| s.contains("opacity_active")), "{w:?}");
        assert!(Config::default().validate().is_empty());
    }

    #[test]
    fn color_parsing() {
        assert_eq!(
            color_from_hex("#fff").unwrap(),
            Color { r: 255, g: 255, b: 255, a: 255 }
        );
        assert_eq!(
            color_from_hex("#e0b060").unwrap(),
            Color { r: 224, g: 176, b: 96, a: 255 }
        );
        assert_eq!(
            color_from_hex("0xE0B06080").unwrap(),
            Color { r: 224, g: 176, b: 96, a: 128 }
        );
        assert!(color_from_hex("#12345").is_err());
        assert!(color_from_hex("nope").is_err());
    }

    #[test]
    fn watcher_detects_changes() {
        let dir = std::env::temp_dir().join(format!("kairo-cfg-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("watched.toml");
        std::fs::write(&path, "[appearance]\ncorner_radius = 0\n").unwrap();
        let mut watcher = FileWatcher::new(&path);
        assert!(!watcher.changed(), "baseline establishes no change");
        std::thread::sleep(std::time::Duration::from_millis(20));
        std::fs::write(&path, "[appearance]\ncorner_radius = 4\n").unwrap();
        assert!(watcher.changed(), "rewrite detected");
        assert!(!watcher.changed(), "no further change");
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn mango_migration() {
        let sample = "\
# mango config
animations=1
animation_duration_open=250
gaps_in=4
gaps_out=12
mwfact=0.55
nmaster=2
r_radius=6
bind=ALT,Return,spawn,foot
bind=ALT,q,killclient
bind=SUPER,1,viewtags,1
bind=SUPER,s,setlayout,scroller
bind=SUPER,m,quit
unknown_thing=42
bind=SUPER,x,notanaction
";
        let report = mango::migrate_ini(sample);
        let cfg = report.config;
        assert!(cfg.animations.enabled);
        assert_eq!(cfg.animations.duration_open, 250);
        assert_eq!(cfg.layout.gap_inner, 4);
        assert_eq!(cfg.layout.gap_outer, 12);
        assert!((cfg.layout.main_factor - 0.55).abs() < 1e-6);
        assert_eq!(cfg.layout.master_count, 2);
        assert_eq!(cfg.appearance.corner_radius, 6);
        assert_eq!(cfg.bindings.keyboard.len(), 5);
        let kill = cfg.bindings.keyboard.iter().find(|b| b.action == "kill").unwrap();
        assert_eq!(kill.mods, "ALT");
        assert_eq!(kill.key, "q");
        let spawn = cfg
            .bindings
            .keyboard
            .iter()
            .find(|b| b.action == "spawn")
            .unwrap();
        assert_eq!(spawn.args, vec!["foot".to_string()]);
        assert_eq!(
            report.unmapped.len(),
            2,
            "unknown key and unknown action reported"
        );
        assert!(report.unmapped[0].contains("unknown_thing"));
        assert!(report.unmapped[1].contains("notanaction"));
    }
}
