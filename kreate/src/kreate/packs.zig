//! A story's language packs made in memory from its files' bytes (spec §10.5): what `kreate
//! build` writes into the story's bundle, and what a dev build and the story tests make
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
const Bundle = compiler.bundle.Bundle;
const Builder = compiler.language_packs.Builder;
const File = link_module.File;
const Linking = link_module.Linking;
const Pack = pack_image.Pack;
const pack_image = compiler.pack_image;

const alignment: std.mem.Alignment = .fromByteUnits(compiler.memory_carver.alignment_max);

/// Something to say of a catalog or a language's data file, at its place.
pub const Remark = compiler.language_packs.Remark;

pub const Error = compiler.language_packs.Error || error{
    /// None of the languages the manifest translates the story to.
    LanguageUnknown,
};

/// Those of making a pack, and of loading what was made.
pub const LoadError = Error || pack_image.Fault;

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

    /// The pack of the language `code` as a bundle takes it, of the arena. What there is to say
    /// of the files it reads is added to `remarks`, once for each file.
    pub fn parts(packs: *Packs, code: []const u8) Error!pack_image.Parts {
        const languages = packs.story.linked.languages;
        const place = for (languages, 0..) |*language, index| {
            if (std.mem.eql(u8, language.text(), code)) break index;
        } else return error.LanguageUnknown;
        // The source's needs none.
        if (place == 0) return error.LanguageUnknown;
        return packs.builder.pack(@intCast(place));
    }

    /// The bytes of `parts(code)`, of the arena.
    pub fn pack_bytes(packs: *Packs, code: []const u8) Error![]u8 {
        const own = try packs.parts(code);
        const size: usize = @intCast(pack_image.image_bytes(&own));
        const bytes = try packs.builder.arena.alloc(u8, size);
        var writer: std.Io.Writer = .fixed(bytes);
        // The image is exactly `image_bytes` long.
        pack_image.write(&own, &writer) catch unreachable;
        assert(writer.end == bytes.len);
        return bytes;
    }

    /// The pack of the language `code`, made and loaded, of the arena: for `Story.set_language`.
    pub fn pack(packs: *Packs, code: []const u8) LoadError!*const Pack {
        const loaded = try packs.builder.arena.create(Pack);
        loaded.* = try packs.make_loaded(code);
        return loaded;
    }

    /// The story as `kreate.Bundle.load` gives it of a build's file, with a pack for each of
    /// its languages, of the arena: what a dev build gives the bindings (§11.3.3).
    pub fn bundle(packs: *Packs) LoadError!Bundle {
        const arena = packs.builder.arena;
        const linked = packs.story.linked;
        const languages = linked.languages[@min(1, linked.languages.len)..];
        const loaded = try arena.alloc(Pack, languages.len);
        for (loaded, languages) |*own, *language| own.* = try packs.make_loaded(language.text());
        return .{
            .linked = linked,
            .packs = loaded,
            .files = try compiler.bundle.tool_files(arena, packs.story.files),
        };
    }

    fn make_loaded(packs: *Packs, code: []const u8) LoadError!Pack {
        const bytes = try packs.pack_bytes(code);
        const linked = packs.story.linked;
        const size: usize = @intCast(try pack_image.load_memory_bytes(linked, bytes));
        const memory = try packs.builder.arena.alignedAlloc(u8, alignment, size);
        return pack_image.load(linked, bytes, memory);
    }
};
