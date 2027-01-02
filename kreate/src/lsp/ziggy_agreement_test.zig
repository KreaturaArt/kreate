//! `kreate_data`'s check of a document against its schema beside Ziggy's: random documents of
//! nearly the shape that a random schema asks for, and the two agree on which fit it.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const kreate_data = @import("kreate_data");
const ziggy_files = @import("ziggy_files.zig");

const document_module = kreate_data.document;
const schema_module = kreate_data.schema;
const Writer = std.Io.Writer;

const text_bytes_max = 4096;
const containers_max = 5;
const members_max = 4;
const wraps_max = 2;
/// A value nested deeper is one without a value in it.
const depth_max = 6;
/// One in so many values is any value, whatever its type.
const wrong_one_in = 24;

const member_names = [members_max][]const u8{ "a", "b", "c", "d" };
const map_keys = [_][]const u8{ "\"a\": ", "\"b\": ", "\"\\u0061\": ", "\"c\\n\": ", "\"d\": " };
const primitives = [_][]const u8{ "int", "float", "bool", "bytes", "any" };

/// A value of each kind, and what may stand in an `any`.
const any_values = [_][]const u8{
    "1",                         "null",                              "\"s\"",
    "1.5",                       "true",                              ".a",
    ".b(1)",                     "{}",                                ".{}",
    "[]",                        "[.a(1), 2]",                        "[[1], .b(.{ .a = 1 })]",
    ".{ .a = 1, .b = [.a(2)] }", "[.{ .a = 1, .b = 2 }, .c, 3]",      ".{ .a = 1, .a = 2 }",
    ".a(.{ .b = .c(null) })",    "{ \"a\": .{ .a = 1 }, \"b\": .a }", "{ \"a\": 1, \"\\x61\": 2 }",
};

const Wrap = enum { list, map };

const Base = union(enum) { primitive: u32, container: u32 };

const Type = struct {
    is_optional: bool,
    wraps: [wraps_max]Wrap,
    wraps_count: u32,
    base: Base,
};

const Container = struct {
    is_union: bool,
    members: [members_max]?Type,
    members_count: u32,
};

const Value = struct { type: Type, unwrapped: u32, depth: u32 };

const Task = union(enum) { text: []const u8, value: Value };

const tasks_max = (depth_max + 1) * (3 * members_max + 2);

