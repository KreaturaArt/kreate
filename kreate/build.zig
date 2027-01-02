//! kreate's package: the modules `kreate` (what a host plays a story with), `compiler`,
//! `runtime` and `kreate_data`, which share `core`, and the `kreate` command (`cli`).
//! `zig build ci` runs everything a change must pass.

const std = @import("std");
const builtin = @import("builtin");
const zon = @import("build.zig.zon");

// build.zig.zon's minimum_zig_version is the oldest Zig this package builds with. Zig 0.x breaks
// its API between minor releases, so any 0.17.x from the minimum on builds, and nothing else.
comptime {
    const required = std.SemanticVersion.parse(zon.minimum_zig_version) catch
        @compileError("Invalid minimum_zig_version in build.zig.zon");
    const current = builtin.zig_version;
    if (current.major != required.major or current.minor != required.minor or
        current.order(required) == .lt)
    {
        @compileError(std.fmt.comptimePrint(
            "kreate requires Zig {d}.{d}.x from {s} on, but you are using {s}",
            .{
                required.major,
                required.minor,
                zon.minimum_zig_version,
                builtin.zig_version_string,
            },
        ));
    }
}

/// A module of the package, by its import name and its root file.
const Part = struct {
    name: []const u8,
    root: []const u8,
    /// The other parts it imports, by name.
    imports: []const []const u8,

    /// Whether only the other parts and the command import it, not a package that depends on
    /// kreate. The language server is for one that asked for it (`-Dlsp`), as an editor's plugin
    /// that has the server in its own process does (fizzy-kreate). The command's own module is
    /// for one that runs a command in its process, as Godot's export plugin does (godot-kreate).
    fn is_internal(part: Part, serves_editors: bool) bool {
        if (std.mem.eql(u8, part.name, "lsp_server")) return !serves_editors;
        return std.mem.eql(u8, part.name, "core");
    }
};

