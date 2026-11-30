//! Shared primitives for the Kairo compositor workspace: identifiers,
//! geometry, colors, directions and layout kinds. This crate has no
//! dependencies so every other crate can build on it.

/// Number of tags, MangoWM-compatible.
pub const TAG_COUNT: usize = 9;

/// Index of a tag: `1..=TAG_COUNT`.
pub type TagIndex = u8;

/// Stable identifier of a managed window (Wayland or XWayland).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct WindowId(pub u64);

impl WindowId {
    pub fn raw(self) -> u64 {
        self.0
    }
}

/// Integer point in logical output coordinates.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Hash)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

/// Integer size in logical pixels.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Hash)]
pub struct Size {
    pub w: i32,
    pub h: i32,
}

impl Size {
    pub fn new(w: i32, h: i32) -> Self {
        Size { w, h }
    }

    pub fn is_positive(self) -> bool {
        self.w > 0 && self.h > 0
    }
}

/// Axis-aligned rectangle in logical output coordinates.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Hash)]
pub struct Rect {
    pub loc: Point,
    pub size: Size,
}

impl Rect {
    pub fn new(x: i32, y: i32, w: i32, h: i32) -> Self {
        Rect {
            loc: Point { x, y },
            size: Size { w, h },
        }
    }

    pub fn x(&self) -> i32 {
        self.loc.x
    }

    pub fn y(&self) -> i32 {
        self.loc.y
    }

    pub fn w(&self) -> i32 {
        self.size.w
    }

    pub fn h(&self) -> i32 {
        self.size.h
    }

    pub fn right(&self) -> i32 {
        self.x() + self.w()
    }

    pub fn bottom(&self) -> i32 {
        self.y() + self.h()
    }

    pub fn center(&self) -> Point {
        Point {
            x: self.x() + self.w() / 2,
            y: self.y() + self.h() / 2,
        }
    }

    pub fn contains(&self, p: Point) -> bool {
        p.x >= self.x() && p.x < self.right() && p.y >= self.y() && p.y < self.bottom()
    }

    pub fn intersects(&self, other: &Rect) -> bool {
        self.x() < other.right()
            && other.x() < self.right()
            && self.y() < other.bottom()
            && other.y() < self.bottom()
    }

    pub fn intersection(&self, other: &Rect) -> Option<Rect> {
        if !self.intersects(other) {
            return None;
        }
        let x1 = self.x().max(other.x());
        let y1 = self.y().max(other.y());
        let x2 = self.right().min(other.right());
        let y2 = self.bottom().min(other.bottom());
        Some(Rect::new(x1, y1, x2 - x1, y2 - y1))
    }

    pub fn area(&self) -> i64 {
        self.w() as i64 * self.h() as i64
    }

    /// Smallest rectangle covering both inputs.
    pub fn union(a: &Rect, b: &Rect) -> Rect {
        let x1 = a.x().min(b.x());
        let y1 = a.y().min(b.y());
        let x2 = a.right().max(b.right());
        let y2 = a.bottom().max(b.bottom());
        Rect::new(x1, y1, x2 - x1, y2 - y1)
    }

    /// Shrink by `amount` on every side, clamped at the center.
    pub fn shrink(&self, amount: i32) -> Rect {
        let amount = amount.max(0);
        let w = (self.w() - 2 * amount).max(0);
        let h = (self.h() - 2 * amount).max(0);
        Rect::new(
            self.x() + amount.min(self.w() / 2),
            self.y() + amount.min(self.h() / 2),
            w,
            h,
        )
    }

    pub fn grow(&self, amount: i32) -> Rect {
        Rect::new(
            self.x() - amount,
            self.y() - amount,
            self.w() + 2 * amount,
            self.h() + 2 * amount,
        )
    }
}

/// Cardinal direction for focus and movement actions.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    Left,
    Right,
    Up,
    Down,
}

/// Split axis of a region.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Axis {
    Horizontal,
    Vertical,
}

impl Axis {
    pub fn other(self) -> Axis {
        match self {
            Axis::Horizontal => Axis::Vertical,
            Axis::Vertical => Axis::Horizontal,
        }
    }

    /// Extent of `size` along this axis.
    pub fn extent(self, size: Size) -> i32 {
        match self {
            Axis::Horizontal => size.w,
            Axis::Vertical => size.h,
        }
    }
}

/// Position of the master column/row in master-stack layouts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MasterPosition {
    Left,
    Right,
    Top,
    Bottom,
    Center,
}

/// Every layout supported by Kairo, named exactly like their MangoWM
/// counterparts for configuration compatibility.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LayoutKind {
    /// `tile`, `center_tile`, `right_tile`, `vertical_tile`
    MasterStack {
        master: MasterPosition,
    },
    /// `scroller` / `vertical_scroller`
    Scroller {
        vertical: bool,
    },
    /// `monocle`
    Monocle,
    /// `dwindle`
    Dwindle,
    /// `grid` / `vertical_grid`
    Grid {
        vertical: bool,
    },
    /// `deck` / `vertical_deck`
    Deck {
        vertical: bool,
    },
    /// `fair` / `vertical_fair`
    Fair {
        vertical: bool,
    },
}

