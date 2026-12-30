//! A game with a Zig core that depends on the package at the repository's root: it imports
//! the story `addStory` makes and, beside it, both modules by name.

const std = @import("std");
const kreate = @import("kreate");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const package = b.dependency("kreate", .{ .target = target, .optimize = optimize });
    const story = kreate.addStory(b, .{ .root = b.path("story"), .strict = true });
    // Its externs aren't all bound, so it isn't strict; it is translated to German.
    const cabin = kreate.addStory(b, .{ .root = b.path("cabin") });
    const core = b.addExecutable(.{
        .name = "game",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "story", .module = story },
                .{ .name = "cabin", .module = cabin },
                .{ .name = "kreate", .module = package.module("kreate") },
                .{ .name = "kreate_data", .module = package.module("kreate_data") },
            },
        }),
    });
    const run = b.addRunArtifact(core);
    const step = b.step("run", "Play an event of the story");
    step.dependOn(&run.step);

    // The command that made the story's module, without what no game needs.
    const import = b.addRunArtifact(package.artifact("kreate"));
    import.addArgs(&.{ "import", "de", "de.xlf", "story" });
    import.addCheck(.{ .expect_stderr_match = "built without XLIFF" });
    import.addCheck(.{ .expect_term = .{ .exited = 1 } });
    step.dependOn(&import.step);
    const lsp = b.addRunArtifact(package.artifact("kreate"));
    lsp.addArg("lsp");
    lsp.addCheck(.{ .expect_stderr_match = "built without the language server" });
    lsp.addCheck(.{ .expect_term = .{ .exited = 1 } });
    step.dependOn(&lsp.step);
}