/// In dependency order: each part imports only parts listed before it.
const parts = [_]Part{
    .{ .name = "core", .root = "src/core/root.zig", .imports = &.{} },
    .{ .name = "kreate_data", .root = "src/data/root.zig", .imports = &.{"core"} },
    .{ .name = "runtime", .root = "src/runtime/root.zig", .imports = &.{"core"} },
    .{
        .name = "compiler",
        .root = "src/compiler/root.zig",
        .imports = &.{ "core", "kreate_data", "runtime" },
    },
    .{
        .name = "kreate",
        .root = "src/kreate/root.zig",
        .imports = &.{ "core", "kreate_data", "runtime", "compiler" },
    },
    .{
        .name = "lsp_server",
        .root = "src/lsp/root.zig",
        .imports = &.{ "core", "kreate_data", "compiler", "kreate" },
    },
    .{
        .name = "cli",
        .root = "src/cli/root.zig",
        .imports = &.{ "core", "kreate_data", "runtime", "compiler", "kreate", "lsp_server" },
    },
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_filters = b.option(
        []const []const u8,
        "test-filter",
        "Only run tests whose names contain this text (repeatable)",
    ) orelse &.{};

    // Every core with bindings builds the command, and none reads XLIFF with it, so only
    // kreate's own build fetches the XML parser.
    const reads_xliff = b.option(
        bool,
        "xliff",
        "Read XLIFF files in 'kreate import', with xmlread (default: in kreate's own build)",
    ) orelse b.isRoot();
    // The same holds for the language server, with lsp-kit and Ziggy: an editor runs a `kreate`
    // of its own, or a plugin of it asks for the module `lsp_server`.
    const serves_editors = b.option(
        bool,
        "lsp",
        "Build the language server, for 'kreate lsp' and as a module (default: in kreate's build)",
    ) orelse b.isRoot();
    // The tutorial's lessons, for `kreate learn --init`, are kreate's own build's too, and an
    // editor's plugin that offers the tutorial asks for them (fizzy-kreate): a game needs none.
    const has_tutorial = b.option(
        bool,
        "tutorial",
        "Embed the tutorial kreatelings, for 'kreate learn --init' (default: in kreate's build)",
    ) orelse b.isRoot();
    const features: Features = .{
        .reads_xliff = reads_xliff,
        .serves_editors = serves_editors,
        .has_tutorial = has_tutorial,
    };
    // Null while a lazy dependency is being fetched: the build runs again once it is.
    const external = external_modules(b, target, optimize, features) orelse return;
    var modules: [parts.len]*std.Build.Module = undefined;
    const test_step = b.step("test", "Run every module's tests");
    // Debug fills undefined memory with 0xaa, which can hide a read of it; ReleaseSafe keeps
    // the safety checks without the fill, so `ci` runs the tests in both (f9f35a7).
    const test_safe_step = b.step("test-safe", "Run every module's tests in ReleaseSafe");
    for (parts, 0..) |part, index| {
        // Without a target of its own, each takes the one of the program that imports it: a
        // core built for another machine shares this package with the command run here.
        const module = if (part.is_internal(serves_editors))
            b.createModule(.{ .root_source_file = b.path(part.root) })
        else
            b.addModule(part.name, .{ .root_source_file = b.path(part.root) });
        for (part.imports) |name| module.addImport(name, modules[part_index(name)]);
        add_external_imports(part, module, &external);
        modules[index] = module;
        const earlier = modules[0..index];
        // It is only compiled with lsp-kit, and without it the command leaves it out.
        if (external.lsp == null and std.mem.eql(u8, part.name, "lsp_server")) continue;
        test_step.dependOn(add_test(b, part, earlier, &external, target, optimize, test_filters));
        test_safe_step.dependOn(add_test(b, part, earlier, &external, target, .safe, test_filters));
    }

    const exe = add_command(b, modules[part_index("cli")], target, optimize);
    // A game that depends on kreate needs none of its checks, nor what they would fetch.
    if (!b.isRoot()) return;
    const tests: [2]*std.Build.Step = .{ test_step, test_safe_step };
    for (tests, [_]std.builtin.OptimizeMode{ optimize, .safe }) |step, mode| {
        step.dependOn(add_bindings_test(b, exe, &modules, target, mode, test_filters));
    }
    const ci = add_checks(b, exe, &tests, &modules, target, optimize, test_filters);
    add_wasm_steps(b, ci, &modules, &external, target, test_filters);
}

/// The `kreate` command, and the step that runs it.
fn add_command(
    b: *std.Build,
    cli: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    const exe = b.addExecutable(.{
        .name = "kreate",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "cli", .module = cli }},
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the kreate command").dependOn(&run.step);
    return exe;
}

/// A story for `addStory`.
pub const StoryOptions = struct {
    /// The story's folder, which holds its `story.krt`.
    root: std.Build.LazyPath,
    /// For a release build: refuses an event area no data file names (spec §11.4.1), and a
    /// `Host` that lacks an extern (§11.3.3).
    strict: bool = false,
    /// Whether the embedded bundle's entries are deflated (§11.4.8): the game's file is
    /// smaller, and the load takes longer and more memory.
    compress: bool = false,
};

/// The files of a story (spec §3.1) and its catalogs (§10.3): what a change of reruns the
/// steps below.
const story_extensions = [_][]const u8{ ".krt", ".ziggy", ".ziggy-schema", ".po" };

/// For the build.zig of a Zig core that depends on kreate (spec §11.4.2): a module of the
/// story at `options.root`, its bindings with its bundle embedded (`bundle()`), the linked
/// story with its language packs, for `kreate.Bundle.load_trusted`. Both are written by this
/// package's `kreate` into the build cache, and again when a file of the story changes, comes
/// or goes. The core imports kreate through it (`story.kreate`), or as
/// `b.dependency("kreate", .{}).module("kreate")`.
pub fn addStory(b: *std.Build, options: StoryOptions) *std.Build.Module {
    return add_story_from(b, b.dependencyFromBuildZig(@This(), .{}), options);
}

