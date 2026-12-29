//! kreate's package: the modules `kreate` (what a host plays a story with), `compiler`,
//! `runtime` and `kreate_data`, which share `core`, and the `kreate` command (`cli`).
//! `zig build ci` runs everything a change must pass.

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
    .{ .name = "runtime", .root = "src/runtime/root.zig", .imports = &.{"core"} },
    .{
        .name = "compiler",
        .root = "src/compiler/root.zig",
        .imports = &.{ "core", "kreate_data", "runtime" },
    },
    .{
        .name = "kreate",
        .root = "src/kreate/root.zig",
        .imports = &.{ "core", "kreate_data", "runtime", "compiler" },
    },
    .{
        .name = "cli",
        .root = "src/cli/root.zig",
        .imports = &.{ "core", "kreate_data", "runtime", "compiler", "kreate" },
    },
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
    // Debug fills undefined memory with 0xaa, which can hide a read of it; ReleaseSafe keeps
    // the safety checks without the fill, so `ci` runs the tests in both (f9f35a7).
    const test_safe_step = b.step("test-safe", "Run every module's tests in ReleaseSafe");
    for (parts, 0..) |part, index| {
        // `core` and `cli` are internal: the other parts and the command import them,
        // packages that depend on kreate don't.
        const internal = std.mem.eql(u8, part.name, "core") or std.mem.eql(u8, part.name, "cli");
        const module = if (internal)
            b.createModule(.{ .root_source_file = b.path(part.root), .target = target })
        else
            b.addModule(part.name, .{ .root_source_file = b.path(part.root), .target = target });
        for (part.imports) |name| module.addImport(name, modules[part_index(name)]);
        modules[index] = module;
        test_step.dependOn(add_test(b, part, modules[0..index], target, optimize, test_filters));
        test_safe_step.dependOn(add_test(b, part, modules[0..index], target, .safe, test_filters));
    }

    const exe = b.addExecutable(.{
        .name = "kreate",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "cli", .module = modules[part_index("cli")] }},
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the kreate command").dependOn(&run.step);

    const steps = [_]*std.Build.Step{ test_step, test_safe_step };
    for (steps, [_]std.builtin.OptimizeMode{ optimize, .safe }) |step, mode| {
        step.dependOn(add_bindings_test(b, exe, &modules, target, mode, test_filters));
    }

    const tests: [2]*std.Build.Step = .{ test_step, test_safe_step };
    add_checks(b, &tests, modules[part_index("compiler")], target, optimize, test_filters);
}

/// The samples whose bindings a Zig core can have, and their modules in test/bindings.zig.
const bound_samples = [_]struct { path: []const u8, name: []const u8 }{
    .{ .path = "00_showcase.krt", .name = "00_showcase" },
    .{ .path = "01_last_ferry.krt", .name = "01_last_ferry" },
    .{ .path = "02_market_days/02_market_days.krt", .name = "02_market_days" },
    .{ .path = "03_lighthouse_night/03_lighthouse_night.krt", .name = "03_lighthouse_night" },
    .{ .path = "cabin", .name = "cabin" },
    .{ .path = "stair", .name = "stair" },
    .{ .path = "road", .name = "road" },
    .{ .path = "cardgame-workflow", .name = "cardgame-workflow" },
};

/// test/bindings.zig, with a module per sample: the file `kreate bind --zig` writes for it.
fn add_bindings_test(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    modules: *const [parts.len]*std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filters: []const []const u8,
) *std.Build.Step {
    const module = b.createModule(.{
        .root_source_file = b.path("test/bindings.zig"),
        .target = target,
        .optimize = optimize,
    });
    for ([_][]const u8{ "runtime", "compiler", "kreate" }) |name| {
        module.addImport(name, modules[part_index(name)]);
    }
    for (bound_samples) |sample| {
        const bind = b.addRunArtifact(exe);
        // It reads the sample's files, which the build cache doesn't track.
        bind.has_side_effects = true;
        bind.setCwd(b.path("../samples"));
        bind.addArgs(&.{ "bind", "--zig", sample.path, "-o" });
        const file = bind.addOutputFileArg(b.fmt("{s}.zig", .{sample.name}));
        const bindings = b.createModule(.{ .root_source_file = file });
        bindings.addImport("kreate", modules[part_index("kreate")]);
        module.addImport(sample.name, bindings);
    }
    const tests = b.addTest(.{ .name = "bindings", .root_module = module, .filters = filters });
    const run = b.addRunArtifact(tests);
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
}

/// The steps `ci` runs besides the build and the tests: formatting, lint and the oracle.
fn add_checks(
    b: *std.Build,
    test_steps: []const *std.Build.Step,
    compiler: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_filters: []const []const u8,
) void {
    const lint = b.addRunArtifact(b.addExecutable(.{
        .name = "lint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/lint.zig"),
            .target = b.graph.host,
        }),
    }));
    lint.setCwd(b.path("."));
    lint.has_side_effects = true;
    lint.addArgs(&.{ "src", "test", "tools", "build.zig" });
    b.step("lint", "Check TigerStyle rules").dependOn(&lint.step);

    const fmt = b.addFmt(.{
        .paths = &.{
            b.path("build.zig"),
            b.path("build.zig.zon"),
            b.path("src"),
            b.path("test"),
            b.path("tools"),
        },
        .check = true,
    });
    b.step("fmt", "Check that the Zig sources are formatted").dependOn(&fmt.step);

    const oracle = b.step("oracle", "Check the parser against tree-sitter-kreate's");
    if (add_oracle(b, compiler, target, optimize, test_filters)) |oracle_run| {
        oracle.dependOn(oracle_run);
    }

    const ci = b.step(
        "ci",
        "Run formatting, lint, the build, every test in Debug and ReleaseSafe, and the oracle",
    );
    ci.dependOn(&fmt.step);
    ci.dependOn(&lint.step);
    ci.dependOn(b.getInstallStep());
    for (test_steps) |test_step| ci.dependOn(test_step);
    ci.dependOn(oracle);
}

/// The differential oracle (test/oracle.zig): the compiler's parser and tree-sitter-kreate's
/// grammar, with the tree-sitter runtime, read the same inputs and must agree. Null while the
/// lazy dependencies are being fetched (the build runs again once they are).
fn add_oracle(
    b: *std.Build,
    compiler: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filters: []const []const u8,
) ?*std.Build.Step {
    const options = .{ .target = target, .optimize = optimize };
    const grammar = b.lazyDependency("tree_sitter_kreate", options) orelse return null;
    const runtime = b.lazyDependency("tree_sitter", options) orelse return null;
    const module = b.createModule(.{
        .root_source_file = b.path("test/oracle.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addImport("compiler", compiler);
    module.addImport("tree-sitter-kreate", grammar.module("tree-sitter-kreate"));
    module.linkLibrary(runtime.artifact("tree-sitter"));
    const tests = b.addTest(.{ .name = "oracle", .root_module = module, .filters = filters });
    const run = b.addRunArtifact(tests);
    // The oracle reads ../samples, ../design/spec.md and tree-sitter-kreate's test corpus.
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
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
