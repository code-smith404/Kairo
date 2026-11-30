//! Layout engine: pure functions from (layout state, ordered windows, area)
//! to tiles. Every tiling-family layout exactly partitions its region; the
//! scroller intentionally extends beyond the visible area and the strict
//! grid leaves empty cells in ragged groups, matching dwm-style behavior.

use kairo_common::{Axis, Gaps, LayoutKind, MasterPosition, Rect, Tile, WindowId};

pub const MAIN_FACTOR_MIN: f32 = 0.05;
pub const MAIN_FACTOR_MAX: f32 = 0.95;
pub const SCROLLER_STRUCTS_DEFAULT: i32 = 20;

/// Mutable per-tag layout state (factor, master count, scroller position).
#[derive(Debug, Clone, PartialEq)]
pub struct LayoutState {
    pub kind: LayoutKind,
    /// Fraction of the area given to the master column/row.
    pub main_factor: f32,
    /// Number of windows in the master column/row.
    pub master_count: usize,
    /// Index into the window list that the scroller keeps in view.
    pub scroller_index: usize,
    /// Width/height of scroller windows as a fraction of the visible extent.
    pub scroller_proportion: f32,
    /// Margin kept at the scroller edges, logical pixels.
    pub scroller_structs: i32,
}

impl LayoutState {
    pub fn new(kind: LayoutKind) -> Self {
        LayoutState {
            kind,
            main_factor: 0.6,
            master_count: 1,
            scroller_index: 0,
            scroller_proportion: 0.9,
            scroller_structs: SCROLLER_STRUCTS_DEFAULT,
        }
    }

    pub fn resize_main(&mut self, delta: f32) {
        self.main_factor = (self.main_factor + delta).clamp(MAIN_FACTOR_MIN, MAIN_FACTOR_MAX);
    }

    pub fn cycle_master_count(&mut self, delta: isize) {
        let next = self.master_count as isize + delta;
        self.master_count = next.clamp(0, 9) as usize;
    }

    /// Clamp the scroller index against a window list of `len` entries and
    /// move it by `delta`.
    pub fn step_scroller(&mut self, len: usize, delta: isize) {
        if len == 0 {
            self.scroller_index = 0;
            return;
        }
        let target = self.scroller_index as isize + delta;
        self.scroller_index = target.clamp(0, len as isize - 1) as usize;
    }
}

/// Gaps and layout-independent parameters handed to [`arrange`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct LayoutOpts {
    pub gaps: Gaps,
}

/// Arrange `windows` within `area`. Window order is layout order: index 0 is
/// the first/master window. With a single window every layout fills the area.
pub fn arrange(
    state: &LayoutState,
    windows: &[WindowId],
    area: Rect,
    opts: LayoutOpts,
) -> Vec<Tile> {
    if windows.is_empty() || !area.size.is_positive() {
        return Vec::new();
    }
    let effective = area.shrink(opts.gaps.outer.max(0));
    if !effective.size.is_positive() {
        return Vec::new();
    }
    let inner = (opts.gaps.inner.max(0)) / 2;
    if windows.len() == 1 {
        return vec![Tile {
            window: windows[0],
            rect: effective.shrink(inner),
            stacked_with: Vec::new(),
        }];
    }
    let mut tiles = match state.kind {
        LayoutKind::MasterStack { master } => master_stack(state, windows, effective, master),
        LayoutKind::Scroller { vertical } => scroller(state, windows, effective, vertical),
        LayoutKind::Monocle => monocle(windows, effective),
        LayoutKind::Dwindle => dwindle(windows, effective, Axis::Horizontal, state.main_factor),
        LayoutKind::Grid { vertical } => grid(windows, effective, vertical),
        LayoutKind::Deck { vertical } => deck(state, windows, effective, vertical),
        LayoutKind::Fair { vertical } => fair(windows, effective, vertical),
    };
    for tile in &mut tiles {
        tile.rect = tile.rect.shrink(inner);
    }
    tiles
}

