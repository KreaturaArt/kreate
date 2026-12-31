//! What the game does for the story (spec §12.4, §11.1.5): an extern function that a callable
//! works out, and an extern routine that the game hears as `host_call`.
//!
//! The story asks a function in the middle of its work, so its callable may read the story and
//! change nothing. A routine's `host_call` comes in the middle of a step, once the game has heard
//! the lines before it, so the next line reads what the game sets; that of a routine the story
//! waits for comes after the step, so its handler may resume at once.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const runtime = @import("runtime");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Array = godot.builtin.Array;
const Callable = godot.builtin.Callable;
const Heap = kreate.Heap;
const String = godot.builtin.String;
const Value = kreate.Value;
const Variant = godot.builtin.Variant;

pub const Bindings = struct {
    /// What works out each function of the story, by its record: null for one that isn't bound.
    functions: []?Callable = &.{},
    /// Whether the game does each routine of the story, by its record.
    routines: []bool = &.{},

    pub fn init(allocator: Allocator, linked: *const kreate.Linked) Allocator.Error!Bindings {
        const functions = try allocator.alloc(?Callable, linked.tables.functions.len);
        errdefer allocator.free(functions);
        @memset(functions, null);
        const routines = try allocator.alloc(bool, linked.tables.routines.len);
        @memset(routines, false);
        return .{ .functions = functions, .routines = routines };
    }

    // lint: allow recursion: it calls the callables'.
    pub fn deinit(bindings: *Bindings, allocator: Allocator) void {
        for (bindings.functions) |*function| {
            if (function.*) |*callable| callable.deinit();
        }
        allocator.free(bindings.functions);
        allocator.free(bindings.routines);
        bindings.* = .{};
    }
};

/// The director as the story's host. It binds nothing before its bindings have their memory.
pub fn host_of(director: *KreateDirector) kreate.Host {
    return .{
        .context = director,
        .binds_function = binds_function,
        .call_function = call_function,
        .binds_routine = binds_routine,
        .call_routine = call_routine,
    };
}

// The calls of a game.

/// Has `callable` work out the extern function at `path`, instead of its fallback.
pub fn bind_function(director: *KreateDirector, path: String, callable: Callable) bool {
    const story = director.story_for("bind_function") orelse return false;
    if (!callable.isValid()) {
        reports.failed("bind_function: the callable is of no method that exists", .{});
        return false;
    }
    const found = find(story, "bind_function", path) orelse return false;
    if (found != .function) {
        reports.failed("bind_function: a routine is bound with bind_routine", .{});
        return false;
    }
    if (story.run.stepping) return refuse_in_step("bind_function");
    const bound = &director.bindings.functions[found.function];
    if (bound.*) |*before| before.deinit();
    bound.* = .copy(callable);
    story.bind() catch unreachable;
    return true;
}

/// Has the uses of the extern routine at `path` come as `host_call`, instead of its rows.
pub fn bind_routine(director: *KreateDirector, path: String) bool {
    const story = director.story_for("bind_routine") orelse return false;
    const found = find(story, "bind_routine", path) orelse return false;
    if (found != .routine) {
        reports.failed("bind_routine: a function is bound with bind_function", .{});
        return false;
    }
    if (story.run.stepping) return refuse_in_step("bind_routine");
    director.bindings.routines[found.routine] = true;
    story.bind() catch unreachable;
    return true;
}

/// Gives the extern function or routine at `path` its fallback again.
pub fn unbind(director: *KreateDirector, path: String) bool {
    const story = director.story_for("unbind") orelse return false;
    const found = find(story, "unbind", path) orelse return false;
    if (story.run.stepping) return refuse_in_step("unbind");
    switch (found) {
        .function => |record| {
            const bound = &director.bindings.functions[record];
            if (bound.*) |*callable| callable.deinit();
            bound.* = null;
        },
        .routine => |record| director.bindings.routines[record] = false,
    }
    story.bind() catch unreachable;
    return true;
}

const Found = union(enum) { function: u32, routine: u32 };

