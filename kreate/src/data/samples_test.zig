//! Every `.ziggy` and `.ziggy-schema` file under the repository's samples/ and design/schemas/
//! reads with
//! kreate_data, as the ziggy kreate pins reads them (tree-sitter-kreate's check-data runs its
//! `ziggy check` on the same files). The test runs from the package folder.

const std = @import("std");
const assert = std.debug.assert;
const document = @import("document.zig");
const schema = @import("schema.zig");
const check = @import("check.zig").check;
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

test "every sample schema parses" {
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const buffers: schema.Buffers = .{
        .declarations = try arena.alloc(schema.Declaration, 1024),
        .members = try arena.alloc(schema.Member, 4096),
        .types = try arena.alloc(schema.Type, 8192),
        .default_nodes = try arena.alloc(document.Node, 1024),
    };
    var count: u32 = 0;
    for ([_][]const u8{ samples_path, "../design/schemas" }) |folder| {
        var directory = try std.Io.Dir.cwd().openDir(io, folder, .{ .iterate = true });
        defer directory.close(io);
        var walker = try directory.walk(arena);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            const extension = ".ziggy-schema";
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, extension)) continue;
            const source = try directory.readFileAlloc(
                io,
                entry.path,
                arena,
                .limited(limits.file_bytes_max),
            );
            const stem = entry.path[0 .. entry.path.len - extension.len];
            const document_path = try std.fmt.allocPrint(arena, "{s}.ziggy", .{stem});
            const stat = directory.statFile(io, document_path, .{});
            const has_document = if (stat) |_| true else |_| false;
            var diagnostic: Diagnostic = .{};
            _ = schema.parse(source, buffers, entry.path, has_document, &diagnostic) catch |err| {
                std.debug.print("{s}/{s}:{d}:{d}: {s} ({t})\n", .{
                    folder,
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
    }
    assert(count > 0);
}

test "every sample document checks against its schema" {
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const nodes = try arena.alloc(document.Node, limits.data_file_bytes_max / 2);
    const buffers: schema.Buffers = .{
        .declarations = try arena.alloc(schema.Declaration, 1024),
        .members = try arena.alloc(schema.Member, 4096),
        .types = try arena.alloc(schema.Type, 8192),
        .default_nodes = try arena.alloc(document.Node, 1024),
    };
    var directory = try std.Io.Dir.cwd().openDir(io, samples_path, .{ .iterate = true });
    defer directory.close(io);
    var walker = try directory.walk(arena);
    defer walker.deinit();
    var count: u32 = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".ziggy")) continue;
        const schema_path = try std.fmt.allocPrint(arena, "{s}-schema", .{entry.path});
        const limit: std.Io.Limit = .limited(limits.data_file_bytes_max);
        const schema_source = directory.readFileAlloc(io, schema_path, arena, limit) catch continue;
        const source = try directory.readFileAlloc(io, entry.path, arena, limit);
        var diagnostic: Diagnostic = .{};
        errdefer std.debug.print("{s}:{d}:{d}: {s}\n", .{
            diagnostic.path,
            diagnostic.line,
            diagnostic.column,
            diagnostic.message(),
        });
        const parsed_schema = try schema.parse(
            schema_source,
            buffers,
            schema_path,
            true,
            &diagnostic,
        );
        const parsed = try document.parse(source, nodes, entry.path, &diagnostic);
        try check(&parsed, &parsed_schema, entry.path, &diagnostic);
        count += 1;
    }
    assert(count > 0);
}
