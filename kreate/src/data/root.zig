//! `kreate_data`: kreate's own Ziggy reader (spec §3.6, §11.3.4). It decodes one document into
//! a Zig type the caller declares and checks it against its schema, with no story.

const core = @import("core");

comptime {
    _ = core.limits;
}
