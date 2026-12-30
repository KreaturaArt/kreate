//! The files the editor has open, with their texts as it last sent them (spec §11.5.3), in
//! fixed memory with room for every one of them at its longest. The server takes whole texts
//! (full sync), so a file's text is always the last message's.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const compiler = @import("compiler");
const limits = @import("limits.zig");
const uri_module = @import("uri.zig");
const TextStore = @import("text_store.zig").TextStore;

const Carver = compiler.memory_carver.Carver;
const file_bytes_max = core.limits.file_bytes_max;
const documents_max = limits.documents_max;

pub const Language = enum {
    script,
    /// A Ziggy document: the story's data, or a tool file.
    document,
    schema,

    const by_id = std.StaticStringMap(Language).initComptime(.{
        .{ "kreate", .script },
        .{ "ziggy", .document },
        .{ "ziggy_schema", .schema },
        .{ "ziggy-schema", .schema },
    });
    const by_extension = std.StaticStringMap(Language).initComptime(.{
        .{ "kreate", .script },
        .{ "krt", .script },
        .{ "ziggy", .document },
        .{ "ziggy-schema", .schema },
    });

    /// The language of a file by what the editor calls it or, if it calls it something else,
    /// by its name; null for a file the server doesn't serve.
    pub fn of(language_id: []const u8, uri: []const u8) ?Language {
        if (by_id.get(language_id)) |language| return language;
        const dot = std.mem.lastIndexOfScalar(u8, uri, '.') orelse return null;
        return by_extension.get(uri[dot + 1 ..]);
    }
};

const Document = struct {
    is_open: bool = false,
    language: Language = .script,
    /// The editor's number for the text, which diagnostics are sent with.
    version: i32 = 0,
    /// The text is longer than a file may be, and isn't kept.
    is_too_long: bool = false,
};

pub const Documents = struct {
    documents: [documents_max]Document = @splat(.{}),
    uris: TextStore(documents_max),
    /// Where each file is on the disk (uri.zig); empty for one that isn't there.
    paths: TextStore(documents_max),
    texts: TextStore(documents_max),

    pub const Buffers = struct {
        uris: []u8,
        paths: []u8,
        texts: []u8,

        pub fn carve(carver: *Carver) Buffers {
            return .{
                .uris = carver.take(u8, documents_max * limits.uri_bytes_max),
                .paths = carver.take(u8, documents_max * limits.uri_bytes_max),
                .texts = carver.take(u8, documents_max * file_bytes_max),
            };
        }
    };

    pub const OpenError = error{ TooManyDocuments, UriTooLong };

    pub fn init(buffers: Buffers) Documents {
        assert(buffers.uris.len == documents_max * limits.uri_bytes_max);
        assert(buffers.texts.len == documents_max * file_bytes_max);
        assert(buffers.paths.len == documents_max * limits.uri_bytes_max);
        return .{
            .uris = .init(buffers.uris),
            .paths = .init(buffers.paths),
            .texts = .init(buffers.texts),
        };
    }

    /// The open file at `uri`.
    pub fn find(documents: *const Documents, uri: []const u8) ?u32 {
        for (documents.documents, 0..) |document, slot| {
            if (!document.is_open) continue;
            if (std.mem.eql(u8, documents.uris.get(@intCast(slot)), uri)) return @intCast(slot);
        }
        return null;
    }

    /// Opens the file at `uri`, which isn't open.
    pub fn open(
        documents: *Documents,
        uri: []const u8,
        language: Language,
        version: i32,
        text: []const u8,
    ) OpenError!u32 {
        assert(documents.find(uri) == null);
        if (uri.len > limits.uri_bytes_max) return error.UriTooLong;
        for (&documents.documents, 0..) |*document, index| {
            if (document.is_open) continue;
            const slot: u32 = @intCast(index);
            document.* = .{ .is_open = true, .language = language };
            // There is room for every URI at its longest.
            documents.uris.put(slot, uri) catch unreachable;
            var path_buffer: [limits.uri_bytes_max]u8 = undefined;
            const path = uri_module.path_of(uri, &path_buffer) orelse "";
            documents.paths.put(slot, path) catch unreachable;
            documents.change(slot, version, text);
            return slot;
        }
        return error.TooManyDocuments;
    }

    /// Makes `text` the text of an open file.
    pub fn change(documents: *Documents, slot: u32, version: i32, text: []const u8) void {
        const document = &documents.documents[slot];
        assert(document.is_open);
        document.version = version;
        document.is_too_long = text.len > file_bytes_max;
        // There is room for every text at its longest.
        documents.texts.put(slot, if (document.is_too_long) "" else text) catch unreachable;
    }

    pub fn close(documents: *Documents, slot: u32) void {
        assert(documents.documents[slot].is_open);
        documents.uris.remove(slot);
        documents.paths.remove(slot);
        documents.texts.remove(slot);
        documents.documents[slot] = .{};
    }

    /// The text of an open file; null when it is longer than a file may be. It holds until a
    /// file changes or closes.
    pub fn text_of(documents: *const Documents, slot: u32) ?[]const u8 {
        assert(documents.documents[slot].is_open);
        if (documents.documents[slot].is_too_long) return null;
        return documents.texts.get(slot);
    }

    /// The path of an open file, or null when it isn't on the disk's. It holds until a file
    /// opens or closes.
    pub fn path_of(documents: *const Documents, slot: u32) ?[]const u8 {
        assert(documents.documents[slot].is_open);
        const path = documents.paths.get(slot);
        return if (path.len > 0) path else null;
    }

    pub fn count(documents: *const Documents) u32 {
        var result: u32 = 0;
        for (documents.documents) |document| result += @intFromBool(document.is_open);
        return result;
    }
};

test "a file's language is what the editor says, or its name's" {
    const cases = [_]struct { []const u8, []const u8, ?Language }{
        .{ "kreate", "file:///a/story.krt", .script },
        .{ "ziggy_schema", "file:///a/cards", .schema },
        .{ "ziggy-schema", "file:///a/cards", .schema },
        .{ "plaintext", "file:///a/cards.ziggy", .document },
        .{ "", "file:///a/cards.ziggy-schema", .schema },
        .{ "", "file:///a/story.krt", .script },
        .{ "", "file:///a/story.kreate", .script },
        .{ "zig", "file:///a/main.zig", null },
        .{ "", "untitled:1", null },
        .{ "", "file:///a/cards.ziggy_schema", null },
    };
    for (cases) |case| {
        const language_id, const uri, const expected = case;
        try std.testing.expectEqual(expected, Language.of(language_id, uri));
    }
}
