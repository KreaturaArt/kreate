//! Methods, properties and signals of the plugin's classes, as Godot knows them. gdzig's own
//! registration gives an argument no name and no class, and takes no `Variant`, so the editor
//! could complete neither. Here each argument has its name, and a value of any type goes both
//! ways.
//!
//! A method is a function of the class's struct, under the same name. The engine calls it in one
//! of two ways: with an array of variants (`call`), or, from a typed script, with pointers to the
//! bare values (`ptr_call`). Arguments are borrowed for the call. What it returns is the
//! engine's: a text or an array is made for it, a reference is counted once more.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");

const ClassDb = godot.class.ClassDb;
const Object = godot.class.Object;
const PropertyInfo = ClassDb.PropertyInfo;
const Registry = godot.extension.Registry;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
const Variant = godot.builtin.Variant;

/// The arguments of a method and of a signal, at most.
const arguments_max = 8;

pub const Options = struct {
    /// The arguments' names, one each.
    names: []const [:0]const u8 = &.{},
    /// How many of the last arguments a call may leave out. Each is then its type's empty value:
    /// `{}`, `null`, `false`, 0 or `""`.
    optional: u32 = 0,
    /// The class of the array that it returns, if it returns one of objects.
    elements: [:0]const u8 = "",
};

/// Adds the function `name` of `T` to its class.
pub fn add_method(
    class: anytype,
    comptime T: type,
    comptime name: [:0]const u8,
    comptime options: Options,
) void {
    const Bound = Binding(T, name, options);
    const allocator = class.registry.arena.allocator();
    const method = allocator.create(Registry.Method(T)) catch @panic("out of memory");
    method.* = .{
        .name = name,
        .return_info = null,
        .arg_info = &.{},
        .register_fn = &Bound.register,
    };
    class.methods.append(allocator, method) catch @panic("out of memory");
}

/// Adds the property `name` of `T`, which only the plugin sets: its function `get_NAME` reads it.
/// `elements` names the class of an array's objects.
pub fn add_property(
    class: anytype,
    comptime T: type,
    comptime name: [:0]const u8,
    comptime elements: [:0]const u8,
) void {
    const getter = "get_" ++ name;
    const Bound = Binding(T, getter, .{ .elements = elements });
    const Property = struct {
        // lint: allow recursion: it calls the getter's.
        fn register() void {
            Bound.register();
            const none: StringName = .init();
            var words: Words = undefined;
            const info = words.info_of(Bound.Return, name, elements);
            defer words.free();
            ClassDb.registerProperty(&class_name_of(T), &info, &none, &name_of(getter));
        }
    };
    const allocator = class.registry.arena.allocator();
    const method = allocator.create(Registry.Method(T)) catch @panic("out of memory");
    method.* = .{
        .name = getter,
        .return_info = null,
        .arg_info = &.{},
        .register_fn = &Property.register,
    };
    class.methods.append(allocator, method) catch @panic("out of memory");
}

/// Adds the signal `name`, whose arguments are the fields of `Arguments`, to the class of `T`.
pub fn add_signal(
    class: anytype,
    comptime T: type,
    comptime name: [:0]const u8,
    comptime Arguments: type,
    comptime elements: [:0]const u8,
) void {
    const Signal = struct {
        fn register() void {
            const fields = @typeInfo(Arguments).@"struct";
            comptime assert(fields.field_names.len <= arguments_max);
            var words: [fields.field_names.len]Words = undefined;
            var infos: [fields.field_names.len]PropertyInfo = undefined;
            inline for (&words, &infos, fields.field_names, fields.field_types) |
                *held,
                *info,
                field,
                Type,
            | info.* = held.info_of(Type, field ++ "", elements);
            defer for (&words) |*held| held.free();
            ClassDb.registerSignal(&class_name_of(T), &name_of(name), &infos);
        }
    };
    const allocator = class.registry.arena.allocator();
    const method = allocator.create(Registry.Method(T)) catch @panic("out of memory");
    method.* = .{
        .name = name,
        .return_info = null,
        .arg_info = &.{},
        .register_fn = &Signal.register,
    };
    class.methods.append(allocator, method) catch @panic("out of memory");
}

