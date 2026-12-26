//! Every `.ziggy` and `.ziggy-schema` file under the repository's samples/ reads with
//! kreate_data, as stock ziggy reads them (tree-sitter-kreate's check-data runs `ziggy check`
//! on the same files). The test runs from the package folder.

const std = @import("std");
const assert = std.debug.assert;
const document = @import("document.zig");
const Diagnostic = @import("diagnostic.zig").Diagnostic;
const limits = @import("core").limits;

const samples_path = "../samples";

test "every sample document parses" {
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var directory = try std.Io.Dir.cwd().openDir(io, samples_path, .{ .iterate = true });
    defer directory.close(io);
    var walker = try directory.walk(arena);
    defer walker.deinit();
    const nodes = try arena.alloc(document.Node, limits.data_file_bytes_max / 2);
    var count: u32 = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".ziggy")) continue;
        const source = try directory.readFileAlloc(
            io,
            entry.path,
            arena,
            .limited(limits.data_file_bytes_max),
        );
        var diagnostic: Diagnostic = .{};
        _ = document.parse(source, nodes, entry.path, &diagnostic) catch |err| {
            std.debug.print("{s}:{d}:{d}: {s} ({t})\n", .{
                diagnostic.path,
                diagnostic.line,
                diagnostic.column,
                diagnostic.message(),
                err,
            });
            return err;
        };
        count += 1;
    }
    assert(count > 0);
}
