const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const dvui_dep = b.dependency("dvui", .{
        .target = target,
        .optimize = optimize,
        .backend = .sdl3,
        .@"tree-sitter" = true,
    });
    const kreate_dep = b.dependency("tree_sitter_kreate", .{
        .target = target,
        .optimize = optimize,
    });

    const app = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    app.addImport("dvui", dvui_dep.module("dvui_sdl3"));
    app.addImport("tree-sitter-kreate", kreate_dep.module("tree-sitter-kreate"));
    app.addAnonymousImport("two_errors", .{
        .root_source_file = b.path("../two_errors.krt"),
    });
    app.addImport("samples", b.createModule(.{
        .root_source_file = b.path("../../../samples/samples.zig"),
    }));

    const exe = b.addExecutable(.{
        .name = "kreate-editor",
        .root_module = app,
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    b.step("run", "Run the kreate editor").dependOn(&run_cmd.step);

    const tests = b.addTest(.{ .root_module = app });
    b.step("test", "Run the editor's tests").dependOn(&b.addRunArtifact(tests).step);
}
