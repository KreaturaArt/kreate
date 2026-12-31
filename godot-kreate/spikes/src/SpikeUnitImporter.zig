//! M0.2, plan A: an EditorImportPlugin in Zig, whose virtual methods Godot calls.
const SpikeUnitImporter = @This();

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const Registry = godot.extension.Registry;
const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const EditorImportPlugin = godot.class.EditorImportPlugin;
const Engine = godot.class.Engine;
const Error = godot.global.Error;
const FileAccess = godot.class.FileAccess;
const Object = godot.class.Object;
const Os = godot.class.Os;
const PackedStringArray = godot.builtin.PackedStringArray;
const Resource = godot.class.Resource;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;

const SpikeUnit = @import("SpikeUnit.zig");

base: *EditorImportPlugin,
allocator: Allocator,

pub fn register(registry: *Registry) void {
    registry.addClass(SpikeUnitImporter, registry.allocator, .{ .level = .editor });
}

pub fn create(allocator: *Allocator) !*SpikeUnitImporter {
    const importer = try allocator.create(SpikeUnitImporter);
    importer.* = .{ .base = .init(), .allocator = allocator.* };
    importer.base.setInstance(SpikeUnitImporter, importer);
    try importer.warm_up();
    return importer;
}

/// Makes each call of '_import' once, here on the main thread. gdzig keeps the names of classes
/// and methods from their first use on, without a lock: when several threads made the first one at
/// once, some of them read an empty name.
fn warm_up(importer: *SpikeUnitImporter) !void {
    var bytes = FileAccess.getFileAsBytes(.fromLatin1("res://project.godot"));
    defer bytes.deinit();
    assert(FileAccess.getOpenError() == .ok);
    assert(Os.getThreadCallerId() == Os.getMainThreadId());

    const unit = try SpikeUnit.create(&importer.allocator);
    defer if (unit.base.unreference()) unit.base.destroy();
    unit.setBytes(bytes);
    var saver = saver_of();
    var extensions = saver.call(
        .fromComptimeLatin1("get_recognized_extensions"),
        .{@as(*Resource, .upcast(unit))},
    );
    extensions.deinit();
}

pub fn recreate(allocator: *Allocator, object: *Object) *SpikeUnitImporter {
    const importer = allocator.create(SpikeUnitImporter) catch @panic("out of memory");
    importer.* = .{ .base = @ptrCast(object), .allocator = allocator.* };
    importer.base.setInstance(SpikeUnitImporter, importer);
    return importer;
}

pub fn destroy(importer: *SpikeUnitImporter, allocator: *Allocator) void {
    importer.base.destroy();
    allocator.destroy(importer);
}

pub fn _getImporterName(_: *SpikeUnitImporter) String {
    return .fromLatin1("kreate.spike_unit");
}

pub fn _getVisibleName(_: *SpikeUnitImporter) String {
    return .fromLatin1("Kreate Unit (spike)");
}

pub fn _getRecognizedExtensions(_: *SpikeUnitImporter) PackedStringArray {
    var extensions: PackedStringArray = .init();
    for ([_][]const u8{ "krt", "kreate" }) |extension| {
        var text: String = .fromLatin1(extension);
        defer text.deinit();
        _ = extensions.append(text);
    }
    return extensions;
}

pub fn _getSaveExtension(_: *SpikeUnitImporter) String {
    return .fromLatin1("res");
}

pub fn _getResourceType(_: *SpikeUnitImporter) String {
    return .fromLatin1("SpikeUnit");
}

pub fn _getPresetCount(_: *SpikeUnitImporter) i32 {
    return 0;
}

pub fn _getPriority(_: *SpikeUnitImporter) f64 {
    return 1.0;
}

pub fn _getImportOrder(_: *SpikeUnitImporter) i32 {
    return 0;
}

/// No unit reads another file, so several are imported at once.
pub fn _canImportThreaded(_: *SpikeUnitImporter) bool {
    return true;
}

pub fn _getImportOptions(_: *SpikeUnitImporter, _: String, _: i32) Array {
    // Godot takes an untyped one. gdzig's 'setTyped' crashes for a type that is no class.
    return .init();
}

pub fn _getOptionVisibility(_: *SpikeUnitImporter, _: String, _: StringName, _: Dictionary) bool {
    return true;
}

pub fn _import(
    importer: *SpikeUnitImporter,
    source_file: String,
    save_path: String,
    _: Dictionary,
    _: Array,
    _: Array,
) Error {
    var bytes = FileAccess.getFileAsBytes(source_file);
    defer bytes.deinit();
    const open_error = FileAccess.getOpenError();
    if (open_error != .ok) return open_error;

    const unit = SpikeUnit.create(&importer.allocator) catch return .err_out_of_memory;
    defer if (unit.base.unreference()) unit.base.destroy();
    unit.setBytes(bytes);

    var target: String = .copy(save_path);
    defer target.deinit();
    target.appendNullTerminatedLatin1(".res");
    var buffer: [256]u8 = undefined;
    std.debug.print("import {s} on thread {d}\n", .{
        source_file.toUtf8Buf(&buffer),
        Os.getThreadCallerId(),
    });
    return save(.upcast(unit), target);
}

/// 'ResourceSaver.save', by its name: gdzig's own doesn't compile, for the default of its flags.
fn save(resource: *Resource, path: String) Error {
    var result = saver_of().call(save_name(), .{ resource, path });
    defer result.deinit();
    return @fromBackingInt(@intCast(result.as(i64).?));
}

fn saver_of() *Object {
    _ = save_name();
    return Engine.getSingleton(.fromComptimeLatin1("ResourceSaver")).?;
}

fn save_name() StringName {
    return .fromComptimeLatin1("save");
}
