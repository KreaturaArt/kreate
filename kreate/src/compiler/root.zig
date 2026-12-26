//! kreate's compiler: imports a story's files and links them (spec §13.2). A stub until M2.

const core = @import("core");
const kreate_data = @import("kreate_data");

comptime {
    _ = core.limits;
    _ = kreate_data;
}
