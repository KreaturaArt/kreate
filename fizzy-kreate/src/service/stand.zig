//! Where fizzy's thread meets the player (player.zig), the tester (tester.zig), the census
//! (census.zig) and the guide (guide.zig): fizzy leaves orders, which are done one after the
//! other, and finds the scene, the tests, the numbers and the lesson as they are once they are
//! done. Neither waits for the other.

const std = @import("std");
const assert = std.debug.assert;
const boundary = @import("../boundary.zig");
const Tray = @import("tray.zig").Tray;

const Play = boundary.Play;
const Scene = boundary.Scene;

/// A writer's hand is slower than the clerk, but for a link that takes its time.
const orders_max: u32 = 16;

const Sent = struct {
    play: Play,
    words: [boundary.opening_bytes_max]u8,

    fn set(sent: *Sent, play: *const Play) void {
        const words = play.words.slice();
        assert(words.len <= sent.words.len);
        @memcpy(sent.words[0..words.len], words);
        sent.play = play.*;
        sent.play.words = .of(sent.words[0..words.len]);
    }
};

/// It must stay where it is.
pub const Stand = struct {
    io: std.Io,
    lock: std.Io.Mutex,
    /// The clerk's bell, which is the desk's.
    left: *std.Io.Event,
    /// A ring of those that weren't taken, from `first` on.
    orders: [orders_max]Sent,
    first: u32,
    count: u32,
    /// The one that the clerk is at.
    taken: Sent,
    scene: Tray(Scene, boundary.scene_bytes_max),
    tests: Tray(boundary.Tests, boundary.rows_bytes_max),
    numbers: Tray(boundary.Numbers, boundary.numbers_bytes_max),
    lesson: Tray(boundary.Lesson, boundary.lesson_bytes_max),

    /// The memory isn't filled.
    pub fn init(stand: *Stand, io: std.Io, left: *std.Io.Event) void {
        stand.io = io;
        stand.lock = .init;
        stand.left = left;
        stand.first = 0;
        stand.count = 0;
        stand.scene.init();
        stand.tests.init();
        stand.numbers.init();
        stand.lesson.init();
    }

    // What fizzy's thread does.

    /// Leaves an order. One too many is lost, and so is one whose words are too long.
    pub fn send(stand: *Stand, play: *const Play) void {
        if (play.words.len > play.order.words_max()) return;
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        if (stand.count == orders_max) return;
        stand.orders[(stand.first + stand.count) % orders_max].set(play);
        stand.count += 1;
        stand.left.set(stand.io);
    }

    /// The scene, if it is another one than the last.
    pub fn receive(stand: *Stand) ?Scene {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.scene.take();
    }

    /// The story's tests, if they aren't those of the last time.
    pub fn receive_tests(stand: *Stand) ?boundary.Tests {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.tests.take();
    }

    /// The story's numbers, if they were counted since the last time.
    pub fn receive_numbers(stand: *Stand) ?boundary.Numbers {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.numbers.take();
    }

    /// The tour's lesson, if it isn't as it was the last time.
    pub fn receive_lesson(stand: *Stand) ?boundary.Lesson {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.lesson.take();
    }

    // What the clerk does.

    /// The next order, which holds until the one after it.
    pub fn take(stand: *Stand) ?*const Play {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        if (stand.count == 0) return null;
        stand.taken.set(&stand.orders[stand.first].play);
        stand.first = (stand.first + 1) % orders_max;
        stand.count -= 1;
        return &stand.taken.play;
    }

    /// The memory for the next scene.
    pub fn start(stand: *Stand) []align(8) u8 {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.scene.start();
    }

    pub fn finish(stand: *Stand, scene: *const Scene) void {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        stand.scene.finish(scene.*);
    }

    pub fn start_tests(stand: *Stand) []align(8) u8 {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.tests.start();
    }

    pub fn finish_tests(stand: *Stand, tests: *const boundary.Tests) void {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        stand.tests.finish(tests.*);
    }

    pub fn start_numbers(stand: *Stand) []align(8) u8 {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.numbers.start();
    }

    pub fn finish_numbers(stand: *Stand, numbers: *const boundary.Numbers) void {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        stand.numbers.finish(numbers.*);
    }

    pub fn start_lesson(stand: *Stand) []align(8) u8 {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        return stand.lesson.start();
    }

    pub fn finish_lesson(stand: *Stand, lesson: *const boundary.Lesson) void {
        stand.lock.lockUncancelable(stand.io);
        defer stand.lock.unlock(stand.io);
        stand.lesson.finish(lesson.*);
    }
};

const testing = std.testing;

test "orders come in their order, and one too many is lost" {
    const memory = try testing.allocator.create(Stand);
    defer testing.allocator.destroy(memory);
    var left: std.Io.Event = .unset;
    memory.init(testing.io, &left);
    try testing.expectEqual(null, memory.take());
    for (0..3) |_| {
        for (0..orders_max + 1) |number| {
            var words: [8]u8 = undefined;
            const text = std.fmt.bufPrint(&words, "set {d}", .{number}) catch unreachable;
            memory.send(&.{ .order = .command, .number = @intCast(number), .words = .of(text) });
            words = @splat('x');
        }
        for (0..orders_max) |number| {
            const play = memory.take().?;
            try testing.expectEqual(number, play.number);
            try testing.expect(std.mem.startsWith(u8, play.words.slice(), "set "));
        }
        try testing.expectEqual(null, memory.take());
    }
}
