//! Input binding parsing: modifier and key strings, action names (with
//! MangoWM-compatible aliases) and the default binding set.

use kairo_common::{Direction, LayoutKind, TAG_COUNT};

/// Keyboard modifiers bound to a key.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Mods {
    pub shift: bool,
    pub ctrl: bool,
    pub alt: bool,
    pub logo: bool,
}

impl Mods {
    pub fn is_empty(&self) -> bool {
        !(self.shift || self.ctrl || self.alt || self.logo)
    }

    /// Parse `SUPER+CTRL+SHIFT` style strings; `,` is accepted as a
    /// separator too, matching MangoWM config syntax.
    pub fn parse(s: &str) -> Result<Mods, String> {
        let mut m = Mods::default();
        let s = s.trim();
        if s.is_empty() || s.eq_ignore_ascii_case("none") {
            return Ok(m);
        }
        for token in s.split(['+', ',']) {
            let t = token.trim();
            if t.is_empty() {
                continue;
            }
            match t.to_ascii_uppercase().as_str() {
                "SUPER" | "MOD4" | "LOGO" | "WIN" => m.logo = true,
                "CTRL" | "CONTROL" => m.ctrl = true,
                "ALT" | "MOD1" => m.alt = true,
                "SHIFT" => m.shift = true,
                "NONE" => {}
                other => return Err(format!("unknown modifier '{other}'")),
            }
        }
        Ok(m)
    }
}

/// A key: either an XKB keysym name or a raw keycode (`code:24`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum KeySpec {
    Name(String),
    Code(u32),
}

pub fn parse_key(s: &str) -> Result<KeySpec, String> {
    let t = s.trim();
    if let Some(code) = t.strip_prefix("code:") {
        let c: u32 = code
            .trim()
            .parse()
            .map_err(|_| format!("invalid keycode '{t}'"))?;
        return Ok(KeySpec::Code(c));
    }
    if t.is_empty() {
        return Err("empty key name".to_string());
    }
    Ok(KeySpec::Name(t.to_string()))
}

pub fn parse_dir(s: &str) -> Result<Direction, String> {
    match s.trim().to_ascii_lowercase().as_str() {
        "left" | "h" | "west" => Ok(Direction::Left),
        "right" | "l" | "east" => Ok(Direction::Right),
        "up" | "k" | "north" => Ok(Direction::Up),
        "down" | "j" | "south" => Ok(Direction::Down),
        other => Err(format!("unknown direction '{other}'")),
    }
}

/// Every action the compositor can execute.
#[derive(Debug, Clone, PartialEq)]
pub enum Action {
    Spawn(String),
    Kill,
    Focus(Direction),
    MoveWindow(Direction),
    ViewTag(u8),
    ToggleViewTag(u8),
    MoveToTag(u8),
    ToggleWindowTag(u8),
    NextLayout,
    PrevLayout,
    SetLayout(LayoutKind),
    ResizeMain(f32),
    MasterCount(isize),
    ToggleFloating,
    ToggleFullscreen,
    ToggleFakeFullscreen,
    ToggleMaximize,
    Minimize,
    Restore,
    ToggleGlobal,
    ToggleOverlay,
    ToggleScratchpad(String),
    AppSwitchNext,
    AppSwitchPrev,
    Overview,
    Reload,
    Quit,
    Launcher,
    FocusOutput(Direction),
    MoveToOutput(Direction),
    MoveWindowToOutput(Direction),
}

/// A fully parsed key binding.
#[derive(Debug, Clone, PartialEq)]
pub struct ParsedBinding {
    pub mods: Mods,
    pub key: KeySpec,
    pub action: Action,
}

fn parse_tag(s: &str) -> Result<u8, String> {
    let t: u8 = s
        .trim()
        .parse()
        .map_err(|_| format!("tag '{s}' is not a number"))?;
    if t < 1 || t as usize > TAG_COUNT {
        return Err(format!("tag {t} out of range 1..={TAG_COUNT}"));
    }
    Ok(t)
}

