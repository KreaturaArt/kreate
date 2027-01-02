//! The Godot side of kreate: the plugin's extension and its addon, the projects that check and show
//! it, and the spikes of M0.

const std = @import("std");
const gdzig = @import("gdzig");

/// The projects that have the addon, each in the folder of its name, which the build puts there.
const projects = [_][]const u8{ "checks", "demo" };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const godot = b.dependency("gdzig", .{ .target = target, .optimize = optimize });
    const module = godot.module("gdzig");
    add_plugin(b, target, optimize, module);
    add_spikes(b, target, optimize, module);
}

fn add_extension(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    godot: *std.Build.Module,
) ?*gdzig.Extension {
    const kreate = b.dependency("kreate", .{ .target = target, .optimize = optimize });
    const extension = gdzig.addExtension(b, .{
        .name = "kreate",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/extension.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "godot", .module = godot },
                .{ .name = "kreate", .module = kreate.module("kreate") },
                .{ .name = "compiler", .module = kreate.module("compiler") },
                .{ .name = "kreate_cli", .module = kreate.module("cli") },
                .{ .name = "kreate_data", .module = kreate.module("kreate_data") },
                .{ .name = "runtime", .module = kreate.module("runtime") },
            },
        }),
        .entry_symbol = "kreate_init",
        .target = target,
        .optimize = optimize,
    }) orelse return null;
    // gdzig takes the first of its modules that a build has, which may be for another system.
    extension.compile.root_module.addImport("gdzig", godot);
    return extension;
}

/// Where the addon has the library for a system: as addon/kreate.gdextension and
/// src/export_plugin.zig name it, with Godot's words for the processors.
fn library_path(b: *std.Build, target: std.Target) []const u8 {
    const processor = if (target.cpu.arch == .aarch64) "arm64" else "x86_64";
    return switch (target.os.tag) {
        .macos => "bin/libkreate.macos.dylib",
        .windows => b.fmt("bin/kreate.windows.{s}.dll", .{processor}),
        else => b.fmt("bin/libkreate.linux.{s}.so", .{processor}),
    };
}

/// The addon as it is released: with the library of each system that Godot's editor has.
fn add_release(b: *std.Build, optimize: std.builtin.OptimizeMode) void {
    const addon = b.addWriteFiles();
    _ = addon.addCopyDirectory(b.path("addon"), "", .{});
    _ = addon.addCopyFile(b.path("../LICENSE"), "LICENSE");
    for ([_]std.Target.Query{
        .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu },
        .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .gnu },
        .{ .cpu_arch = .x86_64, .os_tag = .windows },
        .{ .cpu_arch = .aarch64, .os_tag = .windows },
    }) |query| {
        const target = b.resolveTargetQuery(query);
        const library = add_library(b, target, optimize) orelse return;
        _ = addon.addCopyFile(library, library_path(b, target.result));
    }

    const universal = b.addRunArtifact(add_universal(b, .executable));
    const library = universal.addOutputFileArg("libkreate.dylib");
    for ([_]std.Target.Cpu.Arch{ .aarch64, .x86_64 }) |processor| {
        const target = b.resolveTargetQuery(.{ .cpu_arch = processor, .os_tag = .macos });
        universal.addFileArg(add_library(b, target, optimize) orelse return);
    }
    _ = addon.addCopyFile(library, "bin/libkreate.macos.dylib");

    const install = b.addInstallDirectory(.{
        .source_dir = addon.getDirectory(),
        .install_dir = .{ .custom = "release" },
        .install_subdir = "addons/kreate",
    });
    const step = b.step("release", "Build the addon for every system into zig-out/release");
    step.dependOn(&install.step);
}

fn add_library(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) ?std.Build.LazyPath {
    const godot = b.dependency("gdzig", .{ .target = target, .optimize = optimize });
    const extension = add_extension(b, target, optimize, godot.module("gdzig")) orelse return null;
    return extension.output;
}

fn add_universal(b: *std.Build, comptime kind: enum { executable, tests }) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("tools/universal.zig"),
        .target = b.graph.host,
    });
    return switch (kind) {
        .executable => b.addExecutable(.{ .name = "universal", .root_module = module }),
        .tests => b.addTest(.{ .root_module = module }),
    };
}

