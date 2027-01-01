//! Which rows of a session are others than before the story changed, so that fizzy can show
//! where a change is. A row is known by what it says: one that only moved isn't new.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");

const Page = kreate.page.Page;
const Parts = kreate.page.Parts;
const Story = kreate.Story;
/// More options than a menu has.
const options_max: u32 = 64;
const hashes_max: u32 = kreate.page.rows_max + options_max;

pub const Marks = struct {
    /// The rows of the page and the menu are those of a session that was just played again.
    is_fresh: bool,
    /// The hashes of the rows there were before, in their order as numbers.
    before: [hashes_max]u64,
    before_count: u32,

    pub fn clear(marks: *Marks) void {
        marks.is_fresh = false;
        marks.before_count = 0;
    }

    /// Notes what there is, before the session is played again.
    pub fn remember(marks: *Marks, page: *const Page, story: *const Story) void {
        marks.clear();
        for (page.list()) |*row| {
            const parts = page.parts_of(row);
            marks.note(hash_of(@backingInt(row.kind), &parts));
        }
        for (story.offered()) |option| {
            const parts = parts_of_option(story, option);
            marks.note(hash_of_option(option.available, &parts));
        }
        std.mem.sort(u64, marks.before[0..marks.before_count], {}, std.sort.asc(u64));
    }

    fn note(marks: *Marks, hash: u64) void {
        if (marks.before_count == hashes_max) return;
        marks.before[marks.before_count] = hash;
        marks.before_count += 1;
    }

    fn is_new(marks: *const Marks, hash: u64) bool {
        if (!marks.is_fresh) return false;
        const before = marks.before[0..marks.before_count];
        return std.sort.binarySearch(u64, before, hash, order_of) == null;
    }

    pub fn is_new_row(marks: *const Marks, kind: kreate.page.Kind, parts: *const Parts) bool {
        return marks.is_new(hash_of(@backingInt(kind), parts));
    }

    pub fn is_new_option(marks: *const Marks, is_available: bool, parts: *const Parts) bool {
        return marks.is_new(hash_of_option(is_available, parts));
    }
};

fn order_of(hash: u64, other: u64) std.math.Order {
    return std.math.order(hash, other);
}

fn hash_of_option(is_available: bool, parts: *const Parts) u64 {
    // No kind of row's.
    return hash_of(if (is_available) 254 else 255, parts);
}

fn hash_of(kind: u8, parts: *const Parts) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    hasher.update(&.{kind});
    inline for (@typeInfo(Parts).@"struct".field_names) |name| {
        const part: []const u8 = @field(parts, name);
        const len: u64 = part.len;
        hasher.update(std.mem.asBytes(&len));
        hasher.update(part);
    }
    return hasher.final();
}

/// What an option of the menu that waits says, but for its tags.
pub fn parts_of_option(story: *const Story, option: kreate.run.Offered) Parts {
    const menu = &story.run.menu;
    const title = &menu.lines[option.title];
    return .{ .text = menu.text_of(title.text), .tone = title.tone };
}
