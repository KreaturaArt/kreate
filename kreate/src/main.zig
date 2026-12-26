//! The `kreate` command (spec §11.4). A stub: its commands arrive with the compiler (M2, M3).

const std = @import("std");
const compiler = @import("compiler");
const runtime = @import("runtime");

pub fn main(init: std.process.Init) !void {
    comptime {
        _ = compiler;
        _ = runtime;
    }
    var buffer: [256]u8 = undefined;
    var file_writer = std.Io.File.stderr().writer(init.io, &buffer);
    const writer = &file_writer.interface;
    try writer.writeAll("kreate: no commands yet (spec §11.4)\n");
    try writer.flush();
    std.process.exit(2);
}