/// The extern function or routine at `path`, by its record.
fn find(story: *const kreate.Story, call: []const u8, path: String) ?Found {
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    const tables = &story.linked.tables;
    if (name.len > 0) if (story.find_declaration(name)) |declaration| {
        for (tables.functions, 0..) |function, record| {
            if (function.declaration.to_int() != declaration) continue;
            if (function.flags.@"extern") return .{ .function = @intCast(record) };
        }
        for (tables.routines, 0..) |routine, record| {
            if (routine.declaration.to_int() != declaration) continue;
            if (routine.flags.@"extern") return .{ .routine = @intCast(record) };
        }
    };
    reports.failed("{s}: no extern function or routine is called '{s}'", .{ call, name });
    return null;
}

fn refuse_in_step(call: []const u8) bool {
    reports.failed("{s}: not from a handler of host_call, as a step of the story plays", .{call});
    return false;
}

// What the story asks.

fn director_of(context: ?*anyopaque) *KreateDirector {
    return @ptrCast(@alignCast(context.?));
}

fn binds_function(context: ?*anyopaque, function: u32) bool {
    const functions = director_of(context).bindings.functions;
    return function < functions.len and functions[function] != null;
}

fn binds_routine(context: ?*anyopaque, routine: u32) bool {
    const routines = director_of(context).bindings.routines;
    return routine < routines.len and routines[routine];
}

/// What the callable returns; null, and so the function's fallback, where it returns nothing or
/// its object is gone.
fn call_function(
    context: ?*anyopaque,
    function: u32,
    arguments: []const Value,
    heap: *Heap,
) runtime.evaluate.Error!?Value {
    const director = director_of(context);
    const story = &director.playing.?.story;
    const callable = &director.bindings.functions[function].?;
    const declaration = story.linked.tables.functions[function].declaration.to_int();
    if (!callable.isValid()) {
        reports.failed("the extern function '{s}' has its fallback: what it was bound to is " ++
            "gone", .{name_of(story, declaration)});
        return null;
    }
    var given = arguments_of(story, heap, arguments);
    defer given.deinit();
    assert(!director.asking);
    director.asking = true;
    defer director.asking = false;
    const answer = callable.callv(given);
    defer answer.deinit();
    if (answer.tag == .nil) return null;
    return variants.value_of(story, answer, heap) catch |failure| switch (failure) {
        error.HeapFull => error.HeapFull,
        error.TextTooLong => error.TextTooLong,
        else => {
            reports.failed("the extern function '{s}' was given no value of the story's", .{
                name_of(story, declaration),
            });
            return error.TypeMismatch;
        },
    };
}

fn call_routine(
    context: ?*anyopaque,
    story: *kreate.Story,
    routine: u32,
    arguments: []const Value,
    heap: *const Heap,
) void {
    const director = director_of(context);
    assert(story == &director.playing.?.story and story.run.stepping);
    // The step ends with it, and its signal comes then: `announce_waiting`.
    if (story.linked.tables.routines[routine].flags.wait) return;
    director.announce_said();
    announce_use(director, .{ .routine = routine, .arguments = arguments, .heap = heap }, false);
    director.send_waiting();
}

/// Tells of the use that the story waits for, until `resume`.
pub fn announce_waiting(director: *KreateDirector) void {
    announce_use(director, director.playing.?.story.waiting_use().?, true);
}

fn announce_use(director: *KreateDirector, use: kreate.run.Use, waits: bool) void {
    const story = &director.playing.?.story;
    director.announce(.{ .host_call = .{
        .routine = director.path_of(.{ .routine = use.routine }),
        .arguments = arguments_of(story, use.heap, use.arguments),
        .waits = waits,
    } });
}

fn arguments_of(story: *const kreate.Story, heap: *const Heap, arguments: []const Value) Array {
    var given: Array = .init();
    for (arguments) |argument| variants.append(&given, variants.variant_of(story, heap, argument));
    return given;
}

fn name_of(story: *const kreate.Story, declaration: u32) []const u8 {
    const tree = &story.linked.tree;
    return tree.strings.get(tree.declarations[declaration].name);
}