/// `addStory` with this package as `package`: the package at the repository's root finds it
/// among its own dependencies, not among those of the core's.
pub fn add_story_from(
    b: *std.Build,
    package: *std.Build.Dependency,
    options: StoryOptions,
) *std.Build.Module {
    var copied = options;
    copied.root = copy_stories(b, options.root);
    return add_story_module(b, package.artifact("kreate"), package.module("kreate"), copied);
}

/// `folder`'s story files copied to a path named by what they hold: a command that is given
/// the path runs again when any of them changes.
fn copy_stories(b: *std.Build, folder: std.Build.LazyPath) std.Build.LazyPath {
    return b.addWriteFiles().addCopyDirectory(folder, "story", .{
        .include_extensions = &story_extensions,
    });
}

/// The bundle `kreate build` writes of the story at `options.root`, a folder or a script in a
/// copied folder.
fn build_bundle(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    options: StoryOptions,
) std.Build.LazyPath {
    const build_story = b.addRunArtifact(exe);
    build_story.addArg("build");
    if (options.strict) build_story.addArg("--strict");
    if (options.compress) build_story.addArg("--compress");
    build_story.addDirectoryArg(options.root);
    build_story.addArg("-o");
    return build_story.addOutputFileArg("story.kreate.bin");
}

/// The module of the story at `options.root`, as `build_bundle` takes it.
fn add_story_module(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    kreate: *std.Build.Module,
    options: StoryOptions,
) *std.Build.Module {
    const bind = b.addRunArtifact(exe);
    bind.addArgs(&.{ "bind", "--zig" });
    if (options.strict) bind.addArg("--strict");
    bind.addDirectoryArg(options.root);
    bind.addArg("-o");
    const module = b.createModule(.{ .root_source_file = bind.addOutputFileArg("story.zig") });
    module.addImport("kreate", kreate);
    const bundle = build_bundle(b, exe, options);
    module.addAnonymousImport("story_bundle", .{ .root_source_file = bundle });
    return module;
}

/// The samples whose bindings a Zig core can have, and their modules in test/bindings.zig.
const bound_samples = [_]struct { path: []const u8, name: []const u8 }{
    .{ .path = "00_showcase.krt", .name = "00_showcase" },
    .{ .path = "01_last_ferry.krt", .name = "01_last_ferry" },
    .{ .path = "02_market_days/02_market_days.krt", .name = "02_market_days" },
    .{ .path = "03_lighthouse_night/03_lighthouse_night.krt", .name = "03_lighthouse_night" },
    .{ .path = "cabin", .name = "cabin" },
    .{ .path = "stair", .name = "stair" },
    .{ .path = "road", .name = "road" },
    .{ .path = "cardgame-workflow", .name = "cardgame-workflow" },
};

/// test/bindings.zig and test/parity.zig, with a module per sample, as `addStory` makes them,
/// not strict, as their hosts leave externs unbound (test/package's is), and the bundle of
/// `samples/story`, which has no bindings. Every other one is deflated.
fn add_bindings_test(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    modules: *const [parts.len]*std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filters: []const []const u8,
) *std.Build.Step {
    const module = b.createModule(.{
        .root_source_file = b.path("test/bindings.zig"),
        .target = target,
        .optimize = optimize,
    });
    for ([_][]const u8{ "runtime", "compiler", "kreate", "kreate_data" }) |name| {
        module.addImport(name, modules[part_index(name)]);
    }
    const samples = copy_stories(b, b.path("../samples"));
    const kreate = modules[part_index("kreate")];
    for (bound_samples, 0..) |sample, index| {
        const options: StoryOptions = .{
            .root = samples.path(b, sample.path),
            .compress = index % 2 == 1,
        };
        module.addImport(sample.name, add_story_module(b, exe, kreate, options));
    }
    const story: StoryOptions = .{ .root = samples.path(b, "story"), .strict = true };
    module.addAnonymousImport("story", .{ .root_source_file = build_bundle(b, exe, story) });
    const tests = b.addTest(.{ .name = "bindings", .root_module = module, .filters = filters });
    const run = b.addRunArtifact(tests);
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
}

