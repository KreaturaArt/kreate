//! kreate's package: the modules `compiler`, `runtime` and `kreate_data`, which share `core`,
//! and the `kreate` command. `zig build ci` runs everything a change must pass.

const std = @import("std");
const builtin = @import("builtin");
const zon = @import("build.zig.zon");

// build.zig.zon's minimum_zig_version is the oldest Zig this package builds with. Zig 0.x breaks
// its API between minor releases, so any 0.17.x from the minimum on builds, and nothing else.
comptime {
    const required = std.SemanticVersion.parse(zon.minimum_zig_version) catch
        @compileError("Invalid minimum_zig_version in build.zig.zon");
    const current = builtin.zig_version;
    if (current.major != required.major or current.minor != required.minor or
        current.order(required) == .lt)
    {
        @compileError(std.fmt.comptimePrint(
            "kreate requires Zig {d}.{d}.x from {s} on, but you are using {s}",
            .{
                required.major,
                required.minor,
                zon.minimum_zig_version,
                builtin.zig_version_string,
            },
        ));
    }
}

/// A module of the package, by its import name and its root file.
const Part = struct {
    name: []const u8,
    root: []const u8,
    /// The other parts it imports, by name.
    imports: []const []const u8,
};

/// In dependency order: each part imports only parts listed before it.
const parts = [_]Part{
    .{ .name = "core", .root = "src/core/root.zig", .imports = &.{} },
    .{ .name = "kreate_data", .root = "src/data/root.zig", .imports = &.{"core"} },
    .{
        .name = "compiler",
        .root = "src/compiler/root.zig",
        .imports = &.{ "core", "kreate_data" },
    },
    .{ .name = "runtime", .root = "src/runtime/root.zig", .imports = &.{"core"} },
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_filters = b.option(
        []const []const u8,
        "test-filter",
        "Only run tests whose names contain this text (repeatable)",
    ) orelse &.{};

    var modules: [parts.len]*std.Build.Module = undefined;
    const test_step = b.step("test", "Run every module's tests");
    for (parts, 0..) |part, index| {
        // `core` is internal: the other parts import it, packages that depend on kreate don't.
        const module = if (std.mem.eql(u8, part.name, "core"))
            b.createModule(.{ .root_source_file = b.path(part.root), .target = target })
        else
            b.addModule(part.name, .{ .root_source_file = b.path(part.root), .target = target });
        for (part.imports) |name| module.addImport(name, modules[part_index(name)]);
        modules[index] = module;
        test_step.dependOn(add_test(b, part, modules[0..index], target, optimize, test_filters));
    }

    const exe = b.addExecutable(.{
        .name = "kreate",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "compiler", .module = modules[part_index("compiler")] },
                .{ .name = "runtime", .module = modules[part_index("runtime")] },
            },
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the kreate command").dependOn(&run.step);

    const lint = b.addRunArtifact(b.addExecutable(.{
        .name = "lint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/lint.zig"),
            .target = b.graph.host,
        }),
    }));
    lint.setCwd(b.path("."));
    lint.has_side_effects = true;
    lint.addArgs(&.{ "src", "tools", "build.zig" });
    b.step("lint", "Check TigerStyle rules").dependOn(&lint.step);

    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src"), b.path("tools") },
        .check = true,
    });
    b.step("fmt", "Check that the Zig sources are formatted").dependOn(&fmt.step);

    const ci = b.step("ci", "Run formatting, lint, the build and every test");
    ci.dependOn(&fmt.step);
    ci.dependOn(&lint.step);
    ci.dependOn(b.getInstallStep());
    ci.dependOn(test_step);
}

fn part_index(name: []const u8) usize {
    for (parts, 0..) |part, index| {
        if (std.mem.eql(u8, part.name, name)) return index;
    }
    std.debug.panic("no part named {s}", .{name});
}

/// The tests of one part, with the parts before it importable by name.
fn add_test(
    b: *std.Build,
    part: Part,
    earlier: []const *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filters: []const []const u8,
) *std.Build.Step {
    const module = b.createModule(.{
        .root_source_file = b.path(part.root),
        .target = target,
        .optimize = optimize,
    });
    for (part.imports) |name| {
        for (parts[0..earlier.len], earlier) |other, other_module| {
            if (std.mem.eql(u8, other.name, name)) module.addImport(name, other_module);
        }
    }
    const tests = b.addTest(.{ .name = part.name, .root_module = module, .filters = filters });
    const run = b.addRunArtifact(tests);
    // Tests read the repository's samples/, which the build cache doesn't track.
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
}