/// Divide `region` into `count` equal slices along `axis`.
fn split_evenly(region: Rect, axis: Axis, count: usize) -> Vec<Rect> {
    if count == 0 {
        return Vec::new();
    }
    let ext = axis.extent(region.size);
    let base = ext / count as i32;
    let rem = ext % count as i32;
    let mut out = Vec::with_capacity(count);
    let mut offset = 0;
    for i in 0..count {
        let len = base + if (i as i32) < rem { 1 } else { 0 };
        let rect = match axis {
            Axis::Horizontal => Rect::new(region.x() + offset, region.y(), len, region.h()),
            Axis::Vertical => Rect::new(region.x(), region.y() + offset, region.w(), len),
        };
        out.push(rect);
        offset += len;
    }
    out
}

/// Split `area` into two parts along `axis`, the first sized by `ratio`.
fn split_at_ratio(area: Rect, axis: Axis, ratio: f32) -> (Rect, Rect) {
    let ext = axis.extent(area.size);
    let first = ((ext as f32) * ratio).round() as i32;
    let first = first.clamp(0, ext);
    match axis {
        Axis::Horizontal => (
            Rect::new(area.x(), area.y(), first, area.h()),
            Rect::new(area.x() + first, area.y(), ext - first, area.h()),
        ),
        Axis::Vertical => (
            Rect::new(area.x(), area.y(), area.w(), first),
            Rect::new(area.x(), area.y() + first, area.w(), ext - first),
        ),
    }
}

fn stack_axis(master: MasterPosition) -> Axis {
    match master {
        MasterPosition::Top | MasterPosition::Bottom => Axis::Horizontal,
        _ => Axis::Vertical,
    }
}

fn master_stack(
    state: &LayoutState,
    windows: &[WindowId],
    area: Rect,
    master: MasterPosition,
) -> Vec<Tile> {
    let n = windows.len();
    let mc = state.master_count.min(n);
    let (main_wins, rest) = windows.split_at(mc);
    let vertical = matches!(master, MasterPosition::Top | MasterPosition::Bottom);
    let ext = if vertical { area.h() } else { area.w() };
    let main_ext = ((ext as f32) * state.main_factor).round() as i32;
    let main_ext = main_ext.clamp(0, ext);

    // (region, windows) pairs; an empty side keeps its windows merged into
    // the other region so no window is ever dropped.
    let mut regions: Vec<(Rect, &[WindowId])> = Vec::with_capacity(3);
    match master {
        MasterPosition::Left
        | MasterPosition::Right
        | MasterPosition::Top
        | MasterPosition::Bottom => {
            let (main_region, stack_region) = match master {
                MasterPosition::Left => (
                    Rect::new(area.x(), area.y(), main_ext, area.h()),
                    Rect::new(area.x() + main_ext, area.y(), area.w() - main_ext, area.h()),
                ),
                MasterPosition::Right => (
                    Rect::new(area.right() - main_ext, area.y(), main_ext, area.h()),
                    Rect::new(area.x(), area.y(), area.w() - main_ext, area.h()),
                ),
                MasterPosition::Top => (
                    Rect::new(area.x(), area.y(), area.w(), main_ext),
                    Rect::new(area.x(), area.y() + main_ext, area.w(), area.h() - main_ext),
                ),
                MasterPosition::Bottom => (
                    Rect::new(area.x(), area.bottom() - main_ext, area.w(), main_ext),
                    Rect::new(area.x(), area.y(), area.w(), area.h() - main_ext),
                ),
                MasterPosition::Center => unreachable!(),
            };
            if rest.is_empty() {
                regions.push((area, main_wins));
            } else if mc == 0 {
                regions.push((area, rest));
            } else {
                regions.push((main_region, main_wins));
                regions.push((stack_region, rest));
            }
        }
        MasterPosition::Center => {
            // MangoWM's center tile degenerates to the plain arrangement
            // when there are fewer than three windows.
            let side = if windows.len() <= 2 {
                0
            } else {
                ((area.w() - main_ext).max(0)) / 2
            };
            if side == 0 && windows.len() > 2 {
                regions.push((area, windows));
            } else if side == 0 {
                if rest.is_empty() {
                    regions.push((area, main_wins));
                } else if mc == 0 {
                    regions.push((area, rest));
                } else {
                    let (main_region, stack_region) = if matches!(master, MasterPosition::Center) {
                        (
                            Rect::new(area.x(), area.y(), main_ext, area.h()),
                            Rect::new(area.x() + main_ext, area.y(), area.w() - main_ext, area.h()),
                        )
                    } else {
                        unreachable!()
                    };
                    regions.push((main_region, main_wins));
                    regions.push((stack_region, rest));
                }
            } else {
                let center = Rect::new(area.x() + side, area.y(), area.w() - 2 * side, area.h());
                let left = Rect::new(area.x(), area.y(), side, area.h());
                let right = Rect::new(area.right() - side, area.y(), side, area.h());
                let lcount = rest.len().div_ceil(2);
                let (l, r) = rest.split_at(lcount);
                regions.push((center, main_wins));
                if !l.is_empty() {
                    regions.push((left, l));
                }
                if !r.is_empty() {
                    regions.push((right, r));
                }
            }
        }
    }

    let mut out = Vec::with_capacity(n);
    for (region, wins) in regions {
        if wins.is_empty() {
            continue;
        }
        for (i, rect) in split_evenly(region, stack_axis(master), wins.len())
            .into_iter()
            .enumerate()
        {
            out.push(Tile {
                window: wins[i],
                rect,
                stacked_with: Vec::new(),
            });
        }
    }
    out
}

