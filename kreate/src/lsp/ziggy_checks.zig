//! What Ziggy's module (ziggy_files.zig) finds in the open Ziggy files (spec §11.5.6): each is
//! checked again when it or its schema changes, in the editor or on the disk, and the list of
//! what is wrong with it is kept beside it, for publishing.zig to join to kreate's own.
//!
//! What is to be checked is only marked while a message is taken, and checked after it, so
//! that each check has the whole memory for requests to tell of what it found.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp = @import("lsp");
const limits = @import("limits.zig");
const publishing = @import("publishing.zig");
const ranges = @import("ranges.zig");
const schema_files = @import("schema_files.zig");
const server_module = @import("server.zig");
const ziggy_files = @import("ziggy_files.zig");
const TextStore = @import("text_store.zig").TextStore;

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Carver = compiler.memory_carver.Carver;
const FixedBufferAllocator = std.heap.FixedBufferAllocator;
const Server = server_module.Server;
const documents_max = limits.documents_max;

pub const Error = server_module.Error;

pub const Checks = struct {
    /// What each use of Ziggy's module takes anew.
    memory: []u8,
    is_marked: [documents_max]bool = @splat(false),
    /// What was last found in each open file: the JSON of a list, or nothing for an empty one.
    lists: TextStore(documents_max),
    /// Whether the editor shows a list of an open file that no open story knows of.
    is_shown: [documents_max]bool = @splat(false),

    pub const Buffers = struct {
        memory: []u8,
        lists: []u8,

        pub fn carve(carver: *Carver) Buffers {
            return .{
                .memory = carver.take(u8, limits.ziggy_bytes_max),
                .lists = carver.take(u8, documents_max * limits.ziggy_list_bytes_max),
            };
        }
    };

    pub fn init(buffers: Buffers) Checks {
        assert(buffers.memory.len == limits.ziggy_bytes_max);
        return .{ .memory = buffers.memory, .lists = .init(buffers.lists) };
    }

    /// The memory for one use of the module, which ends the one before.
    pub fn arena(checks: *const Checks) FixedBufferAllocator {
        return .init(checks.memory);
    }
};

/// Has the open file in `slot` checked, whose text is new, and the documents whose schema it
/// may be.
pub fn mark(server: *Server, slot: u32) void {
    const language = server.documents.documents[slot].language;
    if (language == .script) return;
    server.checks.is_marked[slot] = true;
    if (language == .schema) mark_documents_of(server, slot);
}

fn mark_documents_of(server: *Server, schema: u32) void {
    const documents = &server.documents;
    assert(documents.documents[schema].language == .schema);
    const schema_path = documents.path_of(schema) orelse return;
    for (documents.documents, 0..) |document, position| {
        const slot: u32 = @intCast(position);
        if (!document.is_open or document.language != .document) continue;
        const path = documents.path_of(slot) orelse continue;
        if (schema_files.is_candidate(schema_path, path)) server.checks.is_marked[slot] = true;
    }
}

/// Has the open files of the open story at `index` checked, whose files changed on the disk.
pub fn mark_story(server: *Server, index: u32) void {
    for (server.documents.documents, 0..) |document, position| {
        const slot: u32 = @intCast(position);
        if (!document.is_open or document.language == .script) continue;
        if (server.stories.holds(index, &server.documents, slot)) {
            server.checks.is_marked[slot] = true;
        }
    }
}

/// Forgets the open file in `slot`, which is still there, and has the documents checked whose
/// schema it may have been.
pub fn closing(server: *Server, slot: u32) Error!void {
    const checks = &server.checks;
    const language = server.documents.documents[slot].language;
    if (language == .script) return;
    if (language == .schema) mark_documents_of(server, slot);
    checks.is_marked[slot] = false;
    if (checks.lists.get(slot).len > 0) {
        checks.lists.remove(slot);
        try server.publish(publishing.publish_again(server, slot));
    }
    assert(!checks.is_shown[slot]);
}