/// The engine's name `text`, kept by gdzig from the first use on: ask on the main thread.
fn name_of(comptime text: [:0]const u8) StringName {
    return .fromComptimeLatin1(text);
}

fn class_name_of(comptime T: type) StringName {
    return godot.extension.className(T);
}

/// What a `PropertyInfo` points to, for as long as it is registered.
const Words = struct {
    name: StringName,
    class: StringName,
    hint: String,

    /// What a value of type `T` is to the engine, its words in `words`: `free` them after.
    fn info_of(
        words: *Words,
        comptime T: type,
        comptime name: [:0]const u8,
        comptime elements: [:0]const u8,
    ) PropertyInfo {
        const array = T == godot.builtin.Array and elements.len > 0;
        words.* = .{
            .name = name_of(name),
            .class = class_of(T),
            .hint = .fromLatin1(if (array) elements else ""),
        };
        return .{
            .type = if (T == Variant) .nil else .forType(T),
            .name = &words.name,
            .class_name = &words.class,
            .hint = if (array) .property_hint_array_type else .property_hint_none,
            .hint_string = &words.hint,
            .usage = .{
                .property_usage_storage = true,
                .property_usage_editor = true,
                .property_usage_nil_is_variant = T == Variant,
                .property_usage_class_is_enum = @typeInfo(T) == .@"enum",
            },
        };
    }

    /// The names are gdzig's, which keeps them; only the hint was made here.
    fn free(words: *Words) void {
        words.hint.deinit();
    }
};

/// The class of an object of type `T`, the name of an enum, or no name for any other value.
fn class_of(comptime T: type) StringName {
    const Child = switch (@typeInfo(T)) {
        .@"enum" => return .fromComptimeLatin1(T.godot_name),
        .pointer => |pointer| pointer.child,
        .optional => |optional| switch (@typeInfo(optional.child)) {
            .pointer => |pointer| pointer.child,
            else => return .init(),
        },
        else => return .init(),
    };
    return class_name_of(Child);
}

