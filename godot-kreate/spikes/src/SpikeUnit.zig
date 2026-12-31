//! M0.2: the resource that an imported .krt file becomes. It holds the file's bytes.
const SpikeUnit = @This();

const std = @import("std");
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const Registry = godot.extension.Registry;
const Object = godot.class.Object;
const PackedByteArray = godot.builtin.PackedByteArray;
const Resource = godot.class.Resource;

base: *Resource,
bytes: PackedByteArray,

pub fn register(registry: *Registry) void {
    // At the level of a scene, not of the editor: an exported game loads units too.
    const class = registry.createClass(SpikeUnit, registry.allocator, .auto);
    // The property's methods come with it: 'get_bytes' and 'set_bytes'.
    class.addProperty("bytes", .auto);
    class.addMethod("length", .auto);
}

pub fn unregister(registry: *Registry) void {
    registry.removeClass(SpikeUnit);
}

pub fn create(allocator: *Allocator) !*SpikeUnit {
    const unit = try allocator.create(SpikeUnit);
    unit.* = .{ .base = .init(), .bytes = .init() };
    unit.base.setInstance(SpikeUnit, unit);
    return unit;
}

pub fn recreate(allocator: *Allocator, object: *Object) *SpikeUnit {
    const unit = allocator.create(SpikeUnit) catch @panic("out of memory");
    unit.* = .{ .base = @ptrCast(object), .bytes = .init() };
    unit.base.setInstance(SpikeUnit, unit);
    return unit;
}

pub fn destroy(unit: *SpikeUnit, allocator: *Allocator) void {
    unit.bytes.deinit();
    unit.base.destroy();
    allocator.destroy(unit);
}

/// Gives up one's hold on `unit`, made with 'create'. Its Zig half goes only with 'destroy':
/// 'base.destroy' frees Godot's half alone.
pub fn release(unit: *SpikeUnit, allocator: *Allocator) void {
    if (unit.base.unreference()) unit.destroy(allocator);
}

pub fn getBytes(unit: *SpikeUnit) PackedByteArray {
    return .copy(unit.bytes);
}

pub fn setBytes(unit: *SpikeUnit, bytes: PackedByteArray) void {
    unit.bytes.deinit();
    unit.bytes = .copy(bytes);
}

pub fn length(unit: *SpikeUnit) i64 {
    return unit.bytes.size();
}
