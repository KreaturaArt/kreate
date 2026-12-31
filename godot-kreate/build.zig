//! The Godot side of kreate. So far the spikes of M0: an extension and a project that loads it.
const std = @import("std");
const gdzig = @import("gdzig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const gdzig_dependency = b.dependency("gdzig", .{ .target = target, .optimize = optimize });

    const extension = gdzig.addExtension(b, .{
        .name = "kreate_spikes",
        .root_module = b.createModule(.{
            .root_source_file = b.path("spikes/src/extension.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "godot", .module = gdzig_dependency.module("gdzig") }},
        }),
        .entry_symbol = "kreate_spikes_init",
        .target = target,
        .optimize = optimize,
    }) orelse return;
    // The project finds the library beside its .gdextension file, as an installed addon would.
    const install = b.addInstallFileWithDir(
        extension.output,
        .{ .custom = "../spikes/project/lib" },
        extension.filename,
    );
    b.getInstallStep().dependOn(&install.step);

    const check = b.step("check", "Run the spike project's checks without a window");
    const import = add_godot(b, &install.step, &.{ "--headless", "--import" });
    import.step.dependOn(add_extension_list(b));
    var last = &import.step;
    for ([_][]const []const u8{
        &.{ "--headless", "--script", "checks/node.gd" },
        // The project's plugin runs these in the editor.
        &.{ "--headless", "--editor", "--", "res://checks/editor_import.gd" },
        &.{ "--headless", "--editor", "--", "res://checks/editor_plugin.gd" },
    }) |arguments| {
        last = &add_godot(b, last, arguments).step;
    }
    check.dependOn(last);

    const editor = b.step("editor", "Open the spike project in the editor");
    editor.dependOn(&add_godot(b, &install.step, &.{"--editor"}).step);
}

/// Tells the project of its extension before Godot first opens it. Godot 4.7.2 finds one by
/// itself, but then crashes when it quits, if the extension has a class.
fn add_extension_list(b: *std.Build) *std.Build.Step {
    const files = b.addWriteFiles();
    const list = files.add("extension_list.cfg", "res://spikes.gdextension\n");
    const project = "../spikes/project/.godot";
    const install = b.addInstallFileWithDir(list, .{ .custom = project }, "extension_list.cfg");
    return &install.step;
}

/// A run of `godot` (from the PATH) in the spike project, after `after`.
fn add_godot(
    b: *std.Build,
    after: *std.Build.Step,
    arguments: []const []const u8,
) *std.Build.Step.Run {
    std.debug.assert(arguments.len > 0);
    const run = b.addSystemCommand(&.{ "godot", "--path" });
    run.addDirectoryArg(b.path("spikes/project"));
    run.addArgs(arguments);
    run.has_side_effects = true;
    run.step.dependOn(after);
    return run;
}