/// The folders and files of the repository that a fetch may keep: more than the `.paths` of
/// the root's build.zig.zon, so that a file missing there is missing in the game too.
const package_folders = [_][]const u8{ "kreate/src", "kreate/test", "kreate/tools" };
const package_files = [_][]const u8{
    "build.zig",
    "build.zig.zon",
    "LICENSE",
    "README.md",
    "kreate/build.zig",
    "kreate/build.zig.zon",
    "kreate/README.md",
};

/// Checks the package at the repository's root as a game gets it: test/package fetches a copy
/// of the repository, builds and plays with what the fetch kept, then builds with
/// `--fork=../kreate`. The game checks that its `kreate` reads no XLIFF and serves no editor, so
/// that no game's build asks for xmlread, lsp-kit or Ziggy: what is fetched can't be checked, as
/// Zig keeps a lazy package that the global cache has beside the others. The copies are in a
/// folder that a build which succeeds deletes.
fn add_package_check(b: *std.Build) *std.Build.Step {
    const work = b.addTempFiles();
    for (package_folders) |path| {
        _ = work.addCopyDirectory(b.path(b.pathJoin(&.{ "..", path })), b.pathJoin(&.{
            "kreate", path,
        }), .{});
    }
    for (package_files) |path| {
        _ = work.addCopyFile(b.path(b.pathJoin(&.{ "..", path })), b.pathJoin(&.{
            "kreate", path,
        }));
    }
    _ = work.addCopyDirectory(b.path("test/package"), "game", .{});
    const stories = [_][2][]const u8{
        .{ "../samples/cardgame-workflow", "game/story" },
        .{ "../samples/cabin", "game/cabin" },
    };
    for (stories) |story| {
        _ = work.addCopyDirectory(b.path(story[0]), story[1], .{
            .include_extensions = &story_extensions,
        });
    }

    const commands = [_][]const []const u8{
        &.{ "fetch", "--save=kreate", "../kreate" },
        &.{ "build", "run" },
        &.{ "build", "run", "--fork=../kreate" },
    };
    var previous: *std.Build.Step = &work.step;
    for (commands) |command| {
        const run = b.addRunFile(.zig_exe);
        run.addArgs(command);
        run.setCwd(work.getDirectory().path(b, "game"));
        // What was fetched goes with the folder; the build cache is the outer build's or, by
        // default, the folder's own.
        run.setEnvironmentVariable("ZIG_LOCAL_PKG_DIR", "zig-pkg");
        run.has_side_effects = true;
        run.step.dependOn(previous);
        previous = &run.step;
    }
    return previous;
}

/// The steps `ci` runs besides the build and the tests: formatting, lint, the package
/// check and the oracle. `exe` is the `kreate` command. Gives the step `ci`.
fn add_checks(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    test_steps: []const *std.Build.Step,
    modules: *const [parts.len]*std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_filters: []const []const u8,
) *std.Build.Step {
    const lint = b.addRunArtifact(b.addExecutable(.{
        .name = "lint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/lint.zig"),
            .target = b.graph.host,
        }),
    }));
    lint.setCwd(b.path("."));
    lint.has_side_effects = true;
    lint.addArgs(&.{ "src", "test", "tools", "build.zig", "../build.zig" });
    b.step("lint", "Check TigerStyle rules").dependOn(&lint.step);

    const fmt = b.addFmt(.{
        .paths = &.{
            b.path("build.zig"),
            b.path("build.zig.zon"),
            b.path("../build.zig"),
            b.path("../build.zig.zon"),
            b.path("src"),
            b.path("test"),
            b.path("tools"),
        },
        .check = true,
    });
    b.step("fmt", "Check that the Zig sources are formatted").dependOn(&fmt.step);

    const languages = b.addRunArtifact(b.addExecutable(.{
        .name = "languages",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/languages.zig"),
            .target = b.graph.host,
        }),
    }));
    languages.setCwd(b.path("."));
    languages.has_side_effects = true;
    languages.addPassthruArgs();
    b.step("languages", "Write the languages' data from CLDR's packages in a folder")
        .dependOn(&languages.step);

    const oracle = b.step("oracle", "Check the parser against tree-sitter-kreate's");
    const compiler = modules[part_index("compiler")];
    if (add_oracle(b, compiler, target, optimize, test_filters)) |oracle_run| {
        oracle.dependOn(oracle_run);
    }

    const package = b.step("package", "Fetch, build and fork the repository as a game does");
    package.dependOn(add_package_check(b));

    const ci = b.step(
        "ci",
        "Run formatting, lint, the build, every test, the package check and the oracle",
    );
    ci.dependOn(&fmt.step);
    ci.dependOn(add_story_fmt(b, exe));
    ci.dependOn(&lint.step);
    ci.dependOn(b.getInstallStep());
    for (test_steps) |test_step| ci.dependOn(test_step);
    ci.dependOn(oracle);
    ci.dependOn(package);
    return ci;
}

