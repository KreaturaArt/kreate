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
    const grammar = b.dependency("tree_sitter_kreate", .{ .target = target, .optimize = optimize });
    plugin.module.addImport("tree-sitter-kreate", grammar.module("tree-sitter-kreate"));
    plugin.module.addImport("samples", b.createModule(.{
        .root_source_file = b.path("../samples/samples.zig"),
    }));
    fizzy.plugin.install(b, plugin.lib, .{});

    const tests = b.addTest(.{ .root_module = plugin.module });
    b.step("test", "Run the plugin's tests").dependOn(&b.addRunArtifact(tests).step);
    add_lint(b);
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
    lint.addArgs(&.{ "src", "plugin.zig", "build.zig" });
    const style = b.step("lint", "Check TigerStyle rules and the format of the Zig sources");
    style.dependOn(&lint.step);
    const paths = [_]std.Build.LazyPath{ b.path("build.zig"), b.path("plugin.zig"), b.path("src") };
    style.dependOn(&b.addFmt(.{ .paths = &paths, .check = true }).step);
}