impl Default for LayoutKind {
    fn default() -> Self {
        LayoutKind::MasterStack {
            master: MasterPosition::Left,
        }
    }
}

impl LayoutKind {
    pub fn name(&self) -> &'static str {
        match self {
            LayoutKind::MasterStack {
                master: MasterPosition::Left,
            } => "tile",
            LayoutKind::MasterStack {
                master: MasterPosition::Center,
            } => "center_tile",
            LayoutKind::MasterStack {
                master: MasterPosition::Right,
            } => "right_tile",
            LayoutKind::MasterStack { .. } => "vertical_tile",
            LayoutKind::Scroller { vertical: false } => "scroller",
            LayoutKind::Scroller { .. } => "vertical_scroller",
            LayoutKind::Monocle => "monocle",
            LayoutKind::Dwindle => "dwindle",
            LayoutKind::Grid { vertical: false } => "grid",
            LayoutKind::Grid { .. } => "vertical_grid",
            LayoutKind::Deck { vertical: false } => "deck",
            LayoutKind::Deck { .. } => "vertical_deck",
            LayoutKind::Fair { vertical: false } => "fair",
            LayoutKind::Fair { .. } => "vertical_fair",
        }
    }

    pub fn from_name(name: &str) -> Option<LayoutKind> {
        match name {
            "tile" => Some(LayoutKind::MasterStack {
                master: MasterPosition::Left,
            }),
            "center_tile" => Some(LayoutKind::MasterStack {
                master: MasterPosition::Center,
            }),
            "right_tile" => Some(LayoutKind::MasterStack {
                master: MasterPosition::Right,
            }),
            "vertical_tile" => Some(LayoutKind::MasterStack {
                master: MasterPosition::Top,
            }),
            "scroller" => Some(LayoutKind::Scroller { vertical: false }),
            "vertical_scroller" => Some(LayoutKind::Scroller { vertical: true }),
            "monocle" => Some(LayoutKind::Monocle),
            "dwindle" => Some(LayoutKind::Dwindle),
            "grid" => Some(LayoutKind::Grid { vertical: false }),
            "vertical_grid" => Some(LayoutKind::Grid { vertical: true }),
            "deck" => Some(LayoutKind::Deck { vertical: false }),
            "vertical_deck" => Some(LayoutKind::Deck { vertical: true }),
            "fair" => Some(LayoutKind::Fair { vertical: false }),
            "vertical_fair" => Some(LayoutKind::Fair { vertical: true }),
            _ => None,
        }
    }

    pub fn all_names() -> &'static [&'static str] {
        &[
            "tile",
            "center_tile",
            "right_tile",
            "vertical_tile",
            "scroller",
            "vertical_scroller",
            "monocle",
            "dwindle",
            "grid",
            "vertical_grid",
            "deck",
            "vertical_deck",
            "fair",
            "vertical_fair",
        ]
    }
}

/// RGBA color, components 0-255.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Color {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

/// Inner and outer gaps in logical pixels.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Gaps {
    pub inner: i32,
    pub outer: i32,
}

/// One window's placement produced by the layout engine. `stacked_with`
/// lists windows tabbed into the same cell (deck/monocle); the first entry
/// is the window on top.
#[derive(Debug, Clone, PartialEq)]
pub struct Tile {
    pub window: WindowId,
    pub rect: Rect,
    pub stacked_with: Vec<WindowId>,
}

impl Tile {
    pub fn is_tabbed(&self) -> bool {
        !self.stacked_with.is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rect_geometry() {
        let r = Rect::new(10, 20, 30, 40);
        assert_eq!(r.right(), 40);
        assert_eq!(r.bottom(), 60);
        assert_eq!(r.center(), Point { x: 25, y: 40 });
        assert!(r.contains(Point { x: 10, y: 20 }));
        assert!(!r.contains(Point { x: 40, y: 20 }));
        assert!(!r.contains(Point { x: 9, y: 20 }));
    }

    #[test]
    fn rect_intersection_and_union() {
        let a = Rect::new(0, 0, 10, 10);
        let b = Rect::new(5, 5, 10, 10);
        let i = a.intersection(&b).unwrap();
        assert_eq!(i, Rect::new(5, 5, 5, 5));
        let u = Rect::union(&a, &b);
        assert_eq!(u, Rect::new(0, 0, 15, 15));
        assert!(a.intersection(&Rect::new(20, 20, 5, 5)).is_none());
    }

    #[test]
    fn rect_shrink_clamps_at_center() {
        let r = Rect::new(0, 0, 10, 8);
        assert_eq!(r.shrink(2), Rect::new(2, 2, 6, 4));
        assert_eq!(r.shrink(100), Rect::new(5, 4, 0, 0));
        assert_eq!(r.grow(2), Rect::new(-2, -2, 14, 12));
    }

    #[test]
    fn layout_kind_names_round_trip() {
        for name in LayoutKind::all_names() {
            let kind = LayoutKind::from_name(name).expect("known name");
            assert_eq!(kind.name(), name, "round trip for {name}");
        }
        assert!(LayoutKind::from_name("nonsense").is_none());
    }

    #[test]
    fn axis_helpers() {
        assert_eq!(Axis::Horizontal.other(), Axis::Vertical);
        assert_eq!(Axis::Vertical.extent(Size::new(3, 7)), 7);
    }
}
