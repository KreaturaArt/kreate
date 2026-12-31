//! The server's memory (budget.zig), from the system's pages: a block for each story, as a
//! system may refuse one for them all, and one for the rest. It isn't filled, as an allocation
//! is in a debug build, so a page of it is used only once something is written there.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const compiler = @import("compiler");
const limits = @import("limits.zig");
const budget_module = @import("budget.zig");

const Block = budget_module.Block;
const Budget = budget_module.Budget;

const is_wasm = builtin.cpu.arch.isWasm();
const alignment = std.mem.Alignment.fromByteUnits(compiler.memory_carver.alignment_max);

pub const Reserved = struct {
    shared: Block,
    stories: [limits.stories_max]Block,

    pub fn init(story_mebibytes: u32) error{OutOfMemory}!Reserved {
        assert(story_mebibytes >= limits.story_mebibytes_min);
        assert(story_mebibytes <= limits.story_mebibytes_max);
        var reserved: Reserved = .{ .shared = &.{}, .stories = @splat(&.{}) };
        errdefer reserved.deinit();
        reserved.shared = try reserve(Budget.shared_bytes());
        for (&reserved.stories) |*story| {
            story.* = try reserve(@as(u64, story_mebibytes) * 1024 * 1024);
        }
        return reserved;
    }

    pub fn deinit(reserved: *Reserved) void {
        // WebAssembly's memory only grows.
        if (is_wasm) return;
        const pages = std.heap.page_allocator;
        for (reserved.stories ++ .{reserved.shared}) |block| {
            if (block.len > 0) pages.rawFree(block, alignment, @returnAddress());
        }
        reserved.* = undefined;
    }

    pub fn budget(reserved: *const Reserved) Budget {
        return .init(reserved.shared, reserved.stories);
    }

    fn reserve(bytes: u64) error{OutOfMemory}!Block {
        assert(bytes > 0);
        const len = std.math.cast(usize, bytes) orelse return error.OutOfMemory;
        if (is_wasm) return grow(len);
        const pages = std.heap.page_allocator;
        const memory = pages.rawAlloc(len, alignment, @returnAddress()) orelse
            return error.OutOfMemory;
        return @alignCast(memory[0..len]);
    }

    /// New memory of WebAssembly's, which zig's allocator would round up to a power of two.
    fn grow(len: usize) error{OutOfMemory}!Block {
        const page_bytes = std.wasm.page_size;
        comptime assert(page_bytes % alignment.toByteUnits() == 0);
        const page = @wasmMemoryGrow(0, std.math.divCeil(usize, len, page_bytes) catch unreachable);
        if (page < 0) return error.OutOfMemory;
        const memory: [*]align(alignment.toByteUnits()) u8 =
            @ptrFromInt(@as(usize, @intCast(page)) * page_bytes);
        return memory[0..len];
    }
};