/// Parse an action name (MangoWM aliases accepted) with its arguments.
pub fn parse_action(name: &str, args: &[String]) -> Result<Action, String> {
    let n = name.trim().to_ascii_lowercase();
    let arg = |i: usize| args.get(i).map(String::as_str).unwrap_or("");
    match n.as_str() {
        "spawn" => Ok(Action::Spawn(args.join(" "))),
        "kill" | "killclient" => Ok(Action::Kill),
        "focus" => Ok(Action::Focus(parse_dir(arg(0))?)),
        "move_window" | "movewindow" => Ok(Action::MoveWindow(parse_dir(arg(0))?)),
        "view_tag" | "viewtags" => Ok(Action::ViewTag(parse_tag(arg(0))?)),
        "toggle_view_tag" | "toggletags" => Ok(Action::ToggleViewTag(parse_tag(arg(0))?)),
        "move_to_tag" | "movetags" | "tagwindow" => Ok(Action::MoveToTag(parse_tag(arg(0))?)),
        "toggle_window_tag" | "toggletagwindow" => Ok(Action::ToggleWindowTag(parse_tag(arg(0))?)),
        "next_layout" | "setlayoutnext" => Ok(Action::NextLayout),
        "prev_layout" | "setlayoutprev" => Ok(Action::PrevLayout),
        "set_layout" | "setlayout" => {
            let kind = LayoutKind::from_name(arg(0).trim())
                .ok_or_else(|| format!("unknown layout '{}'", arg(0)))?;
            Ok(Action::SetLayout(kind))
        }
        "resize_main" | "setmfact" | "mwfact" => {
            let d: f32 = arg(0)
                .trim()
                .parse()
                .map_err(|_| format!("resize_main needs a float, got '{}'", arg(0)))?;
            Ok(Action::ResizeMain(d))
        }
        "master_count_inc" => Ok(Action::MasterCount(1)),
        "master_count_dec" => Ok(Action::MasterCount(-1)),
        "toggle_floating" | "togglefloating" => Ok(Action::ToggleFloating),
        "toggle_fullscreen" | "togglefullscreen" => Ok(Action::ToggleFullscreen),
        "toggle_fake_fullscreen" | "togglefakefullscreen" => Ok(Action::ToggleFakeFullscreen),
        "toggle_maximize" | "togglemaximize" => Ok(Action::ToggleMaximize),
        "minimize" => Ok(Action::Minimize),
        "restore" => Ok(Action::Restore),
        "toggle_global" | "toggleglobal" => Ok(Action::ToggleGlobal),
        "toggle_overlay" | "toggleoverlay" => Ok(Action::ToggleOverlay),
        "scratchpad" | "togglescratchpad" | "toggle_scratchpad" => {
            let name = arg(0).trim();
            if name.is_empty() {
                return Err("scratchpad requires a name argument".to_string());
            }
            Ok(Action::ToggleScratchpad(name.to_string()))
        }
        "app_switch_next" => Ok(Action::AppSwitchNext),
        "app_switch_prev" => Ok(Action::AppSwitchPrev),
        "overview" => Ok(Action::Overview),
        "reload" => Ok(Action::Reload),
        "quit" | "exit" => Ok(Action::Quit),
        "launcher" => Ok(Action::Launcher),
        "focus_output" => Ok(Action::FocusOutput(parse_dir(arg(0))?)),
        "move_to_output" => Ok(Action::MoveToOutput(parse_dir(arg(0))?)),
        "move_window_to_output" => Ok(Action::MoveWindowToOutput(parse_dir(arg(0))?)),
        other => Err(format!("unknown action '{other}'")),
    }
}

/// Parse mods + key + action + args into a binding.
pub fn parse_binding(
    mods: &str,
    key: &str,
    action: &str,
    args: &[String],
) -> Result<ParsedBinding, String> {
    Ok(ParsedBinding {
        mods: Mods::parse(mods)?,
        key: parse_key(key)?,
        action: parse_action(action, args)?,
    })
}

/// Mouse actions bound to pointer buttons.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MouseAction {
    MoveWindow,
    ResizeWindow,
    Focus,
}

pub fn parse_mouse_action(s: &str) -> Result<MouseAction, String> {
    match s.trim().to_ascii_lowercase().as_str() {
        "move_window" | "movewindow" => Ok(MouseAction::MoveWindow),
        "resize_window" | "resizewindow" => Ok(MouseAction::ResizeWindow),
        "focus" => Ok(MouseAction::Focus),
        other => Err(format!("unknown mouse action '{other}'")),
    }
}

