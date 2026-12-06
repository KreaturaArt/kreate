const std = @import("std");

/// Builds the kreate parser as a C library and a Zig module.
///
/// Consumers bring their own tree-sitter runtime (dvui's, or upstream's): the module only
/// exposes the language and the query files. `zig build test -Dtest` fetches a runtime for
/// the package's own tests.
/// The query files the module embeds, by import name.
const queries = [_][]const u8{ "highlights", "locals", "tags", "folds", "indents", "textobjects" };

/// Design samples the tests parse (`mise run parse-samples` checks every sample).
const samples = [_][]const u8{
    "samples/01_last_ferry.krt",
    "samples/02_market_days.krt",
    "samples/03_lighthouse_night.krt",
    "story/story.krt",
    "story/harbour/harbour.krt",
    "story/harbour/pip.krt",
    "story/market/market.krt",
    "story/fair/fair.krt",
};
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const shared = b.option(bool, "build-shared", "Build a shared library") orelse false;
    const with_tests = b.option(bool, "test", "Fetch the runtime the tests need") orelse false;

    const parser_module = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .pic = if (shared) true else null,
    });
    addParserSources(b, parser_module);

    const library = b.addLibrary(.{
        .name = "tree-sitter-kreate",
        .linkage = if (shared) .dynamic else .static,
        .root_module = parser_module,
    });
    library.installHeadersDirectory(b.path("bindings/c"), ".", .{
        .include_extensions = &.{".h"},
    });
    b.installArtifact(library);

    const module = b.addModule("tree-sitter-kreate", .{
        .root_source_file = b.path("bindings/zig/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.linkLibrary(library);
    for (queries) |name| {
        module.addAnonymousImport(name, .{
            .root_source_file = b.path(b.fmt("queries/{s}.scm", .{name})),
        });
    }

    const test_step = b.step("test", "Run the package tests (needs -Dtest)");
    if (!with_tests) return;

    const runtime = b.lazyDependency("tree_sitter", .{
        .target = target,
        .optimize = optimize,
    }) orelse return;

    const test_module = b.createModule(.{
        .root_source_file = b.path("bindings/zig/test.zig"),
        .target = target,
        .optimize = optimize,
    });
    test_module.addImport("tree-sitter-kreate", module);
    test_module.linkLibrary(runtime.artifact("tree-sitter"));
    test_module.addAnonymousImport("showcase", .{
        .root_source_file = b.path("example/showcase.krt"),
    });
    for (samples, 0..) |sample, index| {
        test_module.addAnonymousImport(b.fmt("sample_{d}", .{index}), .{
            .root_source_file = b.path(b.fmt("../design/explorations/round8-final/{s}", .{sample})),
        });
    }

    const tests = b.addTest(.{ .root_module = test_module });
    test_step.dependOn(&b.addRunArtifact(tests).step);
}

fn addParserSources(b: *std.Build, module: *std.Build.Module) void {
    module.addIncludePath(b.path("src"));
    module.addCSourceFiles(.{
        .root = b.path("src"),
        .files = &.{ "parser.c", "scanner.c" },
        .flags = &.{"-std=c11"},
    });
}