/// The function `name` of `T` as the engine calls it.
fn Binding(comptime T: type, comptime name: [:0]const u8, comptime options: Options) type {
    const function = @field(T, name);
    const signature = @typeInfo(@TypeOf(function)).@"fn";
    const count = signature.param_types.len - 1;
    assert(signature.param_types[0].? == *T);
    assert(options.names.len == count and options.optional <= count and count <= arguments_max);
    return struct {
        const Return = signature.return_type.?;

        fn Argument(comptime index: usize) type {
            return signature.param_types[index + 1].?;
        }

        fn register() void {
            var words: [count]Words = undefined;
            var infos: [count]PropertyInfo = undefined;
            const metadata: [count]ClassDb.MethodArgumentMetadata = @splat(.none);
            inline for (&words, &infos, 0..) |*held, *info, index| {
                info.* = held.info_of(Argument(index), options.names[index], "");
            }
            defer for (&words) |*held| held.free();
            var defaults: [options.optional]Variant = undefined;
            var pointers: [options.optional]*const Variant = undefined;
            inline for (&defaults, &pointers, 0..) |*default, *pointer, index| {
                default.* = empty_of(Argument(count - options.optional + index));
                pointer.* = default;
            }
            defer for (defaults) |default| default.deinit();
            var returned_words: Words = undefined;
            var returned: PropertyInfo = undefined;
            if (Return != void) returned = returned_words.info_of(Return, "", options.elements);
            defer if (Return != void) returned_words.free();
            var own_name = name_of(name);
            ClassDb.registerMethod(T, void, &class_name_of(T), .{
                .name = &own_name,
                .return_value_info = if (Return != void) &returned else null,
                .argument_info = &infos,
                .argument_metadata = &metadata,
                .default_arguments = &pointers,
            }, .{ .call = call, .ptr_call = ptr_call });
        }

        fn call(instance: ?*T, given: []const *const Variant) godot.CallError!Variant {
            var arguments: std.meta.ArgsTuple(@TypeOf(function)) = undefined;
            arguments[0] = instance orelse return error.InstanceIsNull;
            if (given.len < count - options.optional) return error.TooFewArguments;
            var read_count: usize = 0;
            defer inline for (0..count) |index| {
                if (index < read_count) free_argument(Argument(index), &arguments[index + 1]);
            };
            inline for (0..count) |index| {
                // The engine leaves it to us to add the arguments left out.
                const left_out = index >= given.len;
                const value = if (!left_out)
                    given[index].*
                else if (index < count - options.optional)
                    unreachable
                else
                    empty_of(Argument(index));
                defer if (left_out) value.deinit();
                arguments[index + 1] = value_of(Argument(index), value) orelse
                    return error.InvalidArgument;
                read_count += 1;
            }
            if (Return == void) {
                @call(.auto, function, arguments);
                return .nil;
            }
            var returned = @call(.auto, function, arguments);
            if (Return == Variant) return returned;
            const variant: Variant = .init(Return, returned);
            release(Return, &returned);
            return variant;
        }

        fn ptr_call(instance: ?*T, given: ?[*]const *const anyopaque, target: ?*anyopaque) void {
            var arguments: std.meta.ArgsTuple(@TypeOf(function)) = undefined;
            arguments[0] = instance.?;
            inline for (0..count) |index| {
                arguments[index + 1] = godot.ptrcall.readArg(Argument(index), given.?[index]);
            }
            if (Return == void) return @call(.auto, function, arguments);
            var returned = @call(.auto, function, arguments);
            const place = target orelse return release(Return, &returned);
            write_return(Return, place, returned);
        }
    };
}

/// The value that an argument of type `T` has when a call leaves it out.
fn empty_of(comptime T: type) Variant {
    if (T == Variant or @typeInfo(T) == .optional) return .nil;
    if (T == bool) return .init(bool, false);
    if (T == i64) return .init(i64, 0);
    if (T == f64) return .init(f64, 0);
    var value: T = .init();
    defer value.deinit();
    return .init(T, value);
}

fn value_of(comptime T: type, value: Variant) ?T {
    if (T == Variant) return value.clone();
    return value.as(T);
}

/// Gives up what `value_of` made of an argument. An object isn't held: the argument holds it.
fn free_argument(comptime T: type, value: *T) void {
    if (@typeInfo(T) == .@"struct" and @hasDecl(T, "deinit")) value.deinit();
}

/// Gives up a value that was made for a call.
// lint: allow recursion: it calls the object's.
fn release(comptime T: type, value: *T) void {
    if (comptime godot.class.isRefCountedPtr(T)) {
        const object = if (@typeInfo(T) == .optional) value.* orelse return else value.*;
        return object.release();
    }
    if (@typeInfo(T) == .@"struct" and @hasDecl(T, "deinit")) value.deinit();
}

/// Writes what a method returned where a typed script reads it: over an empty value of the type,
/// which the engine made there.
fn write_return(comptime T: type, target: *anyopaque, value: T) void {
    if (comptime godot.class.isRefCountedPtr(T)) {
        const object: ?*Object = if (@typeInfo(T) == .optional)
            (if (value) |held| .upcast(held) else null)
        else
            .upcast(value);
        godot.raw.refSetObject(@ptrCast(target), if (object) |held| @ptrCast(held) else null);
        var held = value;
        return release(T, &held);
    }
    if (@typeInfo(T) == .@"struct") release(T, @ptrCast(@alignCast(target)));
    godot.ptrcall.writeReturn(T, target, value);
}
