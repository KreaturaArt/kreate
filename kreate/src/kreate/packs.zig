//! A story's language packs made in memory from its files' bytes (spec §10.5): what `kreate
//! build` writes beside the linked story, and what a dev build and the story tests make
//! without a file. The same files give the same packs, byte for byte.
//!
//! This is for tools and dev builds, and allocates: `gpa` is for what a pack's making takes
//! and frees, and `arena` holds the rest until its owner frees it. A shipped game loads the
//! packs that a build wrote.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const link_module = @import("link.zig");

const Allocator = std.mem.Allocator;
const Builder = compiler.language_packs.Builder;
const File = link_module.File;
const Linking = link_module.Linking;
const pack_image = compiler.pack_image;

/// Something to say of a catalog or a language's data file, at its place.
pub const Remark = compiler.language_packs.Remark;

pub const Error = compiler.language_packs.Error || error{
    /// None of the languages the manifest translates the story to.
    LanguageUnknown,
};

pub const Packs = struct {
    story: compiler.language_packs.Story,
    remarks: std.ArrayList(Remark),
    builder: Builder,

    /// Makes ready for the packs of the story that `linking` linked, whose translations are
    /// among `files`, each at its path: a catalog at `l10n/CODE.po`, a language's data file at
    /// `l10n/CODE/PATH.ziggy`. A caller may give every file of the story's folder.
    /// `packs` stays where it is, and `linking` and `files` with it. `remarks` says what is
    /// wrong with a file, also when this fails.
    pub fn init(
        packs: *Packs,
        gpa: Allocator,
        arena: Allocator,
        files: []const File,
        linking: *const Linking,
    ) Error!void {
        assert(!linking.failed());
        packs.story = .{
            .files = linking.imported.listing.files,
            .linked = linking.linked.?,
            .lock = linking.imported.listing.lock,
            .entries = files,
        };
        packs.remarks = .empty;
        packs.builder = try .init(gpa, arena, &packs.story, &packs.remarks);
    }

    /// The pack of the language `code`, of the arena. What there is to say of the files it
    /// reads is added to `remarks`, once for each file.
    pub fn pack_bytes(packs: *Packs, code: []const u8) Error![]u8 {
        const languages = packs.story.linked.languages;
        const place = for (languages, 0..) |*language, index| {
            if (std.mem.eql(u8, language.text(), code)) break index;
        } else return error.LanguageUnknown;
        // The source's needs none.
        if (place == 0) return error.LanguageUnknown;
        const parts = try packs.builder.pack(@intCast(place));
        const size: usize = @intCast(pack_image.image_bytes(&parts));
        const bytes = try packs.builder.arena.alloc(u8, size);
        var writer: std.Io.Writer = .fixed(bytes);
        // The image is exactly `image_bytes` long.
        pack_image.write(&parts, &writer) catch unreachable;
        assert(writer.end == bytes.len);
        return bytes;
    }
};