fn add_plugin(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    godot: *std.Build.Module,
) void {
    const extension = add_extension(b, target, optimize, godot) orelse return;
    // The addon as a game gets it, its library beside its .gdextension file.
    const addon = b.addWriteFiles();
    _ = addon.addCopyDirectory(b.path("addon"), "", .{});
    _ = addon.addCopyFile(extension.output, library_path(b, target.result));
    b.installDirectory(.{
        .source_dir = addon.getDirectory(),
        .install_dir = .prefix,
        .install_subdir = "addons/kreate",
    });
    add_release(b, optimize);
    for (projects) |project| {
        const install = b.addInstallDirectory(.{
            .source_dir = addon.getDirectory(),
            .install_dir = .{ .custom = b.fmt("../{s}/addons", .{project}) },
            .install_subdir = "kreate",
        });
        b.getInstallStep().dependOn(&install.step);
        b.getInstallStep().dependOn(
            add_extension_list(b, project, "res://addons/kreate/kreate.gdextension\n"),
        );
    }
    // The demo plays a sample as it is; its story tests are `kreate test`'s.
    b.installDirectory(.{
        .source_dir = b.path("../samples/story"),
        .install_dir = .{ .custom = "../demo" },
        .install_subdir = "story",
        .exclude_extensions = &.{".krtest"},
    });

    b.getInstallStep().dependOn(add_mod_bundle(b));
    add_checks(b, addon);
    const test_step = b.step("test", "Run the tests of the tool that makes macOS's library");
    test_step.dependOn(&b.addRunArtifact(add_universal(b, .tests)).step);

    const lint = b.addRunArtifact(b.addExecutable(.{
        .name = "lint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("../kreate/tools/lint.zig"),
            .target = b.graph.host,
        }),
    }));
    lint.setCwd(b.path("."));
    lint.has_side_effects = true;
    lint.addArgs(&.{ "src", "tools", "build.zig" });
    const style = b.step("lint", "Check TigerStyle rules and the format of the Zig sources");
    style.dependOn(&lint.step);
    const paths = [_]std.Build.LazyPath{
        b.path("build.zig"), b.path("src"), b.path("tools"), b.path("spikes/src"),
    };
    style.dependOn(&b.addFmt(.{ .paths = &paths, .check = true }).step);
}

/// The bundle of the checks' mod, as `kreate build --mod` writes it, beside the mod.
fn add_mod_bundle(b: *std.Build) *std.Build.Step {
    const kreate = b.dependency("kreate", .{ .target = b.graph.host });
    const building = b.addRunArtifact(kreate.artifact("kreate"));
    building.addArgs(&.{ "build", "--strict" });
    building.addDirectoryArg(b.path("checks/story"));
    building.addArg("--mod");
    building.addDirectoryArg(b.path("checks/mods/harbour"));
    building.addArg("-o");
    const bundle = building.addOutputFileArg("harbour.kreate.bin");
    // A path of a folder says nothing of what is in it.
    building.has_side_effects = true;
    const folder: std.Build.InstallDir = .{ .custom = "../checks/mods" };
    return &b.addInstallFileWithDir(bundle, folder, "harbour.kreate.bin").step;
}

/// The plugin's checks, one after the other: they share the projects.
fn add_checks(b: *std.Build, addon: *std.Build.Step.WriteFile) void {
    const check = b.step("check", "Check the plugin in Godot, without a window");
    var last = &add_godot(b, "checks", b.getInstallStep(), &.{ "--headless", "--import" }).step;
    for ([_][]const u8{ "run", "events", "values", "saves", "language", "box" }) |name| {
        const scene = b.fmt("res://{s}.tscn", .{name});
        last = &add_godot(b, "checks", last, &.{ "--headless", scene }).step;
    }
    last = add_editor_checks(b, addon, last);
    // In an exported game, the translations and the cast are the bundle's.
    last = add_exported_game(b, "checks", last, "Checks", &.{"res://language.tscn"});
    last = &add_pack_run(b, "Checks.pck", last, &.{"res://box.tscn"}).step;
    last = add_refused_exports(b, addon, last);
    check.dependOn(add_walk_through(b, last));
}

/// What the plugin does in the editor and to an export, in a project of its own: the build copies
/// `editor_checks` to `zig-out`, as the plugin writes to it.
fn add_editor_checks(
    b: *std.Build,
    addon: *std.Build.Step.WriteFile,
    after: *std.Build.Step,
) *std.Build.Step {
    const project = "zig-out/editor_checks";
    const files = b.addInstallDirectory(.{
        .source_dir = b.path("editor_checks"),
        .install_dir = .prefix,
        .install_subdir = "editor_checks",
    });
    const plugin = b.addInstallDirectory(.{
        .source_dir = addon.getDirectory(),
        .install_dir = .prefix,
        .install_subdir = "editor_checks/addons/kreate",
    });
    // A game finds its library beside itself; one run as a pack, below the folder it runs in.
    const library = b.addInstallDirectory(.{
        .source_dir = addon.getDirectory(),
        .install_dir = .prefix,
        .install_subdir = "exported/addons/kreate",
        .include_extensions = &.{ ".so", ".dll", ".dylib" },
    });
    files.step.dependOn(after);
    plugin.step.dependOn(&files.step);
    library.step.dependOn(&plugin.step);
    const list = add_extension_list(b, project, "res://addons/kreate/kreate.gdextension\n");
    list.dependOn(&library.step);

    var last = list;
    for ([_][]const u8{ "story_check", "dock_check", "debugger_check" }) |check| {
        const script = b.fmt("res://{s}.gd", .{check});
        const arguments = [_][]const u8{ "--headless", "--editor", "--", script };
        last = &add_godot(b, project, last, &arguments).step;
    }
    last = &add_godot(b, project, last, &.{ "--headless", "res://reload.tscn" }).step;
    for ([_][]const u8{ "Everything", "Scenes" }) |preset| {
        last = add_exported_game(b, project, last, preset, &.{});
    }
    return last;
}

