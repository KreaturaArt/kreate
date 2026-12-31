//! What the story has said and the game hasn't heard yet: the director's signals, in the order in
//! which the story said them. The outermost call sends them (SPIKES.md, M0.5).

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const kreate = @import("kreate");
const KreateLine = @import("kreate_line.zig").KreateLine;

const Array = godot.builtin.Array;
const String = godot.builtin.String;

/// The signals that wait, at most: two steps' lines, so that a step's fit beside what the
/// handlers of its first ones add.
pub const announcements_max = 2 * kreate.output.step_lines_max;

/// A signal and what it hands over, each held by it.
pub const Announcement = union(enum) {
    run_started: String,
    line: *KreateLine,
    bark: *KreateLine,
    options: Array,
    run_finished: String,

    // lint: allow recursion: it calls the text's and the array's.
    pub fn deinit(announcement: *Announcement) void {
        switch (announcement.*) {
            .line, .bark => |line| line.release(),
            .run_started, .run_finished => |*area| area.deinit(),
            .options => |*options| options.deinit(),
        }
        announcement.* = undefined;
    }
};

pub const Announcements = struct {
    waiting: [announcements_max]Announcement = undefined,
    first: u32 = 0,
    count: u32 = 0,

    /// Adds `announcement`, or gives it up and says false when too many wait.
    pub fn add(queue: *Announcements, announcement: Announcement) bool {
        assert(queue.count <= announcements_max);
        if (queue.count == announcements_max) {
            var dropped = announcement;
            dropped.deinit();
            return false;
        }
        queue.waiting[(queue.first + queue.count) % announcements_max] = announcement;
        queue.count += 1;
        return true;
    }

    /// The next one, which is the caller's from then on.
    pub fn take(queue: *Announcements) ?Announcement {
        if (queue.count == 0) return null;
        const next = queue.waiting[queue.first];
        queue.first = (queue.first + 1) % announcements_max;
        queue.count -= 1;
        return next;
    }

    pub fn clear(queue: *Announcements) void {
        for (0..announcements_max) |_| {
            var next = queue.take() orelse break;
            next.deinit();
        }
        assert(queue.count == 0);
    }
};