fn scroller(state: &LayoutState, windows: &[WindowId], area: Rect, vertical: bool) -> Vec<Tile> {
    let axis = if vertical {
        Axis::Vertical
    } else {
        Axis::Horizontal
    };
    let ext = axis.extent(area.size);
    let structs = state.scroller_structs.max(0);
    let usable = (ext - 2 * structs).max(0) as f32;
    let proportion = state.scroller_proportion.clamp(0.05, 1.0);
    let win_ext = ((usable * proportion).round() as i32).max(1);
    let idx = state.scroller_index.min(windows.len() - 1);
    let before = (idx as i32) * win_ext;
    // Position the strip so the focused window's leading edge sits at the
    // structs margin; windows may extend past either edge of the area.
    let offset = structs - before;
    windows
        .iter()
        .enumerate()
        .map(|(i, w)| {
            let start = offset + (i as i32) * win_ext;
            let rect = if vertical {
                Rect::new(area.x(), area.y() + start, area.w(), win_ext)
            } else {
                Rect::new(area.x() + start, area.y(), win_ext, area.h())
            };
            Tile {
                window: *w,
                rect,
                stacked_with: Vec::new(),
            }
        })
        .collect()
}

fn monocle(windows: &[WindowId], area: Rect) -> Vec<Tile> {
    windows
        .iter()
        .map(|w| Tile {
            window: *w,
            rect: area,
            stacked_with: windows.iter().copied().filter(|o| o != w).collect(),
        })
        .collect()
}

/// dwm-style dwindle: the newest window splits the previous window's cell,
/// alternating the split axis; the first split uses the master factor.
fn dwindle(windows: &[WindowId], area: Rect, axis: Axis, first_factor: f32) -> Vec<Tile> {
    let mut out = Vec::with_capacity(windows.len());
    let mut cell = area;
    let mut current_axis = axis;
    for (i, w) in windows.iter().enumerate() {
        if i == windows.len() - 1 {
            out.push(Tile {
                window: *w,
                rect: cell,
                stacked_with: Vec::new(),
            });
            break;
        }
        let ratio = if i == 0 { first_factor } else { 0.5 };
        let (keep, give) = split_at_ratio(cell, current_axis, ratio);
        out.push(Tile {
            window: *w,
            rect: keep,
            stacked_with: Vec::new(),
        });
        cell = give;
        current_axis = current_axis.other();
    }
    out
}