/// Checks that the samples are in the layout of `kreate fmt`. The tests' own stories aren't:
/// some are broken and some laid out otherwise, on purpose. The spec's examples are checked
/// by tree-sitter-kreate's check-spec.
fn add_story_fmt(b: *std.Build, exe: *std.Build.Step.Compile) *std.Build.Step {
    const story_fmt = b.addRunArtifact(exe);
    story_fmt.addArgs(&.{ "fmt", "--check" });
    story_fmt.setCwd(b.path("../samples"));
    story_fmt.has_side_effects = true;
    const step = b.step("story-fmt", "Check that the samples are formatted");
    step.dependOn(&story_fmt.step);
    return step;
}

/// The differential oracle (test/oracle.zig): the compiler's parser and tree-sitter-kreate's
/// grammar, with the tree-sitter runtime, read the same inputs and must agree. Null while the
/// lazy dependencies are being fetched (the build runs again once they are).
fn add_oracle(
    b: *std.Build,
    compiler: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filters: []const []const u8,
) ?*std.Build.Step {
    const options = .{ .target = target, .optimize = optimize };
    const grammar = b.lazyDependency("tree_sitter_kreate", options) orelse return null;
    const runtime = b.lazyDependency("tree_sitter", options) orelse return null;
    const module = b.createModule(.{
        .root_source_file = b.path("test/oracle.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addImport("compiler", compiler);
    module.addImport("tree-sitter-kreate", grammar.module("tree-sitter-kreate"));
    module.linkLibrary(runtime.artifact("tree-sitter"));
    const tests = b.addTest(.{ .name = "oracle", .root_module = module, .filters = filters });
    const run = b.addRunArtifact(tests);
    // The oracle reads ../samples, ../design/spec.md and tree-sitter-kreate's test corpus.
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
}

/// More than the server for WASI is, which an editor loads at its start.
const wasm_bytes_max = 12 * 1024 * 1024;

fn add_wasm_steps(
    b: *std.Build,
    ci: *std.Build.Step,
    modules: *const [parts.len]*std.Build.Module,
    external: *const External,
    target: std.Build.ResolvedTarget,
    filters: []const []const u8,
) void {
    const wasm = b.step("wasm", "Build the language server for WASI");
    const wasm_test = b.step("wasm-test", "Play the server's transcripts to it in wasmtime");
    const server = add_wasm_server(b, .safe) orelse return;
    wasm.dependOn(&b.addInstallArtifact(server, .{}).step);
    const size = b.addCheckFile(server.getEmittedBin(), .{ .max_bytes = wasm_bytes_max });
    size.setName("size of kreate.wasm");
    wasm.dependOn(&size.step);
    // The transcripts have a job of their own (kreate.yml), as they need wasmtime.
    ci.dependOn(&size.step);
    wasm_test.dependOn(add_wasm_test(b, server, modules, external, target, filters));
}

/// The language server as WebAssembly for WASI (spec §11.5.10), of modules of its own, as
/// lsp-kit's is made for a target. Null while a lazy dependency is being fetched.
fn add_wasm_server(b: *std.Build, optimize: std.builtin.OptimizeMode) ?*std.Build.Step.Compile {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .wasi });
    const features: Features = .{
        .reads_xliff = false,
        .serves_editors = true,
        .has_tutorial = false,
    };
    const external = external_modules(b, target, optimize, features) orelse return null;
    var modules: [parts.len]*std.Build.Module = undefined;
    const count = part_index("lsp_server") + 1;
    for (parts[0..count], modules[0..count]) |part, *module| {
        module.* = b.createModule(.{ .root_source_file = b.path(part.root) });
        for (part.imports) |name| module.*.addImport(name, modules[part_index(name)]);
        add_external_imports(part, module.*, &external);
    }
    return b.addExecutable(.{
        .name = "kreate",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lsp_wasi.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "lsp_server", .module = modules[count - 1] }},
        }),
    });
}

