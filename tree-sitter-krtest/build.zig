const std = @import("std");

/// Builds the story tests' parser as a C library and a Zig module, as `../tree-sitter-kreate`
/// does for scripts: consumers bring their own tree-sitter runtime.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const parser_module = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    parser_module.addIncludePath(b.path("src"));
    parser_module.addCSourceFile(.{ .file = b.path("src/parser.c"), .flags = &.{"-std=c11"} });
    const library = b.addLibrary(.{
        .name = "tree-sitter-krtest",
        .linkage = .static,
        .root_module = parser_module,
    });
    b.installArtifact(library);

    const module = b.addModule("tree-sitter-krtest", .{
        .root_source_file = b.path("bindings/zig/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.linkLibrary(library);
    module.addAnonymousImport("highlights", .{
        .root_source_file = b.path("queries/highlights.scm"),
    });
}
