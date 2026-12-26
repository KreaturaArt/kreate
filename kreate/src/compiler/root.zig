//! kreate's compiler: imports a story's files and links them (spec §13.2). So far the front
//! end's tokenizer (M1.2).

const core = @import("core");
const kreate_data = @import("kreate_data");

pub const tokenizer = @import("tokenizer.zig");

comptime {
    _ = core.limits;
    _ = kreate_data;
}

test {
    _ = tokenizer;
    _ = @import("tokenizer_test.zig");
}
