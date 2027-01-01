//! The fizzy side of kreate: a plugin for the fizzy editor, one library that fizzy loads.
//!
//! `zig build` writes it to `zig-out/kreate.so` (`.dylib`, `.dll`) and, as the build of every
//! plugin of fizzy's, copies it to fizzy's plugins folder: that of the profile `FIZZY_PROFILE`
//! names, or else the user's own.

const std = @import("std");
const fizzy = @import("fizzy");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const plugin = fizzy.plugin.create(b, .{ .target = target, .optimize = optimize });
    const service = add_service(b, target, .safe);
    // An app takes over what the plugin imports and nothing else of it, so the service's object
    // comes with a module, which has no code itself.
    const service_object = b.createModule(.{
        .root_source_file = b.addWriteFiles().add("service_object.zig", ""),
        .target = target,
        .optimize = optimize,
    });
    service_object.addObject(b.addObject(.{ .name = "service", .root_module = service }));
    const grammar = b.dependency("tree_sitter_kreate", .{ .target = target, .optimize = optimize });
    const tests_grammar = b.dependency("tree_sitter_krtest", .{
        .target = target,
        .optimize = optimize,
    });
    const ziggy = ziggy_grammars(b, target, optimize);
    // The library for fizzy, and the module "plugin" for an app that links it in (kreate-app/).
    for ([_]*std.Build.Module{ plugin.module, plugin.static }) |module| {
        module.addImport("tree-sitter-kreate", grammar.module("tree-sitter-kreate"));
        module.addImport("tree-sitter-krtest", tests_grammar.module("tree-sitter-krtest"));
        module.addImport("ziggy-grammars", ziggy);
        module.addImport("service-object", service_object);
    }
    // The icons that fizzy itself has, which its SDK brings along. An app adds its own.
    const core = plugin.module.import_table.get("core").?;
    if (core.import_table.get("icons")) |icons| plugin.module.addImport("icons", icons);
    fizzy.plugin.install(b, plugin.lib, .{});

    const filters = b.option(
        []const []const u8,
        "test-filter",
        "Only run tests whose names contain this text (repeatable)",
    ) orelse &.{};
    const is_quick = b.option(
        bool,
        "quick",
        "Only run the service's tests, compiled in debug mode, which takes seconds",
    ) orelse false;
    const test_step = b.step("test", "Run the plugin's tests");
    const tested: []const *std.Build.Module = if (is_quick)
        &.{add_service(b, target, .debug)}
    else
        &.{ plugin.module, service };
    for (tested) |module| {
        const run = b.addRunArtifact(b.addTest(.{ .root_module = module, .filters = filters }));
        // Tests read the repository's samples, which the build cache doesn't track.
        run.setCwd(b.path("."));
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
    }
    test_step.dependOn(add_release_tests(b, filters));
    add_lint(b);
}

/// The tests of what the release workflow runs, for this machine alone.
fn add_release_tests(b: *std.Build, filters: []const []const u8) *std.Build.Step {
    const run = b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/release.zig"),
            .target = b.graph.host,
        }),
        .filters = filters,
    }));
    // They read the plugin's own files.
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
}

/// The colours of a story's data: copies of Ziggy's two parsers (ziggy/README.md).
fn ziggy_grammars(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path("ziggy/grammars.zig"),
        .target = target,
        .optimize = optimize,
        .pic = true,
        .link_libc = true,
    });
    module.addIncludePath(b.path("ziggy"));
    module.addCSourceFiles(.{
        .root = b.path("ziggy"),
        .files = &.{ "data_parser.c", "schema_parser.c" },
        .flags = &.{"-std=c11"},
    });
    return module;
}

/// kreate and its language server, behind C's calls (src/service.zig). fizzy only loads plugins
/// that are compiled without safety checks, as itself. A module can ask for the checks alone,
/// but `std.debug.assert` checks nothing then, being the plugin's own std's: an object has a std
/// for itself.
fn add_service(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
) *std.Build.Module {
    const kreate = b.dependency("kreate", .{ .target = target, .optimize = optimize, .lsp = true });
    return b.createModule(.{
        .root_source_file = b.path("src/service.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "lsp_server", .module = kreate.module("lsp_server") },
            .{ .name = "kreate", .module = kreate.module("kreate") },
            .{ .name = "kreate_cli", .module = kreate.module("cli") },
        },
        // A library has it, and so has a thread in fizzy's process.
        .pic = true,
        .link_libc = true,
    });
}

fn add_lint(b: *std.Build) void {
    const lint = b.addRunArtifact(b.addExecutable(.{
        .name = "lint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("../kreate/tools/lint.zig"),
            .target = b.graph.host,
        }),
    }));
    lint.setCwd(b.path("."));
    lint.has_side_effects = true;
    lint.addArgs(&.{ "src", "tools", "ziggy", "plugin.zig", "build.zig" });
    const style = b.step("lint", "Check TigerStyle rules and the format of the Zig sources");
    style.dependOn(&lint.step);
    const paths = [_]std.Build.LazyPath{
        b.path("build.zig"), b.path("plugin.zig"), b.path("src"), b.path("tools"),
        b.path("ziggy"),
    };
    style.dependOn(&b.addFmt(.{ .paths = &paths, .check = true }).step);
}