pub fn parse_mouse_button(s: &str) -> Result<String, String> {
    match s.trim().to_ascii_lowercase().as_str() {
        "left" | "right" | "middle" => Ok(s.trim().to_ascii_lowercase()),
        other => Err(format!("unknown mouse button '{other}'")),
    }
}

/// A default binding as plain data; converted into the config format and
/// parsed with [`parse_binding`].
#[derive(Debug, Clone, PartialEq)]
pub struct KeyBindingSpec {
    pub mods: &'static str,
    pub key: &'static str,
    pub action: &'static str,
    pub args: Vec<String>,
}

fn spec(
    mods: &'static str,
    key: &'static str,
    action: &'static str,
    args: &[&str],
) -> KeyBindingSpec {
    KeyBindingSpec {
        mods,
        key,
        action,
        args: args.iter().map(|s| s.to_string()).collect(),
    }
}

const TAG_KEYS: [&str; TAG_COUNT] = ["1", "2", "3", "4", "5", "6", "7", "8", "9"];

/// The default keyboard bindings: MangoWM's classic defaults (Alt+Return
/// terminal, Alt+Space launcher, Alt+Q kill) plus a full Kairo set.
pub fn default_bindings() -> Vec<KeyBindingSpec> {
    let mut v = vec![
        spec("SUPER", "Return", "spawn", &["alacritty"]),
        spec("ALT", "Return", "spawn", &["foot"]),
        spec("ALT", "space", "launcher", &[]),
        spec("ALT", "q", "kill", &[]),
        spec("SUPER", "q", "kill", &[]),
        spec("SUPER", "m", "quit", &[]),
        spec("SUPER", "f", "toggle_fullscreen", &[]),
        spec("SUPER+SHIFT", "f", "toggle_fake_fullscreen", &[]),
        spec("SUPER", "space", "next_layout", &[]),
        spec("SUPER+SHIFT", "space", "toggle_floating", &[]),
        spec("SUPER", "t", "set_layout", &["tile"]),
        spec("SUPER", "c", "set_layout", &["center_tile"]),
        spec("SUPER", "g", "set_layout", &["grid"]),
        spec("SUPER", "d", "set_layout", &["dwindle"]),
        spec("SUPER", "e", "set_layout", &["deck"]),
        spec("SUPER", "o", "set_layout", &["monocle"]),
        spec("SUPER", "s", "set_layout", &["scroller"]),
        spec("SUPER", "v", "set_layout", &["vertical_scroller"]),
        spec("SUPER", "h", "resize_main", &["-0.05"]),
        spec("SUPER", "l", "resize_main", &["0.05"]),
        spec("SUPER", "comma", "master_count_inc", &[]),
        spec("SUPER", "period", "master_count_dec", &[]),
        spec("SUPER", "Left", "focus", &["left"]),
        spec("SUPER", "Right", "focus", &["right"]),
        spec("SUPER", "Up", "focus", &["up"]),
        spec("SUPER", "Down", "focus", &["down"]),
        spec("SUPER+CTRL", "Left", "move_window", &["left"]),
        spec("SUPER+CTRL", "Right", "move_window", &["right"]),
        spec("SUPER+CTRL", "Up", "move_window", &["up"]),
        spec("SUPER+CTRL", "Down", "move_window", &["down"]),
        spec("SUPER", "Tab", "app_switch_next", &[]),
        spec("SUPER+SHIFT", "Tab", "app_switch_prev", &[]),
        spec("SUPER", "Escape", "overview", &[]),
        spec("SUPER+SHIFT", "r", "reload", &[]),
        spec("SUPER", "minus", "restore", &[]),
        spec("SUPER", "u", "toggle_scratchpad", &["term"]),
        spec("SUPER+SHIFT", "Left", "move_window_to_output", &["left"]),
        spec("SUPER+SHIFT", "Right", "move_window_to_output", &["right"]),
        spec("SUPER+CTRL", "Left", "focus_output", &["left"]),
        spec("SUPER+CTRL", "Right", "focus_output", &["right"]),
    ];
    for (i, key) in TAG_KEYS.iter().enumerate() {
        let tag = (i + 1).to_string();
        v.push(spec("SUPER", key, "view_tag", &[&tag]));
        v.push(spec("SUPER+SHIFT", key, "move_to_tag", &[&tag]));
        v.push(spec("SUPER+ALT", key, "toggle_view_tag", &[&tag]));
        v.push(spec("SUPER+CTRL", key, "toggle_window_tag", &[&tag]));
    }
    v
}