const Generator = struct {
    random: std.Random,
    containers: [containers_max]Container = undefined,
    containers_count: u32 = 0,
    tasks: core.BoundedStack(Task, tasks_max) = .{},

    fn one_in(generator: *Generator, count: u32) bool {
        assert(count > 0);
        return generator.random.uintLessThan(u32, count) == 0;
    }

    fn pick(generator: *Generator, texts: []const []const u8) []const u8 {
        assert(texts.len > 0);
        return texts[generator.random.uintLessThan(usize, texts.len)];
    }

    fn random_type(generator: *Generator) Type {
        assert(generator.containers_count > 0);
        const random = generator.random;
        return .{
            .is_optional = generator.one_in(3),
            .wraps = .{ random.enumValue(Wrap), random.enumValue(Wrap) },
            .wraps_count = random.uintAtMost(u32, wraps_max),
            .base = if (random.boolean())
                .{ .primitive = random.uintLessThan(u32, primitives.len) }
            else
                .{ .container = random.uintLessThan(u32, generator.containers_count) },
        };
    }

    fn write_schema(generator: *Generator, writer: *Writer) Writer.Error!void {
        const random = generator.random;
        generator.containers_count = random.intRangeAtMost(u32, 1, containers_max);
        try writer.writeAll("$ = T0\n");
        for (generator.containers[0..generator.containers_count], 0..) |*container, index| {
            container.is_union = index > 0 and random.boolean();
            container.members_count = random.intRangeAtMost(u32, 1, members_max);
            try writer.print("{s} T{d} {{", .{
                if (container.is_union) "union" else "struct",
                index,
            });
            const count = container.members_count;
            for (container.members[0..count], member_names[0..count]) |*member, name| {
                const is_bare = container.is_union and generator.one_in(3);
                member.* = if (is_bare) null else generator.random_type();
                try writer.print(" {s}", .{name});
                if (member.*) |of| try write_type(writer, of);
                try writer.writeAll(",");
            }
            try writer.writeAll(" }\n");
        }
    }

    /// A document for the type `T0`, a struct.
    fn write_document(generator: *Generator, writer: *Writer) Writer.Error!void {
        assert(generator.tasks.is_empty());
        assert(!generator.containers[0].is_union);
        generator.push(.{ .value = .{
            .type = .{
                .is_optional = false,
                .wraps = undefined,
                .wraps_count = 0,
                .base = .{ .container = 0 },
            },
            .unwrapped = 0,
            .depth = 0,
        } });
        defer generator.tasks = .{};
        // Each task writes something, and the writer has an end.
        while (generator.tasks.pop()) |task| switch (task) {
            .text => |text| try writer.writeAll(text),
            .value => |value| try generator.write_value(writer, value),
        };
    }

    fn push(generator: *Generator, task: Task) void {
        // A value takes the place of its own task, and `depth_max` bounds how many are open.
        generator.tasks.push(task) catch unreachable;
    }

    fn write_value(generator: *Generator, writer: *Writer, value: Value) Writer.Error!void {
        assert(value.unwrapped <= value.type.wraps_count);
        const is_open = value.depth < depth_max;
        if (!is_open or (value.depth > 0 and generator.one_in(wrong_one_in))) {
            return writer.writeAll(generator.pick(&any_values));
        }
        if (value.type.is_optional and value.unwrapped == 0 and generator.one_in(3)) {
            return writer.writeAll("null");
        }
        if (value.unwrapped < value.type.wraps_count) {
            return generator.write_wrap(writer, value);
        }
        switch (value.type.base) {
            .primitive => |index| try writer.writeAll(switch (index) {
                0 => generator.pick(&.{ "1", "-7", "0x1F" }),
                1 => generator.pick(&.{ "1", "2.5", "1e5" }),
                2 => generator.pick(&.{ "true", "false" }),
                3 => generator.pick(&.{ "\"\"", "\"x\\n\"", "\\\\l\n" }),
                4 => generator.pick(&any_values),
                else => unreachable,
            }),
            .container => |index| {
                const container = &generator.containers[index];
                if (container.is_union) {
                    return generator.write_case(writer, container, value.depth);
                }
                try generator.write_struct(writer, container, value.depth);
            },
        }
    }

    fn write_wrap(generator: *Generator, writer: *Writer, value: Value) Writer.Error!void {
        assert(value.unwrapped < value.type.wraps_count);
        const is_map = value.type.wraps[value.unwrapped] == .map;
        try writer.writeAll(if (is_map) "{" else "[");
        generator.push(.{ .text = if (is_map) "}" else "]" });
        for (0..generator.random.uintLessThan(u32, members_max)) |_| {
            generator.push(.{ .text = ", " });
            generator.push(.{ .value = .{
                .type = value.type,
                .unwrapped = value.unwrapped + 1,
                .depth = value.depth + 1,
            } });
            if (is_map) generator.push(.{ .text = generator.pick(&map_keys) });
        }
    }

    fn write_case(
        generator: *Generator,
        writer: *Writer,
        container: *const Container,
        depth: u32,
    ) Writer.Error!void {
        assert(container.is_union);
        const index = generator.random.uintLessThan(u32, container.members_count);
        try writer.print(".{s}", .{member_names[index]});
        const payload = container.members[index] orelse return;
        try writer.writeAll("(");
        generator.push(.{ .text = ")" });
        generator.push(.{ .value = .{ .type = payload, .unwrapped = 0, .depth = depth + 1 } });
    }

    fn write_struct(
        generator: *Generator,
        writer: *Writer,
        container: *const Container,
        depth: u32,
    ) Writer.Error!void {
        assert(!container.is_union);
        try writer.writeAll(".{");
        generator.push(.{ .text = "}" });
        for (container.members[0..container.members_count], 0..) |member, index| {
            const is_left_out = if (member.?.is_optional) generator.one_in(2) else false;
            if (is_left_out or generator.one_in(wrong_one_in)) continue;
            generator.push(.{ .text = ", " });
            generator.push(.{
                .value = .{ .type = member.?, .unwrapped = 0, .depth = depth + 1 },
            });
            generator.push(.{ .text = field_starts[index] });
        }
    }
};

