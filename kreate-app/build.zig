//! Kreate, the app: the fizzy editor with nothing but its files, its text and kreate's plugin
//! linked into it, under a name and an icon of its own. fizzy builds it as it builds itself,
//! and its installers with it (`zig build package`).

const std = @import("std");
const fizzy = @import("fizzy");

/// The version of the app, as of everything in this repository.
const version = @import("build.zig.zon").version;

/// Also where a running Kreate looks for its next version.
const repository = "https://github.com/KreaturaArt/kreate";

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const plugin = b.dependency("fizzy_kreate", .{ .target = target, .optimize = optimize });
    const icon = plugin.path("ICON.png");

    const editor = b.dependency("fizzy", .{
        .target = target,
        .optimize = optimize,
        .@"defer-app" = true,
        .@"app-name" = @as([]const u8, "kreate"),
        .@"app-display-name" = @as([]const u8, "Kreate"),
        .@"app-package-title" = @as([]const u8, "Kreate"),
        .@"app-bundle-id" = @as([]const u8, "art.kreatura.kreate"),
        .app_version = @as([]const u8, version),
        .@"repo-url" = @as([]const u8, repository),
        // What is in it is all of it: no store, and no plugins from a folder.
        .@"app-registry-url" = @as([]const u8, ""),
        .@"dynamic-plugins" = false,
        .@"app-icon" = icon,
        .@"app-icon-ico" = b.path("icons/kreate.ico"),
        .@"app-icon-icns" = b.path("icons/kreate.icns"),
        // For `package` alone; without them, macOS's installer is unsigned.
        .@"macos-sign-app" = signing_option(b, "app", "The Developer ID Application"),
        .@"macos-sign-installer" = signing_option(b, "installer", "The Developer ID Installer"),
        .@"macos-notary-profile" = b.option(
            []const u8,
            "macos-notary-profile",
            "The profile of notarytool in the keychain that has the app notarized",
        ),
    });
    try fizzy.buildApp(editor, &.{
        fizzy.plugins.workbench,
        fizzy.plugins.text,
        .{ .name = "home", .module = home(b, icon) },
        .{ .name = "kreate", .module = plugin.module("plugin") },
    });
    try fizzy.addPackageSteps(b, editor);
    // Microsoft's libraries have to be there before the build for Windows is so much as set up.
    const libraries = b.step("msvcup-setup", "Fetch what `package` for Windows links with");
    if (editor.builder.top_level_steps.get("msvcup-setup")) |fetching| {
        libraries.dependOn(&fetching.step);
    }
    b.installArtifact(editor.artifact("kreate"));
    add_lint(b);
}

fn signing_option(
    b: *std.Build,
    comptime what: []const u8,
    comptime identity: []const u8,
) ?[]const u8 {
    return b.option([]const u8, "macos-sign-" ++ what, identity ++ " that signs the " ++ what);
}

/// fizzy takes over the module's imports and adds its own, dvui and the SDK among them.
fn home(b: *std.Build, icon: std.Build.LazyPath) *std.Build.Module {
    const about = b.addOptions();
    about.addOption([]const u8, "version", version);
    const module = b.createModule(.{ .root_source_file = b.path("src/home.zig") });
    module.addImport("about", about.createModule());
    module.addAnonymousImport("icon", .{ .root_source_file = icon });
    module.addAnonymousImport("licences", .{ .root_source_file = b.path("licences.txt") });
    return module;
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
    lint.addArgs(&.{ "src", "build.zig" });
    const style = b.step("lint", "Check TigerStyle rules and the format of the Zig sources");
    style.dependOn(&lint.step);
    const paths = [_]std.Build.LazyPath{ b.path("build.zig"), b.path("src") };
    style.dependOn(&b.addFmt(.{ .paths = &paths, .check = true }).step);
}