/// Strict grid: `ceil(sqrt(n))` groups along `group_axis`, each group's
/// windows in fixed-size cells; a ragged group leaves empty cell space.
fn grid(windows: &[WindowId], area: Rect, vertical: bool) -> Vec<Tile> {
    let n = windows.len();
    let (group_count, group_axis) = if vertical {
        let rows = (n as f32).sqrt().ceil() as usize;
        (rows, Axis::Vertical)
    } else {
        let cols = (n as f32).sqrt().ceil() as usize;
        (cols, Axis::Horizontal)
    };
    let per_group = n.div_ceil(group_count);
    let inner_axis = group_axis.other();
    let mut out = Vec::with_capacity(n);
    let mut idx = 0;
    for grect in split_evenly(area, group_axis, group_count) {
        let count = (n - idx).min(per_group);
        if count == 0 {
            break;
        }
        let cell_ext = inner_axis.extent(grect.size) / per_group as i32;
        for j in 0..count {
            let rect = match inner_axis {
                Axis::Horizontal => Rect::new(
                    grect.x() + (j as i32) * cell_ext,
                    grect.y(),
                    cell_ext,
                    grect.h(),
                ),
                Axis::Vertical => Rect::new(
                    grect.x(),
                    grect.y() + (j as i32) * cell_ext,
                    grect.w(),
                    cell_ext,
                ),
            };
            out.push(Tile {
                window: windows[idx],
                rect,
                stacked_with: Vec::new(),
            });
            idx += 1;
        }
    }
    out
}

fn deck(state: &LayoutState, windows: &[WindowId], area: Rect, vertical: bool) -> Vec<Tile> {
    let mc = state.master_count.min(windows.len());
    let (main_wins, rest) = windows.split_at(mc);
    let ext = if vertical { area.h() } else { area.w() };
    let main_ext = (((ext as f32) * state.main_factor).round() as i32).clamp(0, ext);
    let (master_region, stack_region) = if rest.is_empty() || mc == 0 {
        (area, area)
    } else if vertical {
        (
            Rect::new(area.x(), area.y(), area.w(), main_ext),
            Rect::new(area.x(), area.y() + main_ext, area.w(), area.h() - main_ext),
        )
    } else {
        (
            Rect::new(area.x(), area.y(), main_ext, area.h()),
            Rect::new(area.x() + main_ext, area.y(), area.w() - main_ext, area.h()),
        )
    };
    let master_axis = if vertical {
        Axis::Horizontal
    } else {
        Axis::Vertical
    };
    let mut out = Vec::with_capacity(windows.len());
    for (i, rect) in split_evenly(master_region, master_axis, main_wins.len())
        .into_iter()
        .enumerate()
    {
        out.push(Tile {
            window: main_wins[i],
            rect,
            stacked_with: Vec::new(),
        });
    }
    if !rest.is_empty() {
        let stack: Vec<WindowId> = rest.to_vec();
        for (i, w) in stack.iter().enumerate() {
            let stacked_with: Vec<WindowId> = stack
                .iter()
                .enumerate()
                .filter(|(j, _)| *j != i)
                .map(|(_, o)| *o)
                .collect();
            out.push(Tile {
                window: *w,
                rect: stack_region,
                stacked_with,
            });
        }
    }
    out
}