/// The evening of docs/concepts.md in the demo, run from its project and as an exported game.
fn add_walk_through(b: *std.Build, after: *std.Build.Step) *std.Build.Step {
    const arguments = [_][]const u8{ "--", "--walk-through" };
    const import = add_godot(b, "demo", after, &.{ "--headless", "--import" });
    const played = add_godot(b, "demo", &import.step, &(.{"--headless"} ++ arguments));
    return add_exported_game(b, "demo", &played.step, "Demo", &arguments);
}

/// Exports `project` as its `preset` says, and runs the game with `arguments`. It is a pack that
/// Godot runs, which needs no export templates; the library is in the folder it runs in. It has
/// the story's bundle and none of its files.
fn add_exported_game(
    b: *std.Build,
    project: []const u8,
    after: *std.Build.Step,
    preset: []const u8,
    arguments: []const []const u8,
) *std.Build.Step {
    // Godot takes the path from the project's folder.
    const pack = b.fmt("{s}.pck", .{preset});
    const up = "../../../../"[0 .. 3 * (1 + std.mem.countScalar(u8, project, '/'))];
    const target = b.fmt("{s}zig-out/exported/{s}", .{ up, pack });
    const exporting = [_][]const u8{ "--headless", "--export-pack", preset, target };
    const exported = add_godot(b, project, after, &exporting);
    const game = add_pack_run(b, pack, &exported.step, arguments);
    const holding = add_pack_run(b, pack, &game.step, &.{"--script"});
    holding.addFileArg(b.path("tools/pack_check.gd"));
    return &holding.step;
}

/// A run of the exported `pack`, after `after`.
fn add_pack_run(
    b: *std.Build,
    pack: []const u8,
    after: *std.Build.Step,
    arguments: []const []const u8,
) *std.Build.Step.Run {
    std.debug.assert(std.mem.endsWith(u8, pack, ".pck"));
    const run = b.addSystemCommand(&.{ "godot", "--headless", "--main-pack", pack });
    run.addArgs(arguments);
    run.setCwd(b.path("zig-out/exported"));
    run.has_side_effects = true;
    run.step.dependOn(after);
    return run;
}

/// A story with an error keeps a game from being exported: a pack alone, and, where the addon has
/// Linux's library, a whole game, whose export then fails. Its project is a copy of `editor_checks`
/// with a file more.
fn add_refused_exports(
    b: *std.Build,
    addon: *std.Build.Step.WriteFile,
    after: *std.Build.Step,
) *std.Build.Step {
    const name = "refused_checks";
    const project = b.addWriteFiles();
    _ = project.addCopyDirectory(b.path("editor_checks"), "", .{});
    _ = project.addCopyDirectory(addon.getDirectory(), "addons/kreate", .{});
    _ = project.add("story/broken.krt", "area broken\n");
    const extensions = "res://addons/kreate/kreate.gdextension\n";
    _ = project.add(".godot/extension_list.cfg", extensions);
    const files = b.addInstallDirectory(.{
        .source_dir = project.getDirectory(),
        .install_dir = .prefix,
        .install_subdir = name,
    });
    files.step.dependOn(after);

    const Export = struct { arguments: []const []const u8, ending: []const u8, exit_code: u8 };
    const pack: Export = .{
        .arguments = &.{ "--export-pack", "Everything" },
        .ending = "pck",
        // Godot has no way for a plugin to fail this one.
        .exit_code = 0,
    };
    const game: Export = .{
        .arguments = &.{ "--export-release", "Whole" },
        .ending = "x86_64",
        .exit_code = 1,
    };
    const host = b.graph.host.result;
    const has_library = host.os.tag == .linux and host.cpu.arch == .x86_64;
    const exports = [_]Export{ pack, game };
    const count: usize = if (has_library) 2 else 1;
    var last = &files.step;
    for (exports[0..count]) |*one| {
        const exporting = add_godot(b, "zig-out/" ++ name, last, &.{"--headless"});
        exporting.addArgs(one.arguments);
        exporting.addArg(b.fmt("../exported/refused.{s}", .{one.ending}));
        exporting.expectExitCode(one.exit_code);
        exporting.expectStdErrMatch("the export fails, as no game can play the story");
        exporting.expectStdErrMatch("broken.krt:1:1: no 'end area' closes this area");
        last = &exporting.step;
        for ([_][]const u8{ "pck", "x86_64" }) |ending| {
            const file = b.fmt("zig-out/exported/refused.{s}", .{ending});
            const gone = b.addSystemCommand(&.{ "test", "!", "-e", file });
            gone.setCwd(b.path("."));
            gone.has_side_effects = true;
            gone.step.dependOn(last);
            last = &gone.step;
        }
    }
    return last;
}