/// Default mouse bindings.
pub fn default_mouse_bindings() -> Vec<(&'static str, &'static str, MouseAction)> {
    vec![
        ("SUPER", "left", MouseAction::MoveWindow),
        ("SUPER", "right", MouseAction::ResizeWindow),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mods_parse() {
        let m = Mods::parse("SUPER+CTRL").unwrap();
        assert!(m.logo && m.ctrl && !m.alt && !m.shift);
        let m = Mods::parse("alt,shift").unwrap();
        assert!(m.alt && m.shift && !m.logo);
        assert!(Mods::parse("NONE").unwrap().is_empty());
        assert!(Mods::parse("").unwrap().is_empty());
        assert!(Mods::parse("SUPER+HYPER").is_err());
    }

    #[test]
    fn key_parse() {
        assert_eq!(
            parse_key(" Return ").unwrap(),
            KeySpec::Name("Return".into())
        );
        assert_eq!(parse_key("code:24").unwrap(), KeySpec::Code(24));
        assert!(parse_key("code:xyz").is_err());
        assert!(parse_key("").is_err());
    }

    #[test]
    fn action_parse_full_table() {
        assert_eq!(
            parse_action("spawn", &["foot".into()]).unwrap(),
            Action::Spawn("foot".into())
        );
        assert_eq!(parse_action("killclient", &[]).unwrap(), Action::Kill);
        assert_eq!(
            parse_action("focus", &["left".into()]).unwrap(),
            Action::Focus(Direction::Left)
        );
        assert_eq!(
            parse_action("viewtags", &["3".into()]).unwrap(),
            Action::ViewTag(3)
        );
        assert!(parse_action("viewtags", &["0".into()]).is_err());
        assert!(parse_action("viewtags", &["10".into()]).is_err());
        assert_eq!(
            parse_action("setlayout", &["vertical_scroller".into()]).unwrap(),
            Action::SetLayout(LayoutKind::Scroller { vertical: true })
        );
        assert!(parse_action("setlayout", &["nope".into()]).is_err());
        assert_eq!(
            parse_action("resize_main", &["0.05".into()]).unwrap(),
            Action::ResizeMain(0.05)
        );
        assert!(parse_action("resize_main", &["fast".into()]).is_err());
        assert_eq!(parse_action("exit", &[]).unwrap(), Action::Quit);
        assert!(parse_action("does_not_exist", &[]).is_err());
    }

    #[test]
    fn mouse_parse() {
        assert_eq!(
            parse_mouse_action("MoveWindow").unwrap(),
            MouseAction::MoveWindow
        );
        assert_eq!(parse_mouse_button("RIGHT").unwrap(), "right");
        assert!(parse_mouse_action("fling").is_err());
        assert!(parse_mouse_button("side").is_err());
    }

    #[test]
    fn default_bindings_all_parse() {
        let bindings = default_bindings();
        assert!(bindings.len() >= 50, "expected a full default set");
        for b in &bindings {
            let parsed = parse_binding(b.mods, b.key, b.action, &b.args)
                .unwrap_or_else(|e| panic!("default binding {b:?} failed: {e}"));
            match parsed.key {
                KeySpec::Name(name) => assert!(!name.is_empty()),
                KeySpec::Code(_) => {}
            }
        }
        // Mango compatibility defaults present.
        let has_alt_enter = bindings
            .iter()
            .any(|b| b.mods == "ALT" && b.key == "Return" && b.action == "spawn");
        assert!(has_alt_enter);
        let tag_binds = bindings.iter().filter(|b| b.action == "view_tag").count();
        assert_eq!(tag_binds, TAG_COUNT);
    }

    #[test]
    fn default_mouse_bindings_parse() {
        for (mods, button, _action) in default_mouse_bindings() {
            assert!(Mods::parse(mods).is_ok());
            assert!(parse_mouse_button(button).is_ok());
        }
    }
}