/// Fair layout: `ceil(sqrt(n))` groups of near-equal window counts with
/// equal group widths; windows inside a group split it evenly, so the
/// layout always exactly covers the area.
fn fair(windows: &[WindowId], area: Rect, vertical: bool) -> Vec<Tile> {
    let n = windows.len();
    let (group_count, group_axis) = if vertical {
        let rows = (n as f32).sqrt().ceil() as usize;
        (rows, Axis::Vertical)
    } else {
        let cols = (n as f32).sqrt().ceil() as usize;
        (cols, Axis::Horizontal)
    };
    let inner_axis = group_axis.other();
    let base = n / group_count;
    let extra = n % group_count;
    let mut out = Vec::with_capacity(n);
    let mut idx = 0;
    for (i, region) in split_evenly(area, group_axis, group_count)
        .into_iter()
        .enumerate()
    {
        let count = base + if i < extra { 1 } else { 0 };
        if count == 0 {
            continue;
        }
        let slice = &windows[idx..idx + count];
        idx += count;
        for (j, rect) in split_evenly(region, inner_axis, count)
            .into_iter()
            .enumerate()
        {
            out.push(Tile {
                window: slice[j],
                rect,
                stacked_with: Vec::new(),
            });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use kairo_common::LayoutKind;

    fn ids(n: usize) -> Vec<WindowId> {
        (0..n as u64).map(WindowId).collect()
    }

    const AREA: Rect = Rect::new(0, 0, 1920, 1080);
    const OPTS: LayoutOpts = LayoutOpts {
        gaps: Gaps { inner: 0, outer: 0 },
    };

    fn all_kinds() -> Vec<LayoutKind> {
        LayoutKind::all_names()
            .iter()
            .filter_map(|n| LayoutKind::from_name(n))
            .collect()
    }

    fn assert_partition(tiles: &[Tile], windows: &[WindowId], area: Rect) {
        assert_partition_named(tiles, windows, area, "unnamed");
    }

    fn stacked_pair(tiles: &[Tile], i: usize, j: usize) -> bool {
        tiles[i].stacked_with.contains(&tiles[j].window)
            || tiles[j].stacked_with.contains(&tiles[i].window)
    }

    fn assert_partition_named(tiles: &[Tile], windows: &[WindowId], area: Rect, label: &str) {
        assert_eq!(tiles.len(), windows.len());
        let mut covered = 0i64;
        for (i, t) in tiles.iter().enumerate() {
            assert_eq!(t.window, windows[i]);
            assert!(t.rect.size.is_positive(), "tile {i} empty");
            assert!(
                area.intersection(&t.rect) == Some(t.rect),
                "tile {i} outside area: {:?} in {:?}",
                t.rect,
                area
            );
            // Windows stacked on the same rect (monocle/deck tabs) are
            // counted once.
            if !(0..i).any(|k| stacked_pair(tiles, k, i)) {
                covered += t.rect.area();
            }
            for j in i + 1..tiles.len() {
                if stacked_pair(tiles, i, j) {
                    assert_eq!(
                        t.rect, tiles[j].rect,
                        "stacked tiles {i} and {j} must share a rect"
                    );
                    continue;
                }
                assert!(
                    t.rect.intersection(&tiles[j].rect).is_none(),
                    "tiles {i} and {j} overlap: {:?} {:?}",
                    t.rect,
                    tiles[j].rect
                );
            }
        }
        assert_eq!(
            covered,
            area.area(),
            "tiles do not exactly cover the area in {label}"
        );
    }

    fn assert_disjoint_and_inside(tiles: &[Tile], windows: &[WindowId], area: Rect) {
        assert_eq!(tiles.len(), windows.len());
        for (i, t) in tiles.iter().enumerate() {
            assert!(t.rect.size.is_positive());
            assert!(
                area.intersection(&t.rect) == Some(t.rect),
                "tile {i} outside"
            );
            for j in i + 1..tiles.len() {
                if stacked_pair(tiles, i, j) {
                    continue;
                }
                assert!(
                    t.rect.intersection(&tiles[j].rect).is_none(),
                    "overlap at {i}"
                );
            }
        }
    }

    #[test]
    fn empty_and_single_window() {
        for kind in all_kinds() {
            let mut st = LayoutState::new(kind);
            st.scroller_proportion = 1.0;
            st.scroller_structs = 0;
            assert!(arrange(&st, &[], AREA, OPTS).is_empty(), "{kind:?} empty");
            let tiles = arrange(&st, &ids(1), AREA, OPTS);
            assert_partition(&tiles, &ids(1), AREA);
        }
    }

    #[test]
    fn tiling_family_partitions_exactly() {
        for kind in all_kinds() {
            // Scroller scrolls out of the area; strict grid leaves empty
            // cells in ragged groups by design.
            if matches!(kind, LayoutKind::Scroller { .. } | LayoutKind::Grid { .. }) {
                continue;
            }
            for n in [2usize, 3, 5, 7, 9] {
                let st = LayoutState::new(kind);
                let tiles = arrange(&st, &ids(n), AREA, OPTS);
                let label = format!("{kind:?} n={n}");
                assert_partition_named(&tiles, &ids(n), AREA, &label);
            }
        }
    }

    #[test]
    fn grid_is_disjoint_and_inside() {
        let st = LayoutState::new(LayoutKind::Grid { vertical: false });
        for n in [2usize, 3, 5, 7] {
            let tiles = arrange(&st, &ids(n), AREA, OPTS);
            assert_disjoint_and_inside(&tiles, &ids(n), AREA);
        }
        // Perfect square covers exactly.
        let tiles = arrange(&st, &ids(4), AREA, OPTS);
        assert_partition(&tiles, &ids(4), AREA);
    }

    #[test]
    fn gaps_keep_tiles_inside_and_disjoint() {
        let opts = LayoutOpts {
            gaps: Gaps {
                inner: 8,
                outer: 10,
            },
        };
        for kind in all_kinds() {
            if matches!(kind, LayoutKind::Scroller { .. }) {
                continue;
            }
            let st = LayoutState::new(kind);
            let tiles = arrange(&st, &ids(4), AREA, opts);
            let inner_area = AREA.shrink(10);
            for t in &tiles {
                assert!(inner_area.intersection(&t.rect) == Some(t.rect), "{kind:?}");
            }
            for (i, a) in tiles.iter().enumerate() {
                for (j, b) in tiles.iter().enumerate().skip(i + 1) {
                    if stacked_pair(&tiles, i, j) {
                        continue;
                    }
                    assert!(a.rect.intersection(&b.rect).is_none(), "{kind:?}");
                }
            }
        }
    }

    #[test]
    fn master_factor_controls_main_width() {
        let mut st = LayoutState::new(LayoutKind::MasterStack {
            master: MasterPosition::Left,
        });
        st.main_factor = 0.5;
        let tiles = arrange(&st, &ids(2), AREA, OPTS);
        assert_eq!(tiles[0].rect.w(), 960);
        assert_eq!(tiles[1].rect.loc.x, 960);
        st.main_factor = 0.75;
        let tiles = arrange(&st, &ids(2), AREA, OPTS);
        assert_eq!(tiles[0].rect.w(), 1440);
        st.resize_main(10.0); // clamps at max
        assert_eq!(st.main_factor, MAIN_FACTOR_MAX);
    }

    #[test]
    fn master_count_places_windows_in_master() {
        let mut st = LayoutState::new(LayoutKind::MasterStack {
            master: MasterPosition::Left,
        });
        st.master_count = 2;
        st.main_factor = 0.5;
        let tiles = arrange(&st, &ids(4), AREA, OPTS);
        assert_eq!(tiles[0].rect.w(), 960);
        assert_eq!(tiles[1].rect.w(), 960);
        assert_eq!(tiles[2].rect.loc.x, 960);
    }

    #[test]
    fn right_and_center_tile_are_mirrored() {
        let right = LayoutState::new(LayoutKind::MasterStack {
            master: MasterPosition::Right,
        });
        let tiles = arrange(&right, &ids(2), AREA, OPTS);
        assert_eq!(tiles[0].rect.right(), AREA.right());
        let center = LayoutState::new(LayoutKind::MasterStack {
            master: MasterPosition::Center,
        });
        let tiles = arrange(&center, &ids(3), AREA, OPTS);
        assert_eq!(tiles[0].rect.center(), AREA.center());
    }

    #[test]
    fn monocle_stacks_all_windows_on_full_area() {
        let st = LayoutState::new(LayoutKind::Monocle);
        let tiles = arrange(&st, &ids(4), AREA, OPTS);
        for t in &tiles {
            assert_eq!(t.rect, AREA);
            assert_eq!(t.stacked_with.len(), 3);
        }
    }

    #[test]
    fn deck_tabs_share_the_stack_region() {
        let st = LayoutState::new(LayoutKind::Deck { vertical: false });
        let tiles = arrange(&st, &ids(4), AREA, OPTS);
        assert_eq!(tiles[0].rect.w(), 1152); // 0.6 * 1920
        let r0 = tiles[1].rect;
        for t in &tiles[1..] {
            assert_eq!(t.rect, r0);
            assert_eq!(t.stacked_with.len(), 2);
        }
    }

    #[test]
    fn scroller_positions_focused_window_at_structs() {
        let mut st = LayoutState::new(LayoutKind::Scroller { vertical: false });
        st.scroller_proportion = 0.5;
        st.scroller_structs = 20;
        st.scroller_index = 1;
        let tiles = arrange(&st, &ids(4), AREA, OPTS);
        // width = (1920 - 40) * 0.5 = 940
        assert_eq!(tiles[1].rect.w(), 940);
        assert_eq!(tiles[1].rect.x(), 20);
        assert_eq!(
            tiles[0].rect.right(),
            20,
            "window 0 scrolled out to the left"
        );
        assert!(
            tiles[3].rect.right() > AREA.right(),
            "window 3 extends past the right edge"
        );
        st.step_scroller(4, 1);
        assert_eq!(st.scroller_index, 2);
        st.step_scroller(4, -10);
        assert_eq!(st.scroller_index, 0);
    }

    #[test]
    fn vertical_scroller_swaps_axis() {
        let mut st = LayoutState::new(LayoutKind::Scroller { vertical: true });
        st.scroller_proportion = 0.5;
        st.scroller_structs = 0;
        let tiles = arrange(&st, &ids(3), AREA, OPTS);
        for t in &tiles {
            assert_eq!(t.rect.w(), AREA.w());
            assert!(t.rect.h() < AREA.h());
        }
    }

    #[test]
    fn dwindle_is_the_dwm_spiral() {
        let mut st = LayoutState::new(LayoutKind::Dwindle);
        st.main_factor = 0.5;
        let tiles = arrange(&st, &ids(4), AREA, OPTS);
        assert_partition(&tiles, &ids(4), AREA);
        assert_eq!(tiles[0].rect, Rect::new(0, 0, 960, 1080));
        assert_eq!(tiles[1].rect, Rect::new(960, 0, 960, 540));
        assert_eq!(tiles[2].rect, Rect::new(960, 540, 480, 540));
        assert_eq!(tiles[3].rect, Rect::new(1440, 540, 480, 540));
    }

    #[test]
    fn fair_balances_group_counts() {
        let st = LayoutState::new(LayoutKind::Fair { vertical: false });
        let tiles = arrange(&st, &ids(5), AREA, OPTS);
        assert_partition(&tiles, &ids(5), AREA);
        // 3 columns with counts 2, 2, 1; first column has two stacked windows
        assert_eq!(tiles[0].rect.h(), 540);
        assert_eq!(tiles[1].rect.loc.y, 540);
        assert_eq!(tiles[4].rect.h(), 1080);
    }
}