/// Checks the marked files, and tells the editor what is news. It takes the memory for
/// requests.
pub fn run(server: *Server) Error!void {
    if (server.phase != .running) return;
    for (&server.checks.is_marked, 0..) |*is_marked, position| {
        if (!is_marked.*) continue;
        is_marked.* = false;
        server.request.reset();
        const slot: u32 = @intCast(position);
        check(server, slot) catch |failure| switch (failure) {
            error.WriteFailed => |write_failed| return write_failed,
            error.OutOfMemory => {
                const uri = server.documents.uris.get(slot);
                try server.say("'{s}' is too large to be checked with Ziggy's module", .{uri});
                if (server.checks.lists.get(slot).len == 0) continue;
                // It holds for a text from before.
                server.checks.lists.remove(slot);
                server.request.reset();
                try server.publish(publishing.publish_again(server, slot));
            },
        };
    }
}

fn check(server: *Server, slot: u32) (Error || Allocator.Error)!void {
    const lists = &server.checks.lists;
    const documents = &server.documents;
    // One that is too long has kreate's own error for that.
    const text = documents.text_of(slot) orelse return lists.remove(slot);
    var fixed = server.checks.arena();
    const memory = fixed.allocator();
    const findings = switch (documents.documents[slot].language) {
        .script => unreachable,
        .schema => try ziggy_files.check_schema(memory, text),
        .document => findings: {
            const schema = try schema_files.find(server, slot, memory);
            const schema_text = if (schema) |found| found.text else null;
            break :findings try ziggy_files.check_document(memory, text, schema_text);
        },
    };
    const json = try json_of(server, text, findings);
    if (std.mem.eql(u8, json, lists.get(slot))) return;
    // Every file has room for a list at its longest.
    lists.put(slot, json) catch unreachable;
    try server.publish(publishing.publish_again(server, slot));
}

/// The JSON of as many of `findings` as there is room for, or nothing for none.
fn json_of(
    server: *Server,
    text: []const u8,
    findings: []const ziggy_files.Finding,
) Allocator.Error![]const u8 {
    const arena = server.request.allocator();
    // Each is longer than this in JSON.
    const list_bytes_min = 100;
    const count_max = limits.ziggy_list_bytes_max / list_bytes_min;
    const list = try arena.alloc(types.Diagnostic, @min(findings.len, count_max));
    for (list, findings[0..list.len]) |*diagnostic, finding| {
        diagnostic.* = .{
            .range = ranges.range_of(text, finding.span, server.encoding),
            .severity = if (finding.is_error) .Error else .Information,
            .source = "ziggy",
            .message = .{ .string = finding.message },
        };
    }
    var count = list.len;
    // Each turn but the last halves it.
    for (0..@bitSizeOf(usize) + 1) |_| {
        if (count == 0) return "";
        const options = server_module.stringify_options;
        const json = try std.json.Stringify.valueAlloc(arena, list[0..count], options);
        assert(json.len >= count * list_bytes_min);
        if (json.len <= limits.ziggy_list_bytes_max) return json;
        count /= 2;
    }
    unreachable;
}

/// What was last found in the open file in `slot`, but for the errors on a line where one of
/// `own` starts: they are most likely the same.
pub fn list_beside(
    server: *Server,
    slot: u32,
    own: []const types.Diagnostic,
) Allocator.Error![]const types.Diagnostic {
    const json = server.checks.lists.get(slot);
    if (json.len == 0) return &.{};
    const arena = server.request.allocator();
    const List = []types.Diagnostic;
    const list = std.json.parseFromSliceLeaky(List, arena, json, .{}) catch |failure| {
        switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            // `json_of` wrote it.
            else => unreachable,
        }
    };
    var count: u32 = 0;
    for (list) |diagnostic| {
        if (is_error(&diagnostic) and has_error_at(own, diagnostic.range.start.line)) continue;
        list[count] = diagnostic;
        count += 1;
    }
    return list[0..count];
}

fn is_error(diagnostic: *const types.Diagnostic) bool {
    return (diagnostic.severity orelse .Error) == .Error;
}

fn has_error_at(list: []const types.Diagnostic, line: u32) bool {
    for (list) |diagnostic| {
        const range = diagnostic.range;
        // One of the file as a whole stands at its start (reports.zig).
        const is_of_file = std.meta.eql(range.start, range.end);
        if (!is_of_file and range.start.line == line and is_error(&diagnostic)) return true;
    }
    return false;
}