const field_starts = [members_max][]const u8{ ".a = ", ".b = ", ".c = ", ".d = " };

fn write_type(writer: *Writer, of: Type) Writer.Error!void {
    assert(of.wraps_count <= wraps_max);
    try writer.writeAll(if (of.is_optional) ": ?" else ": ");
    for (of.wraps[0..of.wraps_count]) |wrap| {
        try writer.writeAll(if (wrap == .list) "[]" else "{:}");
    }
    switch (of.base) {
        .primitive => |index| try writer.writeAll(primitives[index]),
        .container => |index| try writer.print("T{d}", .{index}),
    }
}

/// What kreate finds wrong with the document, or null. A schema that it refuses is an error.
fn check_of_kreate(
    schema_text: []const u8,
    text: []const u8,
    diagnostic: *kreate_data.Diagnostic,
) error{SchemaInvalid}!?[]const u8 {
    assert(text.len <= text_bytes_max);
    var declarations: [containers_max]schema_module.Declaration = undefined;
    var members: [containers_max * members_max]schema_module.Member = undefined;
    var types: [256]schema_module.Type = undefined;
    const schema = schema_module.parse(schema_text, .{
        .declarations = &declarations,
        .members = &members,
        .types = &types,
    }, "a.ziggy-schema", true, diagnostic) catch |err| switch (err) {
        error.SchemaInvalid => |invalid| return invalid,
        error.SchemaBufferFull => unreachable,
    };
    var nodes: [text_bytes_max + 1]document_module.Node = undefined;
    const document = document_module.parse(text, &nodes, "a.ziggy", diagnostic) catch
        return diagnostic.message();
    kreate_data.check(&document, &schema, "a.ziggy", diagnostic) catch
        return diagnostic.message();
    return null;
}

var memory: [16 * 1024 * 1024]u8 = undefined;

test "kreate_data and Ziggy agree on which documents fit their schema" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    var generator: Generator = .{ .random = prng.random() };
    const rounds_max = 20_000;
    var fitting_count: u32 = 0;
    var wrong_count: u32 = 0;
    for (0..rounds_max) |_| {
        var schema_buffer: [text_bytes_max]u8 = undefined;
        var schema_writer: Writer = .fixed(&schema_buffer);
        try generator.write_schema(&schema_writer);
        const schema = schema_writer.buffered();
        var buffer: [text_bytes_max]u8 = undefined;
        var writer: Writer = .fixed(&buffer);
        // One that is too long is left out, and so is one for a type without an end.
        generator.write_document(&writer) catch continue;
        const text = writer.buffered();

        var diagnostic: kreate_data.Diagnostic = .{};
        const ours = check_of_kreate(schema, text, &diagnostic) catch continue;
        var fixed: std.heap.FixedBufferAllocator = .init(&memory);
        const theirs = try ziggy_files.check_document(fixed.allocator(), text, schema);
        if (ours == null) fitting_count += 1 else wrong_count += 1;
        if ((ours == null) == (theirs.len == 0)) continue;
        std.debug.print("{s}--\n{s}\n  kreate: {s}\n  Ziggy: {s}\n", .{
            schema,
            text,
            ours orelse "fits",
            if (theirs.len == 0) "fits" else theirs[0].message,
        });
        return error.TestChecksDisagree;
    }
    // Enough of them fit, and enough don't.
    try testing.expect(fitting_count > rounds_max / 10);
    try testing.expect(wrong_count > rounds_max / 10);
}
