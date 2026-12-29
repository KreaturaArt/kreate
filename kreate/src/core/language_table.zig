//! The languages' data, from the Unicode CLDR 49.1.0. Written by tools/languages.zig
//! (`zig build languages -- DIR`); never edit it.
//!
//! CLDR's licence, for this file and language_samples.txt:

// UNICODE LICENSE V3
//
// COPYRIGHT AND PERMISSION NOTICE
//
// Copyright © 2001–2026 Unicode, Inc.
//
// NOTICE TO USER: Carefully read the following legal agreement. BY
// DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
// SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
// TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
// DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.
//
// Permission is hereby granted, free of charge, to any person obtaining a
// copy of data files and any associated documentation (the "Data Files") or
// software and any associated documentation (the "Software") to deal in the
// Data Files or Software without restriction, including without limitation
// the rights to use, copy, modify, merge, publish, distribute, and/or sell
// copies of the Data Files or Software, and to permit persons to whom the
// Data Files or Software are furnished to do so, provided that either (a)
// this copyright and permission notice appear with all copies of the Data
// Files or Software, or (b) this copyright and permission notice appear in
// associated Documentation.
//
// THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
// KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
// MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
// THIRD PARTY RIGHTS.
//
// IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
// BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
// OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
// WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
// ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
// FILES OR SOFTWARE.
//
// Except as contained in this notice, the name of a copyright holder shall
// not be used in advertising or otherwise to promote the sale, use or other
// dealings in these Data Files or Software without prior written
// authorization of the copyright holder.
//
// SPDX-License-Identifier: Unicode-3.0

const languages = @import("languages.zig");
const Plurals = languages.Plurals;
const Row = languages.Row;
const row = languages.row;