/// The transcripts of test/lsp, played to `server` in the `wasmtime` on the PATH.
fn add_wasm_test(
    b: *std.Build,
    server: *std.Build.Step.Compile,
    modules: *const [parts.len]*std.Build.Module,
    external: *const External,
    target: std.Build.ResolvedTarget,
    filters: []const []const u8,
) *std.Build.Step {
    const wasmtime = b.findProgramLazy(.{ .names = &.{"wasmtime"} });
    // Compiled once, not at each start.
    const compile = b.addRunFile(wasmtime);
    compile.addArg("compile");
    compile.addArtifactArg(server);
    compile.addArg("-o");
    const programs = b.addOptions();
    programs.addOptionPath("wasmtime", wasmtime);
    programs.addOptionPath("server", compile.addOutputFileArg("kreate.cwasm"));
    const module = b.createModule(.{
        .root_source_file = b.path("src/lsp/wasi_test.zig"),
        .target = target,
        .optimize = .safe,
    });
    const part = parts[part_index("lsp_server")];
    for (part.imports) |name| module.addImport(name, modules[part_index(name)]);
    add_external_imports(part, module, external);
    module.addOptions("programs", programs);
    const tests = b.addTest(.{ .name = "wasi", .root_module = module, .filters = filters });
    const run = b.addRunArtifact(tests);
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
}

fn part_index(name: []const u8) usize {
    for (parts, 0..) |part, index| {
        if (std.mem.eql(u8, part.name, name)) return index;
    }
    std.debug.panic("no part named {s}", .{name});
}

/// What parts import from outside the package.
const External = struct {
    nightwatch: *std.Build.Module,
    /// xmlread's module, if the command reads XLIFF.
    xml: ?*std.Build.Module,
    /// lsp-kit's module, if the command is a language server too.
    lsp: ?*std.Build.Module,
    /// Ziggy's module, for the language server too.
    ziggy: ?*std.Build.Module,
    /// The tutorial's files, if the command embeds them.
    kreatelings: ?*std.Build.Module,
    /// Says whether it does, and is.
    cli_options: *std.Build.Module,
};

/// What the command has that a game's doesn't need.
const Features = struct {
    reads_xliff: bool,
    serves_editors: bool,
    has_tutorial: bool,
};

/// Null while a lazy dependency is being fetched.
fn external_modules(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    features: Features,
) ?External {
    const options = b.addOptions();
    options.addOption(bool, "reads_xliff", features.reads_xliff);
    options.addOption(bool, "serves_editors", features.serves_editors);
    options.addOption(bool, "has_tutorial", features.has_tutorial);
    const serves_editors = features.serves_editors;
    const kreatelings = if (features.has_tutorial)
        kreatelings_module(b) orelse return null
    else
        null;
    return .{
        .nightwatch = nightwatch_module(b),
        .xml = if (features.reads_xliff) xml_module(b) orelse return null else null,
        .lsp = if (serves_editors) lsp_module(b, target, optimize) orelse return null else null,
        .ziggy = if (serves_editors) ziggy_module(b, optimize) orelse return null else null,
        .kreatelings = kreatelings,
        .cli_options = options.createModule(),
    };
}

