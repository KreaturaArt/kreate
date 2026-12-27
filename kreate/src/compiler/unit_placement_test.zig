//! unit_placement.zig's tests for the rules the unit's path decides; the others each have a
//! case in test/resilience/placement.krt.

const build_testing = @import("unit_build_testing.zig");
const expect_diagnostics_at = build_testing.expect_diagnostics_at;

test "story tags and notes stand at the top of story.krt, and of no file in a subfolder" {
    const source = "# title: The Market\n/// A note.\nvar coins = 1\n";
    try expect_diagnostics_at("story.krt", source, "");
    // At the root, a file other than story.krt may be a single-file story: the linker's.
    try expect_diagnostics_at("ferry.krt", source, "");
    try expect_diagnostics_at("market/market.krt", source, "market/market.krt:1:1: story " ++
        "tags and notes stand at the top of 'story.krt' only\n");
    try expect_diagnostics_at("market/market.krt", "/// A note.\nvar coins = 1\n",
        \\market/market.krt:1:1: story tags and notes stand at the top of 'story.krt' only
        \\
    );
}

test "a @reset of a folder it is written in" {
    const source =
        \\area pier
        \\    cue a
        \\        @reset(market)
        \\        @reset(square)
        \\        @reset(market.square)
        \\        @reset(market.square.stall)
        \\        @reset(fair, harbour.square)
        \\    end cue
        \\end area
        \\
    ;
    try expect_diagnostics_at("market/square/stall.krt", source,
        \\market/square/stall.krt:3:16: '@reset' can't name a folder it is written in
        \\market/square/stall.krt:4:16: '@reset' can't name a folder it is written in
        \\market/square/stall.krt:5:16: '@reset' can't name a folder it is written in
        \\
    );
    // At the root, naming the root is the linker's.
    try expect_diagnostics_at("story.krt", source, "");
}