/// Each distinct set of plural rules, as CLDR writes them; the category `other` has none.
pub const plurals = [_]Plurals{
    // 0
    .{
        .one = "n = 1",
    },
    // 1
    .{
        .one = "n = 0..1",
    },
    // 2
    .{
        .one = "i = 0 or n = 1",
    },
    // 3
    .{
        .zero = "n = 0",
        .one = "n = 1",
        .two = "n = 2",
        .few = "n % 100 = 3..10",
        .many = "n % 100 = 11..99",
    },
    // 4
    .{
        .one = "i = 1 and v = 0",
    },
    // 5
    .{
        .one = "n % 10 = 1 and n % 100 != 11",
        .few = "n % 10 = 2..4 and n % 100 != 12..14",
        .many = "n % 10 = 0 or n % 10 = 5..9 or n % 100 = 11..14",
    },
    // 6
    .{
        .zero = "n = 0",
        .one = "n = 1",
    },
    // 7
    .{},
    // 8
    .{
        .one = "n % 10 = 1 and n % 100 != 11,71,91",
        .two = "n % 10 = 2 and n % 100 != 12,72,92",
        .few = "n % 10 = 3..4,9 and n % 100 != 10..19,70..79,90..99",
        .many = "n != 0 and n % 1000000 = 0",
    },
    // 9
    .{
        .one = "v = 0 and i % 10 = 1 and i % 100 != 11 or f % 10 = 1 and f % 100 != 11",
        .few = "v = 0 and i % 10 = 2..4 and i % 100 != 12..14 or " ++
            "f % 10 = 2..4 and f % 100 != 12..14",
    },
    // 10
    .{
        .one = "i = 1 and v = 0",
        .many = "e = 0 and i != 0 and i % 1000000 = 0 and v = 0 or e != 0..5",
    },
    // 11
    .{
        .one = "v = 0 and i = 1,2,3 or v = 0 and i % 10 != 4,6,9 or v != 0 and f % 10 != 4,6,9",
    },
    // 12
    .{
        .one = "i = 1 and v = 0",
        .few = "i = 2..4 and v = 0",
        .many = "v != 0",
    },
    // 13
    .{
        .zero = "n = 0",
        .one = "n = 1",
        .two = "n = 2",
        .few = "n = 3",
        .many = "n = 6",
    },
    // 14
    .{
        .one = "n = 1 or t != 0 and i = 0,1",
    },
    // 15
    .{
        .one = "v = 0 and i % 100 = 1 or f % 100 = 1",
        .two = "v = 0 and i % 100 = 2 or f % 100 = 2",
        .few = "v = 0 and i % 100 = 3..4 or f % 100 = 3..4",
    },
    // 16
    .{
        .one = "n = 1",
        .many = "e = 0 and i != 0 and i % 1000000 = 0 and v = 0 or e != 0..5",
    },
    // 17
    .{
        .one = "i = 0,1",
    },
    // 18
    .{
        .one = "i = 0..1",
        .many = "e = 0 and i != 0 and i % 1000000 = 0 and v = 0 or e != 0..5",
    },
    // 19
    .{
        .one = "n = 1",
        .two = "n = 2",
        .few = "n = 3..6",
        .many = "n = 7..10",
    },
    // 20
    .{
        .one = "n = 1,11",
        .two = "n = 2,12",
        .few = "n = 3..10,13..19",
    },
    // 21
    .{
        .one = "v = 0 and i % 10 = 1",
        .two = "v = 0 and i % 10 = 2",
        .few = "v = 0 and i % 100 = 0,20,40,60,80",
        .many = "v != 0",
    },
    // 22
    .{
        .one = "i = 1 and v = 0 or i = 0 and v != 0",
        .two = "i = 2 and v = 0",
    },
    // 23
    .{
        .one = "t = 0 and i % 10 = 1 and i % 100 != 11 or t % 10 = 1 and t % 100 != 11",
    },
    // 24
    .{
        .zero = "n = 0",
        .one = "n = 1",
        .two = "n % 100 = 2,22,42,62,82 or " ++
            "n % 1000 = 0 and n % 100000 = 1000..20000,40000,60000,80000 or " ++
            "n != 0 and n % 1000000 = 100000",
        .few = "n % 100 = 3,23,43,63,83",
        .many = "n != 1 and n % 100 = 1,21,41,61,81",
    },
    // 25
    .{
        .zero = "n = 0",
        .one = "i = 0,1 and n != 0",
    },
    // 26
    .{
        .one = "n % 10 = 1 and n % 100 != 11..19",
        .few = "n % 10 = 2..9 and n % 100 != 11..19",
        .many = "f != 0",
    },
    // 27
    .{
        .zero = "n % 10 = 0 or n % 100 = 11..19 or v = 2 and f % 100 = 11..19",
        .one = "n % 10 = 1 and n % 100 != 11 or v = 2 and f % 10 = 1 and f % 100 != 11 or " ++
            "v != 2 and f % 10 = 1",
    },
    // 28
    .{
        .one = "v = 0 and i % 10 = 1 and i % 100 != 11 or f % 10 = 1 and f % 100 != 11",
    },
    // 29
    .{
        .one = "n = 1",
        .two = "n = 2",
        .few = "n = 0 or n % 100 = 3..10",
        .many = "n % 100 = 11..19",
    },
    // 30
    .{
        .one = "n = 1",
        .two = "n = 2",
    },
    // 31
    .{
        .one = "i = 1 and v = 0",
        .few = "v = 0 and i % 10 = 2..4 and i % 100 != 12..14",
        .many = "v = 0 and i != 1 and i % 10 = 0..1 or v = 0 and i % 10 = 5..9 or " ++
            "v = 0 and i % 100 = 12..14",
    },
    // 32
    .{
        .one = "i = 1 and v = 0",
        .few = "v != 0 or n = 0 or n != 1 and n % 100 = 1..19",
    },
    // 33
    .{
        .one = "v = 0 and i % 10 = 1 and i % 100 != 11",
        .few = "v = 0 and i % 10 = 2..4 and i % 100 != 12..14",
        .many = "v = 0 and i % 10 = 0 or v = 0 and i % 10 = 5..9 or v = 0 and i % 100 = 11..14",
    },
    // 34
    .{
        .one = "i = 0 or n = 1",
        .few = "n = 2..10",
    },
    // 35
    .{
        .one = "n = 0,1 or i = 0 and f = 1",
    },
    // 36
    .{
        .one = "v = 0 and i % 100 = 1",
        .two = "v = 0 and i % 100 = 2",
        .few = "v = 0 and i % 100 = 3..4 or v != 0",
    },
    // 37
    .{
        .one = "n = 0..1 or n = 11..99",
    },
};