/// The tutorial's files (../kreatelings-tutorial, build.zig.zon), a path dependency that the
/// repository's package leaves out: a game never asks for it.
fn kreatelings_module(b: *std.Build) ?*std.Build.Module {
    const dependency = b.lazyDependency("kreatelings", .{}) orelse return null;
    return dependency.module("kreatelings");
}

/// lsp-kit (build.zig.zon). Its build makes the protocol's types from their specification.
/// Its module has a mode of its own, which would be Debug.
fn lsp_module(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) ?*std.Build.Module {
    const options = .{ .target = target, .optimize = optimize };
    const dependency = b.lazyDependency("lsp_kit", options) orelse return null;
    return dependency.module("lsp");
}

/// Ziggy's module (build.zig.zon), which has no target of its own, but a module with a mode.
/// Without its tools, whose packages are fetched otherwise.
fn ziggy_module(b: *std.Build, optimize: std.builtin.OptimizeMode) ?*std.Build.Module {
    const options = .{ .optimize = optimize, .tools = false };
    const dependency = b.lazyDependency("ziggy", options) orelse return null;
    return dependency.module("ziggy");
}

/// xmlread (build.zig.zon), without a target, as nightwatch below.
fn xml_module(b: *std.Build) ?*std.Build.Module {
    const dependency = b.lazyDependency("xmlread", .{}) orelse return null;
    return b.createModule(.{ .root_source_file = dependency.path("src/root.zig") });
}

/// nightwatch (build.zig.zon), the file events of `kreate.Watcher`. It is made from the
/// dependency's root file without a target, as the parts are, so it takes the target of the
/// program that imports it: the dependency's own module is built for its build's target. Its
/// `build_options` are kreate's: no FSEvents on macOS, which needs Xcode's frameworks.
fn nightwatch_module(b: *std.Build) *std.Build.Module {
    const dependency = b.dependency("nightwatch", .{});
    const options = b.addOptions();
    options.addOption(bool, "macos_fsevents", false);
    const module = b.createModule(.{ .root_source_file = dependency.path("src/nightwatch.zig") });
    module.addImport("build_options", options.createModule());
    return module;
}

/// The imports of a part from outside the package: nightwatch for `kreate`'s watcher, and
/// xmlread for the command's import, and lsp-kit and Ziggy for its language server.
fn add_external_imports(part: Part, module: *std.Build.Module, external: *const External) void {
    if (std.mem.eql(u8, part.name, "kreate")) {
        module.addImport("nightwatch", external.nightwatch);
    }
    if (std.mem.eql(u8, part.name, "lsp_server")) {
        if (external.lsp) |lsp| module.addImport("lsp", lsp);
        if (external.ziggy) |ziggy| module.addImport("ziggy", ziggy);
    }
    if (std.mem.eql(u8, part.name, "cli")) {
        module.addImport("cli_options", external.cli_options);
        if (external.xml) |xml| module.addImport("xml", xml);
        if (external.kreatelings) |lessons| module.addImport("kreatelings", lessons);
    }
}

/// The tests of one part, with the parts before it importable by name.
fn add_test(
    b: *std.Build,
    part: Part,
    earlier: []const *std.Build.Module,
    external: *const External,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filters: []const []const u8,
) *std.Build.Step {
    const module = b.createModule(.{
        .root_source_file = b.path(part.root),
        .target = target,
        .optimize = optimize,
    });
    for (part.imports) |name| {
        for (parts[0..earlier.len], earlier) |other, other_module| {
            if (std.mem.eql(u8, other.name, name)) module.addImport(name, other_module);
        }
    }
    add_external_imports(part, module, external);
    const tests = b.addTest(.{ .name = part.name, .root_module = module, .filters = filters });
    const run = b.addRunArtifact(tests);
    // Tests read the repository's samples/, which the build cache doesn't track.
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return &run.step;
}
