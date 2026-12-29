//! A game with a Zig core that depends on the package at the repository's root: it imports
//! the story `addStory` makes and, beside it, both modules by name.

const std = @import("std");
const kreate = @import("kreate");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const package = b.dependency("kreate", .{ .target = target, .optimize = optimize });
    const story = kreate.addStory(b, .{ .root = b.path("story"), .strict = true });
    const core = b.addExecutable(.{
        .name = "game",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "story", .module = story },
                .{ .name = "kreate", .module = package.module("kreate") },
                .{ .name = "kreate_data", .module = package.module("kreate_data") },
            },
        }),
    });
    const run = b.addRunArtifact(core);
    b.step("run", "Play an event of the story").dependOn(&run.step);
}
