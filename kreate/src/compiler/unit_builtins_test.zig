//! unit_builtins.zig's tests; test/resilience/builtins.krt holds a case of each rule.

const std = @import("std");
const testing = std.testing;
const build_testing = @import("unit_build_testing.zig");
const unit_builtins = @import("unit_builtins.zig");
const expect_diagnostics = build_testing.expect_diagnostics;

test "each class of built-in where it stands gives no diagnostic" {
    try expect_diagnostics(
        \\var a = @times(x) + @max(1, 2)
        \\routine r
        \\    @seed_random(2)
        \\    @stopping: | a
        \\    else: | b
        \\end routine
        \\extern routine w @wait
        \\area p @shuffle
        \\    cue c
        \\        | {@pause(1)} {@em: e} {@plural(a): one / many} {@turns()} {@cycle: a / b}
        \\        @seed_random(1)
        \\        if a: @reset(t)
        \\        if @times(c): @reset(t)
        \\    end cue
        \\end area
        \\area q @event
        \\end area
        \\area s bark @shuffle
        \\end area
        \\
    , "");
}

test "an unknown built-in's long name is cut" {
    var source_buffer: [256]u8 = undefined;
    var source: std.Io.Writer = .fixed(&source_buffer);
    try source.writeAll("var a = @");
    for (0..100) |_| try source.writeAll("x");
    try source.writeAll("()\n");
    var expected_buffer: [256]u8 = undefined;
    var expected: std.Io.Writer = .fixed(&expected_buffer);
    try expected.writeAll("a.krt:1:9: '@");
    for (0..60) |_| try expected.writeAll("x");
    try expected.writeAll("...' is no built-in\n");
    try expect_diagnostics(source.buffered(), expected.buffered());
    try testing.expect(unit_builtins.classes.get("@times").? == .value);
}
