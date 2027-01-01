//! The tool that checks and gathers a release of everything here (docs/releasing.md).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = b.graph.host,
    });
    const tool = b.addExecutable(.{ .name = "release", .root_module = module });
    b.installArtifact(tool);

    const tests = b.addRunArtifact(b.addTest(.{ .root_module = module }));
    // They look at the repository's own files too.
    tests.setCwd(b.path("."));
    tests.has_side_effects = true;
    b.step("test", "Run the tool's tests").dependOn(&tests.step);

    const lint = b.addRunArtifact(b.addExecutable(.{
        .name = "lint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("../kreate/tools/lint.zig"),
            .target = b.graph.host,
        }),
    }));
    lint.setCwd(b.path("."));
    lint.has_side_effects = true;
    lint.addArgs(&.{ "src", "build.zig" });
    const style = b.step("lint", "Check TigerStyle rules and the format of the Zig sources");
    style.dependOn(&lint.step);
    const paths = [_]std.Build.LazyPath{ b.path("build.zig"), b.path("src") };
    style.dependOn(&b.addFmt(.{ .paths = &paths, .check = true }).step);
}