/// Every language, sorted by its code's bytes.
pub const rows = [_]Row{
    row("af", 0, ",", ", ", .left_to_right),
    row("ak", 1, ".", ", ", .left_to_right),
    row("am", 2, ".", "\u{1363} ", .left_to_right),
    row("ar", 3, ".", " \u{648}", .right_to_left),
    row("ar_DZ", 3, ",", " \u{648}", .right_to_left),
    row("ar_LB", 3, ",", " \u{648}", .right_to_left),
    row("ar_LY", 3, ",", " \u{648}", .right_to_left),
    row("ar_MA", 3, ",", " \u{648}", .right_to_left),
    row("ar_MR", 3, ",", " \u{648}", .right_to_left),
    row("ar_TN", 3, ",", " \u{648}", .right_to_left),
    row("as", 2, ".", ", ", .left_to_right),
    row("asa", 0, ".", ", ", .left_to_right),
    row("ast", 4, ",", ", ", .left_to_right),
    row("az", 0, ",", ", ", .left_to_right),
    row("be", 5, ",", ", ", .left_to_right),
    row("bem", 0, ".", ", ", .left_to_right),
    row("bez", 0, ".", ", ", .left_to_right),
    row("bg", 0, ",", ", ", .left_to_right),
    row("bho", 1, ".", ", ", .left_to_right),
    row("blo", 6, ",", ", ", .left_to_right),
    row("bm", 7, ".", ", ", .left_to_right),
    row("bn", 2, ".", ", ", .left_to_right),
    row("bo", 7, ".", ", ", .left_to_right),
    row("br", 8, ",", ", ", .left_to_right),
    row("brx", 0, ".", ", ", .left_to_right),
    row("bs", 9, ",", ", ", .left_to_right),
    row("ca", 10, ",", ", ", .left_to_right),
    row("ce", 0, ".", ", ", .left_to_right),
    row("ceb", 11, ".", ", ", .left_to_right),
    row("cgg", 0, ".", ", ", .left_to_right),
    row("chr", 0, ".", ", ", .left_to_right),
    row("ckb", 0, ".", ", ", .right_to_left),
    row("cs", 12, ",", ", ", .left_to_right),
    row("csw", 1, ".", ", ", .left_to_right),
    row("cv", 6, ",", ", ", .left_to_right),
    row("cy", 13, ".", ", ", .left_to_right),
    row("da", 14, ",", ", ", .left_to_right),
    row("de", 4, ",", ", ", .left_to_right),
    row("de_CH", 4, ".", ", ", .left_to_right),
    row("de_LI", 4, ".", ", ", .left_to_right),
    row("doi", 2, ".", ", ", .left_to_right),
    row("dsb", 15, ",", ", ", .left_to_right),
    row("dz", 7, ".", " \u{f51}\u{f44}\u{f0b} ", .left_to_right),
    row("ee", 0, ".", ", ", .left_to_right),
    row("el", 0, ",", ", ", .left_to_right),
    row("en", 4, ".", ", ", .left_to_right),
    row("en_AT", 4, ",", ", ", .left_to_right),
    row("en_BE", 4, ",", ", ", .left_to_right),
    row("en_CZ", 4, ",", ", ", .left_to_right),
    row("en_DE", 4, ",", ", ", .left_to_right),
    row("en_DK", 4, ",", ", ", .left_to_right),
    row("en_EE", 4, ",", ", ", .left_to_right),
    row("en_ES", 4, ",", ", ", .left_to_right),
    row("en_FI", 4, ",", ", ", .left_to_right),
    row("en_FR", 4, ",", ", ", .left_to_right),
    row("en_GE", 4, ",", ", ", .left_to_right),
    row("en_HU", 4, ",", ", ", .left_to_right),
    row("en_ID", 4, ",", ", ", .left_to_right),
    row("en_IT", 4, ",", ", ", .left_to_right),
    row("en_LT", 4, ",", ", ", .left_to_right),
    row("en_LV", 4, ",", ", ", .left_to_right),
    row("en_NL", 4, ",", ", ", .left_to_right),
    row("en_NO", 4, ",", ", ", .left_to_right),
    row("en_PL", 4, ",", ", ", .left_to_right),
    row("en_PT", 4, ",", ", ", .left_to_right),
    row("en_RO", 4, ",", ", ", .left_to_right),
    row("en_SE", 4, ",", ", ", .left_to_right),
    row("en_SI", 4, ",", ", ", .left_to_right),
    row("en_SK", 4, ",", ", ", .left_to_right),
    row("en_UA", 4, ",", ", ", .left_to_right),
    row("en_ZA", 4, ",", ", ", .left_to_right),
    row("eo", 0, ",", ", ", .left_to_right),
    row("es", 16, ",", ", ", .left_to_right),
    row("es_419", 16, ".", ", ", .left_to_right),
    row("es_BR", 16, ".", ", ", .left_to_right),
    row("es_BZ", 16, ".", ", ", .left_to_right),
    row("es_CU", 16, ".", ", ", .left_to_right),
    row("es_DO", 16, ".", ", ", .left_to_right),
    row("es_GT", 16, ".", ", ", .left_to_right),
    row("es_HN", 16, ".", ", ", .left_to_right),
    row("es_MX", 16, ".", ", ", .left_to_right),
    row("es_NI", 16, ".", ", ", .left_to_right),
    row("es_PA", 16, ".", ", ", .left_to_right),
    row("es_PE", 16, ".", ", ", .left_to_right),
    row("es_PR", 16, ".", ", ", .left_to_right),
    row("es_SV", 16, ".", ", ", .left_to_right),
    row("es_US", 16, ".", ", ", .left_to_right),
    row("et", 4, ",", ", ", .left_to_right),
    row("eu", 0, ",", ", ", .left_to_right),
    row("fa", 2, ".", "\u{60c}\u{200f} ", .right_to_left),
    row("ff", 17, ",", ", ", .left_to_right),
    row("ff_Adlm", 17, ".", "\u{2e41} ", .right_to_left),
    row("fi", 4, ",", ", ", .left_to_right),
    row("fil", 11, ".", ", ", .left_to_right),
    row("fo", 0, ",", ", ", .left_to_right),
    row("fr", 18, ",", ", ", .left_to_right),
    row("fr_RW", 18, ".", ", ", .left_to_right),
    row("fur", 0, ",", ", ", .left_to_right),
    row("fy", 4, ",", ", ", .left_to_right),
    row("ga", 19, ".", ", ", .left_to_right),
    row("gd", 20, ".", ", ", .left_to_right),
    row("gl", 10, ",", ", ", .left_to_right),
    row("gsw", 0, ".", ", ", .left_to_right),
    row("gu", 2, ".", ", ", .left_to_right),
    row("gv", 21, ".", ", ", .left_to_right),
    row("ha", 0, ".", ", ", .left_to_right),
    row("haw", 0, ".", ", ", .left_to_right),
    row("he", 22, ".", ", ", .right_to_left),
    row("hi", 2, ".", ", ", .left_to_right),
    row("hr", 9, ",", ", ", .left_to_right),
    row("hsb", 15, ",", ", ", .left_to_right),
    row("hu", 0, ",", ", ", .left_to_right),
    row("hy", 17, ",", ", ", .left_to_right),
    row("ia", 4, ",", ", ", .left_to_right),
    row("id", 7, ",", ", ", .left_to_right),
    row("ie", 4, ",", ", ", .left_to_right),
    row("ig", 7, ".", ", ", .left_to_right),
    row("ii", 7, ".", "\u{3001}", .left_to_right),
    row("is", 23, ",", ", ", .left_to_right),
    row("it", 10, ",", ", ", .left_to_right),
    row("it_CH", 10, ".", ", ", .left_to_right),
    row("ja", 7, ".", "\u{3001}", .left_to_right),
    row("jgo", 0, ",", ", \u{14b}\u{301}g\u{25b} ", .left_to_right),
    row("jmc", 0, ".", ", ", .left_to_right),
    row("jv", 7, ",", ", ", .left_to_right),
    row("ka", 0, ",", ", ", .left_to_right),
    row("kab", 17, ",", ", ", .left_to_right),
    row("kde", 7, ".", ", ", .left_to_right),
    row("kea", 7, ",", ", ", .left_to_right),
    row("kk", 0, ",", ", ", .left_to_right),
    row("kk_Arab", 0, ".", "\u{60c} ", .right_to_left),
    row("kkj", 0, ",", ", ", .left_to_right),
    row("kl", 0, ",", ", ", .left_to_right),
    row("km", 7, ".", ", ", .left_to_right),
    row("kn", 2, ".", ", ", .left_to_right),
    row("ko", 7, ".", ", ", .left_to_right),
    row("kok", 2, ".", ", ", .left_to_right),
    row("ks", 0, ".", "\u{60c} ", .right_to_left),
    row("ks_Deva", 0, ".", ", ", .left_to_right),
    row("ksb", 0, ".", ", ", .left_to_right),
    row("ksh", 6, ",", ", ", .left_to_right),
    row("ku", 0, ",", ", ", .left_to_right),
    row("kw", 24, ".", ", ", .left_to_right),
    row("ky", 0, ",", ", ", .left_to_right),
    row("lag", 25, ".", ", ", .left_to_right),
    row("lb", 0, ",", ", ", .left_to_right),
    row("lg", 0, ".", ", ", .left_to_right),
    row("lij", 4, ",", ", ", .left_to_right),
    row("lkt", 7, ".", ", ", .left_to_right),
    row("lld", 10, ",", ", ", .left_to_right),
    row("ln", 1, ",", ", ", .left_to_right),
    row("lo", 7, ",", ", ", .left_to_right),
    row("lt", 26, ",", ", ", .left_to_right),
    row("lv", 27, ",", ", ", .left_to_right),
    row("mas", 0, ".", ", ", .left_to_right),
    row("mg", 1, ".", ", ", .left_to_right),
    row("mgo", 0, ".", ", ", .left_to_right),
    row("mk", 28, ",", ", ", .left_to_right),
    row("ml", 0, ".", ", ", .left_to_right),
    row("mn", 0, ".", ", ", .left_to_right),
    row("mr", 0, ".", ", ", .left_to_right),
    row("ms", 7, ".", ", ", .left_to_right),
    row("ms_BN", 7, ",", ", ", .left_to_right),
    row("ms_ID", 7, ",", ", ", .left_to_right),
    row("mt", 29, ".", ", ", .left_to_right),
    row("my", 7, ".", "\u{104a} ", .left_to_right),
    row("naq", 30, ".", ", ", .left_to_right),
    row("nb", 0, ",", ", ", .left_to_right),
    row("nd", 0, ".", ", ", .left_to_right),
    row("ne", 0, ".", ", ", .left_to_right),
    row("nl", 4, ",", ", ", .left_to_right),
    row("nn", 0, ",", ", ", .left_to_right),
    row("nnh", 0, ",", ", ", .left_to_right),
    row("no", 0, ",", ", ", .left_to_right),
    row("nqo", 7, ".", ", ", .right_to_left),
    row("nso", 1, ".", ", ", .left_to_right),
    row("nyn", 0, ".", ", ", .left_to_right),
    row("om", 0, ".", ", ", .left_to_right),
    row("or", 0, ".", ", ", .left_to_right),
    row("os", 0, ",", ", ", .left_to_right),
    row("pa", 1, ".", ", ", .left_to_right),
    row("pa_Arab", 1, ".", ", ", .right_to_left),
    row("pcm", 2, ".", ", ", .left_to_right),
    row("pl", 31, ",", ", ", .left_to_right),
    row("prg", 27, ",", ", ", .left_to_right),
    row("ps", 0, ",", "\u{60c} ", .right_to_left),
    row("pt", 18, ",", ", ", .left_to_right),
    row("pt_PT", 10, ",", ", ", .left_to_right),
    row("rm", 0, ",", ", ", .left_to_right),
    row("ro", 32, ",", ", ", .left_to_right),
    row("rof", 0, ".", ", ", .left_to_right),
    row("ru", 33, ",", ", ", .left_to_right),
    row("rwk", 0, ".", ", ", .left_to_right),
    row("sah", 7, ",", ", ", .left_to_right),
    row("saq", 0, ".", ", ", .left_to_right),
    row("sat", 30, ".", ", ", .left_to_right),
    row("sc", 4, ",", ", ", .left_to_right),
    row("scn", 10, ",", ", ", .left_to_right),
    row("sd", 0, ".", "\u{60c} ", .right_to_left),
    row("sd_Deva", 0, ".", ", ", .left_to_right),
    row("se", 30, ",", ", ", .left_to_right),
    row("seh", 0, ",", ", ", .left_to_right),
    row("ses", 7, ".", ", ", .left_to_right),
    row("sg", 7, ",", ", ", .left_to_right),
    row("shi", 34, ",", ", ", .left_to_right),
    row("si", 35, ".", ", ", .left_to_right),
    row("sk", 12, ",", ", ", .left_to_right),
    row("sl", 36, ",", ", ", .left_to_right),
    row("smn", 30, ",", ", ", .left_to_right),
    row("sn", 0, ".", ", ", .left_to_right),
    row("so", 0, ".", ", ", .left_to_right),
    row("sq", 0, ",", ", ", .left_to_right),
    row("sr", 9, ",", ", ", .left_to_right),
    row("st", 0, ".", ", ", .left_to_right),
    row("su", 7, ",", ", ", .left_to_right),
    row("sv", 4, ",", ", ", .left_to_right),
    row("sw", 4, ".", ", ", .left_to_right),
    row("sw_CD", 4, ",", ", ", .left_to_right),
    row("syr", 0, ".", " \u{718}", .right_to_left),
    row("ta", 0, ".", ", ", .left_to_right),
    row("te", 0, ".", ", ", .left_to_right),
    row("teo", 0, ".", ", ", .left_to_right),
    row("tg", 2, ",", ", ", .left_to_right),
    row("th", 7, ".", " ", .left_to_right),
    row("ti", 1, ".", "\u{1363} ", .left_to_right),
    row("tk", 0, ",", ", ", .left_to_right),
    row("tn", 0, ".", ", ", .left_to_right),
    row("to", 7, ".", " mo ", .left_to_right),
    row("tr", 0, ",", ", ", .left_to_right),
    row("tzm", 37, ",", ", ", .left_to_right),
    row("ug", 0, ".", ", ", .right_to_left),
    row("uk", 33, ",", ", ", .left_to_right),
    row("ur", 4, ".", "\u{60c} ", .right_to_left),
    row("uz", 0, ",", ", ", .left_to_right),
    row("uz_Arab", 0, ",", ", ", .right_to_left),
    row("vec", 10, ",", ", ", .left_to_right),
    row("vi", 2, ",", ", ", .left_to_right),
    row("vun", 0, ".", ", ", .left_to_right),
    row("wae", 0, ",", ", ", .left_to_right),
    row("wo", 7, ",", ", ", .left_to_right),
    row("xh", 0, ".", ", ", .left_to_right),
    row("xog", 0, ".", ", ", .left_to_right),
    row("yi", 4, ".", ", ", .right_to_left),
    row("yo", 7, ".", ", ", .left_to_right),
    row("yue", 7, ".", "\u{3001}", .left_to_right),
    row("zh", 7, ".", "\u{3001}", .left_to_right),
    row("zu", 2, ".", ", ", .left_to_right),
};
