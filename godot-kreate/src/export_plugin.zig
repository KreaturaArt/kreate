//! Puts the story into every exported game (spec §12.5.1), and the extension that reads it.
//!
//! The story's files are no resources of Godot's, so a preset leaves them out, but for the texts
//! it was told of. The extension's file is one, but a preset that exports selected scenes has only
//! what these name, and no scene names an extension.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const objects = @import("objects.zig");
const reports = @import("reports.zig");
const settings = @import("settings.zig");
const story_folder = @import("story_folder.zig");
const variants = @import("variants.zig");
const PlayingStory = @import("playing_story.zig").PlayingStory;

const EditorExportPlugin = godot.class.EditorExportPlugin;
const EditorExportPreset = godot.class.EditorExportPreset;
const FileAccess = godot.class.FileAccess;
const Object = godot.class.Object;
const PackedByteArray = godot.builtin.PackedByteArray;
const PackedStringArray = godot.builtin.PackedStringArray;
const Registry = godot.extension.Registry;
const String = godot.builtin.String;

const addon = "res://addons/kreate/";
const bin = addon ++ "bin/";
const extension_path = addon ++ "kreate.gdextension";
/// Which extensions a game loads.
const extension_list_path = "res://.godot/extension_list.cfg";
const Library = struct { system: [:0]const u8, processor: ?[:0]const u8, path: [:0]const u8 };
/// The library for each system, by its features in the preset, as `kreate.gdextension` has it.
const libraries = [_]Library{
    .{ .system = "linux", .processor = "x86_64", .path = bin ++ "libkreate.linux.x86_64.so" },
    .{ .system = "linux", .processor = "arm64", .path = bin ++ "libkreate.linux.arm64.so" },
    .{ .system = "windows", .processor = "x86_64", .path = bin ++ "kreate.windows.x86_64.dll" },
    .{ .system = "windows", .processor = "arm64", .path = bin ++ "kreate.windows.arm64.dll" },
    .{ .system = "macos", .processor = null, .path = bin ++ "libkreate.macos.dylib" },
};

pub const KreateExportPlugin = struct {
    base: *EditorExportPlugin,
    allocator: Allocator,

    pub fn register(registry: *Registry) void {
        _ = registry.createClass(KreateExportPlugin, registry.allocator, .{
            .name = "KreateExportPlugin",
            .level = .editor,
        });
    }

    // lint: allow recursion: it calls the allocator's.
    pub fn create(allocator: *Allocator) !*KreateExportPlugin {
        const plugin = try allocator.create(KreateExportPlugin);
        plugin.* = .{ .base = .init(), .allocator = allocator.* };
        plugin.base.setInstance(KreateExportPlugin, plugin);
        return plugin;
    }

    pub fn recreate(allocator: *Allocator, object: *Object) *KreateExportPlugin {
        const plugin = allocator.create(KreateExportPlugin) catch @panic("out of memory");
        plugin.* = .{ .base = @ptrCast(object), .allocator = allocator.* };
        plugin.base.setInstance(KreateExportPlugin, plugin);
        return plugin;
    }

    // lint: allow recursion: it calls the base's and the allocator's.
    pub fn destroy(plugin: *KreateExportPlugin, allocator: *Allocator) void {
        plugin.base.destroy();
        allocator.destroy(plugin);
    }

    pub fn _getName(_: *KreateExportPlugin) String {
        return .fromLatin1("kreate");
    }

    pub fn _exportBegin(
        plugin: *KreateExportPlugin,
        features: PackedStringArray,
        _: bool,
        _: String,
        _: u32,
    ) void {
        plugin.add_story();
        const preset = plugin.base.getExportPreset() orelse return;
        defer objects.let_go(preset);
        if (!has_extension(preset)) plugin.add_extension(&features);
    }

    /// Whether Godot itself exports the extension: its file, its library, and the list that names
    /// it.
    fn has_extension(preset: *EditorExportPreset) bool {
        switch (preset.getExportFilter()) {
            .export_all_resources, .exclude_selected_resources => return true,
            else => {},
        }
        var path: String = .fromLatin1(extension_path);
        defer path.deinit();
        if (preset.hasExportFile(path)) return true;
        var filter = preset.getIncludeFilter();
        defer filter.deinit();
        var ending: String = .fromLatin1(".gdextension");
        defer ending.deinit();
        return filter.contains(ending);
    }

    fn add_story(plugin: *KreateExportPlugin) void {
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const folder = settings.story_folder(&buffer);
        var arena: std.heap.ArenaAllocator = .init(plugin.allocator);
        defer arena.deinit();
        const files = story_folder.read(arena.allocator(), folder) catch |failure| {
            return reports.failed("the export has no story: {s}: {t}", .{ folder, failure });
        };
        assert(files.len > 0);
        plugin.check(folder, files);
        for (files) |file| {
            const path = std.fmt.allocPrint(arena.allocator(), "{s}/{s}", .{
                folder, file.path,
            }) catch @panic("out of memory");
            plugin.add_file(path, file.bytes);
        }
    }

    /// A game whose story has errors starts without it: who exports it hears of them.
    fn check(plugin: *KreateExportPlugin, folder: []const u8, files: []const kreate.File) void {
        var buffer: [reports.text_bytes_max]u8 = undefined;
        var errors: std.Io.Writer = .fixed(&buffer);
        const story = plugin.allocator.create(PlayingStory) catch @panic("out of memory");
        defer plugin.allocator.destroy(story);
        if (story.init(plugin.allocator, .{ .files = files }, .unbound, &errors)) {
            story.deinit();
        } else |failure| {
            if (failure == error.NotLinked) return reports.story_errors(folder, errors.buffered());
            reports.failed("the story in {s} can't be loaded: {t}", .{ folder, failure });
        }
    }

    fn add_file(plugin: *KreateExportPlugin, path: []const u8, bytes: []const u8) void {
        var place = variants.string_of(path);
        defer place.deinit();
        var content = variants.bytes_from(bytes);
        defer content.deinit();
        plugin.base.addFile(place, content, false);
    }

    fn add_extension(plugin: *KreateExportPlugin, features: *const PackedStringArray) void {
        var path: String = .fromLatin1(extension_path);
        defer path.deinit();
        var extension: PackedByteArray = FileAccess.getFileAsBytes(path);
        defer extension.deinit();
        plugin.add_file(extension_path, variants.slice_of(&extension));
        plugin.add_file(extension_list_path, extension_path ++ "\n");
        for (libraries) |library| {
            if (!has_feature(features, library.system)) continue;
            if (library.processor) |processor| {
                if (!has_feature(features, processor)) continue;
            }
            var library_path: String = .fromLatin1(library.path);
            defer library_path.deinit();
            var tags: PackedStringArray = .init();
            defer tags.deinit();
            var target: String = .init();
            defer target.deinit();
            plugin.base.addSharedObject(library_path, tags, target);
            return;
        }
        reports.failed("the export has no kreate library: there is none for its system", .{});
    }

    fn has_feature(features: *const PackedStringArray, name: [:0]const u8) bool {
        var feature: String = .fromLatin1(name);
        defer feature.deinit();
        return features.has(feature);
    }
};
