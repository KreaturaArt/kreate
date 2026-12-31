//! All the memory the server takes, given at its start (spec §11.5.9): a share for each story
//! that may be open, and one that the messages and the open files take. Every size is one of
//! limits.zig, so what is given is enough, and nothing asks for more.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const limits = @import("limits.zig");
const Documents = @import("documents.zig").Documents;
const Scratch = @import("open_story.zig").Scratch;
const Inbox = @import("inbox.zig").Inbox;
const Checks = @import("ziggy_checks.zig").Checks;

const memory_carver = compiler.memory_carver;
const Carver = memory_carver.Carver;

pub const Block = []align(memory_carver.alignment_max) u8;

pub const Budget = struct {
    inbox: []u8,
    /// What reading a message and making its answer takes, used again for the next.
    request: []u8,
    /// To say that a message or an answer was too long, when `request` is full.
    refusal: []u8,
    documents: Documents.Buffers,
    /// For Ziggy's module, and what it finds in the open files.
    checks: Checks.Buffers,
    /// To read a file of a story, one after the other.
    scratch: Scratch,
    stories: [limits.stories_max]Block,

    const refusal_bytes = 4096;

    fn carve(carver: *Carver, stories: [limits.stories_max]Block) Budget {
        return .{
            .inbox = carver.take(u8, Inbox.buffer_bytes),
            .request = carver.take(u8, limits.request_bytes_max),
            .refusal = carver.take(u8, refusal_bytes),
            .documents = .carve(carver),
            .checks = .carve(carver),
            .scratch = .carve(carver),
            .stories = stories,
        };
    }

    /// The size of the share that isn't a story's.
    pub fn shared_bytes() u64 {
        var carver: Carver = .counting_only;
        _ = carve(&carver, @splat(&.{}));
        assert(carver.used > limits.request_bytes_max);
        return carver.used;
    }

    pub fn init(shared: Block, stories: [limits.stories_max]Block) Budget {
        assert(shared.len >= shared_bytes());
        for (stories) |story| assert(story.len > 0);
        var carver: Carver = .init(shared);
        return carve(&carver, stories);
    }
};

test "the shared memory is what the limits come to" {
    const bytes = Budget.shared_bytes();
    const mebibyte = 1024 * 1024;
    // 256 files of 1 MiB with their URIs and paths, 64 MiB for a request, 8 MiB for a message,
    // 68 MiB for Ziggy's module and what it finds,
    // and 480 MiB to read a script of 1 MiB, which has none as dense as the limits allow for.
    try std.testing.expectEqual(880, bytes / mebibyte);
}
