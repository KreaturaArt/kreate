//! Every kreate sample in this folder, embedded, for the tools that check them
//! (tree-sitter-kreate's tests, its dvui editor). See README.md.

pub const Sample = struct {
    /// Relative to this folder.
    path: []const u8,
    text: []const u8,
};

pub const all = [_]Sample{
    sample("00_showcase.krt"),
    sample("01_last_ferry.krt"),
    sample("02_market_days/02_market_days.krt"),
    sample("03_lighthouse_night/03_lighthouse_night.krt"),
    sample("story/story.krt"),
    sample("story/harbour/harbour.krt"),
    sample("story/harbour/pip.krt"),
    sample("story/market/market.krt"),
    sample("story/fair/fair.krt"),
    sample("cabin/story.krt"),
    sample("cabin/table/table.krt"),
    sample("stair/story.krt"),
    sample("stair/shallows/shallows.krt"),
    sample("stair/depths/depths.krt"),
    sample("road/story.krt"),
    sample("road/trail/trail.krt"),
    sample("cardgame-workflow/story.krt"),
    sample("cardgame-workflow/host.krt"),
    sample("cardgame-workflow/map/map.krt"),
    sample("cardgame-workflow/table/table.krt"),
};

fn sample(comptime path: []const u8) Sample {
    return .{ .path = path, .text = @embedFile(path) };
}
