//! The `kreate` command (spec §11.4): the process's arguments, streams and file system,
//! handed to `cli`.

const std = @import("std");
const cli = @import("cli");

/// `kreate fmt *.krt` in a large folder is the longest command line there should be.
const arguments_max = 1024;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    std.debug.assert(arguments.len >= 1);
    var out_buffer: [4096]u8 = undefined;
    var err_buffer: [4096]u8 = undefined;
    // Streaming: both may be one file, and neither may write over what the other wrote.
    var out_writer = std.Io.File.stdout().writerStreaming(init.io, &out_buffer);
    var err_writer = std.Io.File.stderr().writerStreaming(init.io, &err_buffer);
    // Longer than any console command.
    var in_buffer: [8192]u8 = undefined;
    const in = std.Io.File.stdin();
    var in_reader = in.readerStreaming(init.io, &in_buffer);
    const context: cli.Context = .{
        .io = init.io,
        .arena = arena,
        .gpa = init.gpa,
        .cwd = std.Io.Dir.cwd(),
        .out = &out_writer.interface,
        .err = &err_writer.interface,
        .in = &in_reader.interface,
        .in_is_terminal = in.isTty(init.io) catch false,
    };
    // The arguments are sentinel-terminated: the commands take plain slices.
    var plain: [arguments_max][]const u8 = undefined;
    if (arguments.len - 1 > plain.len) {
        try context.err.writeAll("kreate: too many arguments\n");
        try context.err.flush();
        std.process.exit(@backingInt(cli.Status.usage));
    }
    for (arguments[1..], 0..) |argument, index| plain[index] = argument;
    const status = cli.run(&context, plain[0 .. arguments.len - 1]);
    try context.out.flush();
    try context.err.flush();
    std.process.exit(@backingInt(status));
}
