//! The expressions that the player asks of the story that plays (spec §11.4.6): what its extern
//! functions without inputs give. They are linked once for each link of the story's.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const Link = @import("stage.zig").Link;

const Expressions = kreate.expressions.Expressions;
const Story = kreate.Story;
const Writer = std.Io.Writer;
const none = kreate.expressions.none;

/// It must stay where it is.
pub const Asks = struct {
    expressions: Expressions,
    /// Of the link that the expressions are linked beside, or null.
    number: ?u64,
    /// The record of the function that each expression reads.
    functions: [kreate.expressions.count_max]u32,
    functions_count: u32,

    /// The memory isn't filled.
    pub fn init(asks: *Asks) void {
        asks.expressions = .init(std.heap.page_allocator);
        asks.forget();
    }

    pub fn deinit(asks: *Asks) void {
        asks.expressions.deinit();
    }

    /// The link is gone, or another one.
    pub fn forget(asks: *Asks) void {
        asks.number = null;
        asks.functions_count = 0;
    }

    /// Links what is asked beside `link`, whose story `story` is, unless it is.
    pub fn prepare(asks: *Asks, link: *const Link, story: *const Story) void {
        if (asks.number == link.number) return;
        asks.forget();
        var texts: [kreate.expressions.count_max][]const u8 = undefined;
        for (link.facts) |*fact| {
            if (fact.kind != .function or asks.functions_count == texts.len) continue;
            texts[asks.functions_count] = fact.path;
            asks.functions[asks.functions_count] = fact.record;
            asks.functions_count += 1;
        }
        const imported = link.linking.imported;
        const asked = texts[0..asks.functions_count];
        // Without the memory for it they have no values.
        asks.expressions.link(story, imported, none, asked) catch return asks.forget();
        asks.number = link.number;
    }

    /// What the extern function of this record gives now, or nothing where that isn't known.
    pub fn write_function(
        asks: *Asks,
        out: *Writer,
        function: u32,
        story: *const Story,
    ) Writer.Error!void {
        const functions = asks.functions[0..asks.functions_count];
        const index = std.mem.indexOfScalar(u32, functions, function) orelse return;
        try asks.write(out, @intCast(index), story);
    }

    fn write(asks: *Asks, out: *Writer, index: u32, story: *const Story) Writer.Error!void {
        if (asks.expressions.refusal(index)) |refusal| return out.writeAll(refusal.message);
        var heap = asks.expressions.fresh_heap();
        if (asks.expressions.value(story, index, &heap)) |value| {
            try kreate.expressions.write_value(story, out, value, &heap);
        } else |failure| {
            try out.writeAll(kreate.expressions.failure_text(failure));
        }
    }
};
