//! M0.1: a node with one method and one signal.
const SpikeNode = @This();

const std = @import("std");
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const Registry = godot.extension.Registry;
const Node = godot.class.Node;
const Object = godot.class.Object;

base: *Node,

pub const Doubled = struct { result: i64 };

pub fn register(registry: *Registry) void {
    const class = registry.createClass(SpikeNode, registry.allocator, .auto);
    class.addMethod("double", .auto);
    class.addSignal(Doubled);
}

pub fn unregister(registry: *Registry) void {
    registry.removeClass(SpikeNode);
}

pub fn create(allocator: *Allocator) !*SpikeNode {
    const spike = try allocator.create(SpikeNode);
    spike.* = .{ .base = .init() };
    spike.base.setInstance(SpikeNode, spike);
    return spike;
}

pub fn recreate(allocator: *Allocator, object: *Object) *SpikeNode {
    const spike = allocator.create(SpikeNode) catch @panic("out of memory");
    spike.* = .{ .base = @ptrCast(object) };
    spike.base.setInstance(SpikeNode, spike);
    return spike;
}

pub fn destroy(spike: *SpikeNode, allocator: *Allocator) void {
    spike.base.destroy();
    allocator.destroy(spike);
}

/// Twice `value`, which the signal carries too.
pub fn double(spike: *SpikeNode, value: i64) i64 {
    const result = value *| 2;
    spike.base.emit(Doubled, .{ .result = result }) catch @panic("the signal is registered");
    return result;
}