/// The spikes of M0 (SPIKES.md): an extension and a project of their own.
fn add_spikes(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    godot: *std.Build.Module,
) void {
    const extension = gdzig.addExtension(b, .{
        .name = "kreate_spikes",
        .root_module = b.createModule(.{
            .root_source_file = b.path("spikes/src/extension.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "godot", .module = godot }},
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
    const project = "spikes/project";
    const check = b.step("check-spikes", "Run the spike project's checks without a window");
    const import = add_godot(b, project, &install.step, &.{ "--headless", "--import" });
    import.step.dependOn(add_extension_list(b, project, "res://spikes.gdextension\n"));
    var last = &import.step;
    for ([_][]const []const u8{
        &.{ "--headless", "--script", "checks/node.gd" },
        // The project's own game: M0.4.
        &.{"--headless"},
        &.{ "--headless", "res://checks/director.tscn" },
        // The project's plugin runs these in the editor.
        &.{ "--headless", "--editor", "--", "res://checks/editor_import.gd" },
        &.{ "--headless", "--editor", "--", "res://checks/editor_plugin.gd" },
        &.{ "--headless", "--editor", "--", "res://checks/editor_ui.gd" },
    }) |arguments| {
        last = &add_godot(b, project, last, arguments).step;
    }
    check.dependOn(last);

    // Needs Godot's export templates for 4.7.2, which its editor installs.
    const exported = b.step("check-spikes-export", "Export the spike project for Linux and run it");
    exported.dependOn(add_exported_spikes(b, last));
}

/// A run of the game that Godot exports for Linux, after `after`.
fn add_exported_spikes(b: *std.Build, after: *std.Build.Step) *std.Build.Step {
    const project = "spikes/project";
    const folder = b.addSystemCommand(&.{ "mkdir", "-p", "spikes/project/build" });
    folder.setCwd(b.path("."));
    folder.step.dependOn(after);
    const arguments = [_][]const u8{ "--headless", "--export-release", "Linux" };
    const release = add_godot(b, project, &folder.step, &arguments);
    const game_path = "spikes/project/build/kreate_spikes.x86_64";
    const game = b.addSystemCommand(&.{ game_path, "--headless" });
    game.setCwd(b.path("."));
    game.has_side_effects = true;
    game.step.dependOn(&release.step);
    return &game.step;
}

/// Tells a project of its extension before Godot first opens it. Godot 4.7.2 finds one by
/// itself, but then crashes when it quits, if the extension has a class.
fn add_extension_list(b: *std.Build, project: []const u8, list: []const u8) *std.Build.Step {
    const files = b.addWriteFiles();
    const install = b.addInstallFileWithDir(
        files.add("extension_list.cfg", list),
        .{ .custom = b.fmt("../{s}/.godot", .{project}) },
        "extension_list.cfg",
    );
    return &install.step;
}

/// A run of `godot` (from the PATH) in the folder `project`, after `after`.
fn add_godot(
    b: *std.Build,
    project: []const u8,
    after: *std.Build.Step,
    arguments: []const []const u8,
) *std.Build.Step.Run {
    std.debug.assert(arguments.len > 0);
    // The plugin changes a setting of the editor's, which is whoever's runs the checks: so the
    // editor has another place for its settings. It wants a whole path.
    const command = "XDG_CONFIG_HOME=\"$PWD/zig-out/godot_config\" exec godot \"$@\"";
    const run = b.addSystemCommand(&.{ "sh", "-c", command, "godot", "--path" });
    run.setCwd(b.path("."));
    run.addDirectoryArg(b.path(project));
    run.addArgs(arguments);
    run.has_side_effects = true;
    run.step.dependOn(after);
    return run;
}
