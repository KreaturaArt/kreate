//! What the tests over whole files share: the sample files (`../samples/`), read once, and
//! the mutation the fuzz targets make of a valid input.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;

/// The most mutations, and so the most bytes a mutated input grows by.
pub const mutations_max = 8;

/// Flips, inserts or deletes from 1 to `mutations_max` bytes of `buffer[0..length]`, which
/// has room for that many more, and gives the new length.
pub fn mutate(smith: *testing.Smith, buffer: []u8, length_start: usize) usize {
    assert(length_start + mutations_max <= buffer.len);
    var length = length_start;
    const mutations = smith.valueRangeAtMost(u8, 1, mutations_max);
    for (0..mutations) |_| {
        const position = smith.index(length + 1);
        const byte = smith.value(u8);
        switch (smith.valueRangeAtMost(u8, 0, 2)) {
            0 => if (position < length) {
                buffer[position] = byte;
            },
            1 => {
                const tail = buffer[position..length];
                std.mem.copyBackwards(u8, buffer[position + 1 .. length + 1], tail);
                buffer[position] = byte;
                length += 1;
            },
            else => if (position < length) {
                const tail = buffer[position + 1 .. length];
                std.mem.copyForwards(u8, buffer[position .. length - 1], tail);
                length -= 1;
            },
        }
    }
    assert(length <= length_start + mutations_max);
    return length;
}

/// One sample: its path under `../samples/`, with `/` between folders, and its bytes.
pub const Sample = struct {
    path: []const u8,
    text: []const u8,
};

const samples_max = 64;
var samples_text: [256 * 1024]u8 = undefined;
var samples_paths: [samples_max * 256]u8 = undefined;
var samples: [samples_max]Sample = undefined;
var samples_count: u32 = 0;

/// Every `.krt` file under `../samples/`, read on the first call, in the order of their paths.
pub fn load_samples() ![]const Sample {
    if (samples_count > 0) return samples[0..samples_count];
    const io = testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "../samples", .{ .iterate = true });
    defer directory.close(io);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var walker = try directory.walk(arena_state.allocator());
    defer walker.deinit();
    var text_used: usize = 0;
    var paths_used: usize = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".krt")) continue;
        assert(samples_count < samples_max);
        assert(paths_used + entry.path.len <= samples_paths.len);
        const text = try directory.readFile(io, entry.path, samples_text[text_used..]);
        text_used += text.len;
        const path = samples_paths[paths_used..][0..entry.path.len];
        @memcpy(path, entry.path);
        // The walker joins with the platform's separator; a story path uses `/`.
        std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
        paths_used += path.len;
        samples[samples_count] = .{ .path = path, .text = text };
        samples_count += 1;
    }
    assert(samples_count >= 20);
    std.mem.sortUnstable(Sample, samples[0..samples_count], {}, path_less);
    return samples[0..samples_count];
}

fn path_less(_: void, a: Sample, b: Sample) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}
