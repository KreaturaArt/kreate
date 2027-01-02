//! Puts the story's bundle into every exported game (spec §12.5.1), and the extension that reads
//! it.
//!
//! The bundle is made from the story's files at each export, as `kreate build --strict` makes it.
//! The files themselves stay out, also the catalogs, which Godot takes for translations of its own,
//! and what a preset's filter names. The extension's file is a resource, but a preset that exports
//! selected scenes has only what these name, and no scene names an extension.
//!
//! A story that a strict build refuses stops the export. Godot has no call for that, so the plugin
//! does three things: its message makes the export's log say that it failed; a library that isn't
//! there fails the copying, which the export of a whole game does after its pack; and what was
//! exported is removed, as an export of a pack alone copies no library.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate_cli = @import("kreate_cli");
const objects = @import("objects.zig");
const reports = @import("reports.zig");
const settings = @import("settings.zig");
const story_folder = @import("story_folder.zig");
const variants = @import("variants.zig");

const DirAccess = godot.class.DirAccess;
const EditorExportPlatform = godot.class.EditorExportPlatform;
const EditorExportPlugin = godot.class.EditorExportPlugin;
const EditorExportPreset = godot.class.EditorExportPreset;
const FileAccess = godot.class.FileAccess;
const Object = godot.class.Object;
const PackedByteArray = godot.builtin.PackedByteArray;
const PackedStringArray = godot.builtin.PackedStringArray;
const ProjectSettings = godot.class.ProjectSettings;
const Registry = godot.extension.Registry;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;

