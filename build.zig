//! kreate as a package: what `zig fetch` of the repository gives a game with a Zig core (spec
//! §11.4.2). It is a thin layer over the package in `kreate/`, whose build.zig builds, tests
//! and checks kreate itself (`zig build ci` there).

const std = @import("std");
const kreate_build = @import("kreate");

pub const StoryOptions = kreate_build.StoryOptions;

pub fn build(b: *std.Build) void {
    // A game may pass its target and mode, as to most packages. The modules take those of
    // the program that imports them, and the command runs here: neither is used.
    _ = b.standardTargetOptions(.{});
    _ = b.standardOptimizeOption(.{});
    const package = inner_package(b);
    for ([_][]const u8{ "kreate", "kreate_data" }) |name| {
        b.modules.put(b.graph.arena, name, package.module(name)) catch @panic("OOM");
    }
    b.installArtifact(package.artifact("kreate"));
}

/// The module of the story at `options.root`, for a core's build.zig: see `addStory` in
/// kreate/build.zig.
pub fn addStory(b: *std.Build, options: StoryOptions) *std.Build.Module {
    const root = b.dependencyFromBuildZig(@This(), .{});
    return kreate_build.add_story_from(b, inner_package(root.builder), options);
}

/// The package in `kreate/`, always with the same arguments, so that every way to the
/// `kreate` module gives the same one.
fn inner_package(b: *std.Build) *std.Build.Dependency {
    return b.dependency("kreate", .{});
}