const addon = "res://addons/kreate/";
const bin = addon ++ "bin/";
const extension_path = addon ++ "kreate.gdextension";
/// Which extensions a game loads.
const extension_list_path = "res://.godot/extension_list.cfg";
/// The library that is never there, and stops an export. Godot's log names it.
const missing_library_path = bin ++ "the_story_has_errors";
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
    /// The file that an export with a refused story writes, until it has ended.
    refused: ?String = null,
    /// Whether Godot has begun to write files into the export. Before that, what is at its path
    /// is an export from before.
    is_writing: bool = false,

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
        if (plugin.refused) |*path| path.deinit();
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
        path: String,
        _: u32,
    ) void {
        plugin.is_writing = false;
        if (!plugin.add_story()) plugin.refuse(path);
        const preset = plugin.base.getExportPreset() orelse return;
        defer objects.let_go(preset);
        if (!has_extension(preset)) plugin.add_extension(&features);
    }

    /// Leaves out the story's files: the bundle has what a game needs of them.
    pub fn _exportFile(
        plugin: *KreateExportPlugin,
        path: String,
        _: String,
        _: PackedStringArray,
    ) void {
        plugin.is_writing = true;
        var folder_buffer: [variants.text_bytes_max]u8 = undefined;
        const folder = settings.story_folder(&folder_buffer);
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const file = variants.bytes_of(path, &buffer) orelse return;
        if (!std.mem.startsWith(u8, file, folder)) return;
        const rest = file[folder.len..];
        if (rest.len < 2 or rest[0] != '/') return;
        if (story_folder.is_story_file(rest[1..])) plugin.base.skip();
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

    /// Whether the story is in the export, or the project has none.
    fn add_story(plugin: *KreateExportPlugin) bool {
        var folder_buffer: [variants.text_bytes_max]u8 = undefined;
        const folder = settings.story_folder(&folder_buffer);
        var name = variants.string_of(folder);
        defer name.deinit();
        var arena: std.heap.ArenaAllocator = .init(plugin.allocator);
        defer arena.deinit();
        var text: std.Io.Writer.Allocating = .init(arena.allocator());
        if (!DirAccess.dirExistsAbsolute(name)) {
            text.writer.print("no story in {s}: the project setting kreate/story names its " ++
                "folder", .{folder}) catch @panic("out of memory");
            plugin.tell(.export_message_warning, text.written());
            return true;
        }
        text.writer.print("the export fails, as no game can play the story in {s}:\n", .{
            folder,
        }) catch @panic("out of memory");
        const bundle = plugin.build(arena.allocator(), name, &text.writer) orelse {
            plugin.tell(.export_message_error, std.mem.trimEnd(u8, text.written(), "\n"));
            return false;
        };
        var path_buffer: [settings.bundle_path_bytes_max]u8 = undefined;
        plugin.add_file(settings.bundle_path(folder, &path_buffer), bundle);
        return true;
    }

    /// The bytes of the bundle of the story in `folder`, of `arena`, or null where `errors` has
    /// why a strict build refuses it.
    fn build(
        plugin: *KreateExportPlugin,
        arena: Allocator,
        folder: String,
        errors: *std.Io.Writer,
    ) ?[]const u8 {
        var whole = ProjectSettings.globalizePath(folder);
        defer whole.deinit();
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const path = variants.bytes_of(whole, &buffer) orelse {
            errors.writeAll("its folder's path is too long") catch {};
            return null;
        };
        var threaded: std.Io.Threaded = .init(plugin.allocator, .{});
        defer threaded.deinit();
        const context: kreate_cli.Context = .{
            .io = threaded.io(),
            .arena = arena,
            .gpa = plugin.allocator,
            .cwd = .cwd(),
            .out = errors,
            .err = errors,
        };
        return kreate_cli.story_bundle(&context, path, true);
    }

    /// Lets the export to `path` fail, where it can, and remembers what to remove.
    fn refuse(plugin: *KreateExportPlugin, path: String) void {
        if (plugin.refused) |*before| before.deinit();
        plugin.refused = .copy(path);
        plugin.add_library(missing_library_path);
    }

    pub fn _exportEnd(plugin: *KreateExportPlugin) void {
        var path = plugin.refused orelse return;
        defer path.deinit();
        plugin.refused = null;
        if (!plugin.is_writing) return;
        remove(path);
        const preset = plugin.base.getExportPreset() orelse return;
        defer objects.let_go(preset);
        // A computer's game has its pack beside it, unless it is told to hold it.
        const name: StringName = .fromComptimeLatin1("binary_format/embed_pck");
        const embeds = preset.get(name);
        defer embeds.deinit();
        if (embeds.as(bool) orelse true) return;
        var stem = path.getBasename();
        defer stem.deinit();
        var ending: String = .fromLatin1(".pck");
        defer ending.deinit();
        var pack = stem.add(ending);
        defer pack.deinit();
        remove(pack);
    }

    fn remove(path: String) void {
        if (!FileAccess.fileExists(path)) return;
        if (DirAccess.removeAbsolute(path) != .ok) {
            reports.failed("the export without its story can't be removed", .{});
        }
    }

    /// Says `text` in the export's log and in Godot's output.
    fn tell(
        plugin: *KreateExportPlugin,
        kind: EditorExportPlatform.ExportMessageType,
        text: []const u8,
    ) void {
        assert(text.len > 0);
        const platform = plugin.base.getExportPlatform().?;
        defer objects.let_go(platform);
        var category: String = .fromLatin1("kreate");
        defer category.deinit();
        // An error may quote a file that isn't UTF-8.
        var message = String.fromUtf8(text) catch
            String.fromLatin1("the story has errors: 'kreate build --strict' says which");
        defer message.deinit();
        platform.addMessage(kind, category, message);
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
            return plugin.add_library(library.path);
        }
        reports.failed("the export has no kreate library: there is none for its system", .{});
    }

    fn add_library(plugin: *KreateExportPlugin, path: [:0]const u8) void {
        var library_path: String = .fromLatin1(path);
        defer library_path.deinit();
        var tags: PackedStringArray = .init();
        defer tags.deinit();
        var target: String = .init();
        defer target.deinit();
        plugin.base.addSharedObject(library_path, tags, target);
    }

    fn has_feature(features: *const PackedStringArray, name: [:0]const u8) bool {
        var feature: String = .fromLatin1(name);
        defer feature.deinit();
        return features.has(feature);
    }
};
