const std = @import("std");
const astm = @import("astm_parser");
const solver = @import("bin_packing_solver");

pub const NestingOptions = struct {
    strip_width: f32,
    num_cores: usize = 1,
    population_per_core: usize = 20,
    generations: usize = 100,
    grid_resolution: f32 = 5.0,
};

/// Parse an ASTM file and run nesting. Caller owns the returned NestingResult.
pub fn nestFromAstm(
    allocator: std.mem.Allocator,
    astm_bytes: []const u8,
    options: NestingOptions,
) !solver.NestingResult {
    var collector = Collector.init(allocator);
    defer collector.deinit();

    var parser = astm.Parser.init(allocator);
    defer parser.deinit();
    try parser.parse(astm_bytes, &collector);
    try collector.flushPiece(); // flush last piece if file has no EOF record

    return nestFromPieces(allocator, collector.pieces.items, options);
}

/// Lower-level entry: nest already-parsed ASTM Pieces. Caller owns NestingResult.
pub fn nestFromPieces(
    allocator: std.mem.Allocator,
    pieces: []const astm.Piece,
    options: NestingOptions,
) !solver.NestingResult {
    var polygons: std.ArrayList(solver.Polygon) = .{};
    defer {
        for (polygons.items) |*p| p.deinit(allocator);
        polygons.deinit(allocator);
    }

    var constraints: std.ArrayList(solver.PieceConstraints) = .{};
    defer constraints.deinit(allocator);

    for (pieces) |piece| {
        const contour = cutContour(piece) orelse continue;
        if (contour.points.len < 3) continue;

        // ASTM convention: the closing vertex repeats the first point.
        // Strip it so the solver never sees a zero-length degenerate edge.
        const pts = contour.points;
        const open_pts = if (pts.len > 1 and
            pts[0].x == pts[pts.len - 1].x and
            pts[0].y == pts[pts.len - 1].y)
            pts[0 .. pts.len - 1]
        else
            pts;
        if (open_pts.len < 3) continue;

        const verts = try toVec2(allocator, open_pts);
        defer allocator.free(verts);

        const constraint = solver.PieceConstraints.forGrainLine(
            @floatCast(piece.grain_angle),
            mapRotation(piece.allowed_rotation),
        );

        for (0..piece.qty) |_| {
            try polygons.append(allocator, try solver.Polygon.init(allocator, verts));
            try constraints.append(allocator, constraint);
        }
    }

    if (polygons.items.len == 0) return error.NoPieces;

    return solver.performNesting(allocator, polygons.items, .{
        .strip_width = options.strip_width,
        .num_cores = options.num_cores,
        .population_per_core = options.population_per_core,
        .generations = options.generations,
        .grid_resolution = options.grid_resolution,
        .piece_constraints = constraints.items,
    });
}

// --- Helpers -----------------------------------------------------------------

fn cutContour(piece: astm.Piece) ?astm.Polyline {
    for (piece.polylines) |pl| {
        if (pl.quality == .cut and pl.closed) return pl;
    }
    return null;
}

fn toVec2(allocator: std.mem.Allocator, points: []const astm.Point) ![]solver.Vec2 {
    const verts = try allocator.alloc(solver.Vec2, points.len);
    for (points, 0..) |pt, i| {
        verts[i] = .{ .x = @floatCast(pt.x), .y = @floatCast(pt.y) };
    }
    return verts;
}

fn mapRotation(allowed: astm.AllowedRotation) solver.RotationConstraint {
    return switch (allowed) {
        .none => .fixed,
        .rot_180 => .flip_only,
        .rot_90 => .quarter_only,
        .free => .free,
    };
}

pub fn exportToSVG(items: []const solver.PlacedItem, width: f32, height: f32, filename: []const u8, efficiency: f32) !void {
    const file = try std.fs.cwd().createFile(filename, .{});
    defer file.close();
    var buffer: [65536]u8 = undefined;
    var w = file.writer(&buffer);
    const writer = &w.interface;

    try writer.print(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<svg viewBox="0 0 {d} {d}" xmlns="http://www.w3.org/2000/svg" style="background:#1a1a1a">
        \\  <text x="5" y="15" fill="#00ff00" font-size="12">Efficiency: {d:.2}%</text>
        \\
    , .{ width, height, efficiency });

    for (items) |item| {
        const hue = (@as(u32, @truncate(item.piece_id)) *% 137) % 360;
        const r = @as(u8, @intFromFloat(127 + 127 * @cos(@as(f32, @floatFromInt(hue)) * 0.017453)));
        const g = @as(u8, @intFromFloat(127 + 127 * @cos((@as(f32, @floatFromInt(hue)) + 120) * 0.017453)));
        const b = @as(u8, @intFromFloat(127 + 127 * @cos((@as(f32, @floatFromInt(hue)) + 240) * 0.017453)));

        try writer.print("  <polygon points=\"", .{});
        for (item.poly.vertices) |v| {
            try writer.print("{d:.2},{d:.2} ", .{ v.x + item.pos.x, v.y + item.pos.y });
        }
        try writer.print("\" fill=\"rgb({d},{d},{d})\" stroke=\"#fff\" stroke-width=\"0.1\" fill-opacity=\"0.6\"/>\n", .{ r, g, b });
    }

    try writer.writeAll("</svg>");
    try writer.flush();
}

// --- Collector (ASTM visitor) ------------------------------------------------
//
// The parser emits Piece and Polyline as separate events. We buffer polylines
// and attach them to the current piece when the next P or EOF arrives.

const Collector = struct {
    allocator: std.mem.Allocator,
    pieces: std.ArrayList(astm.Piece),
    pending_polylines: std.ArrayList(astm.Polyline),
    current_piece: ?astm.Piece,

    fn init(allocator: std.mem.Allocator) Collector {
        return .{
            .allocator = allocator,
            .pieces = .{},
            .pending_polylines = .{},
            .current_piece = null,
        };
    }

    fn deinit(self: *Collector) void {
        for (self.pieces.items) |piece| {
            for (piece.polylines) |pl| self.allocator.free(pl.points);
            self.allocator.free(piece.polylines);
        }
        self.pieces.deinit(self.allocator);
        for (self.pending_polylines.items) |pl| self.allocator.free(pl.points);
        self.pending_polylines.deinit(self.allocator);
    }

    fn flushPiece(self: *Collector) !void {
        if (self.current_piece) |piece| {
            var p = piece;
            p.polylines = try self.pending_polylines.toOwnedSlice(self.allocator);
            try self.pieces.append(self.allocator, p);
            self.current_piece = null;
        } else {
            for (self.pending_polylines.items) |pl| self.allocator.free(pl.points);
            self.pending_polylines.clearRetainingCapacity();
        }
    }

    pub fn visitPiece(self: *Collector, piece: *const astm.Piece) !void {
        try self.flushPiece();
        self.current_piece = piece.*;
    }

    pub fn visitPolyline(self: *Collector, pl: *const astm.Polyline) !void {
        try self.pending_polylines.append(self.allocator, pl.*);
    }

    pub fn visitSeamLine(self: *Collector, sl: *const astm.SeamLine) !void {
        self.allocator.free(sl.polyline.points);
    }

    pub fn visitEnd(self: *Collector) !void {
        try self.flushPiece();
    }

    pub fn visitHeader(_: *Collector, _: *const astm.Header) !void {}
    pub fn visitMarker(_: *Collector, _: *const astm.Marker) !void {}
    pub fn visitArc(_: *Collector, _: *const astm.Arc) !void {}
    pub fn visitCircle(_: *Collector, _: *const astm.Circle) !void {}
    pub fn visitNotch(_: *Collector, _: *const astm.Notch) !void {}
    pub fn visitDrillHole(_: *Collector, _: *const astm.DrillHole) !void {}
    pub fn visitText(_: *Collector, _: *const astm.TextAnnotation) !void {}
    pub fn visitGrainLine(_: *Collector, _: *const astm.GrainLine) !void {}
};

// --- Tests -------------------------------------------------------------------

const testing = @import("std").testing;

// Minimal options for fast tests: 1 core, 10 chromosomes, 1 generation.
// population_per_core must be >= 4 so elite_size (floor(pop * 0.3)) >= 1.
const fast_opts = NestingOptions{
    .strip_width = 500,
    .num_cores = 1,
    .population_per_core = 10,
    .generations = 1,
};

// A 100×100 mm closed square piece, qty=1, no rotation.
const simple_astm =
    \\H,ASTM-D6673,1.0,MM,Test,2026-01-01,test
    \\M,M1,500,500,Mat,0,
    \\P,RECT,1,Mat,0,0,0,0,0,0,Square
    \\PL,0,0,0,100,0,100,100,0,100,0,0
    \\EOF
;

test "nestFromAstm places a single piece" {
    var result = try nestFromAstm(testing.allocator, simple_astm, fast_opts);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.placed_items.items.len);
}

test "nestFromAstm qty=2 places two items" {
    const astm_qty2 =
        \\H,ASTM-D6673,1.0,MM,Test,2026-01-01,test
        \\P,RECT,2,Mat,0,0,0,0,0,0,Square
        \\PL,0,0,0,100,0,100,100,0,100,0,0
        \\EOF
    ;
    var result = try nestFromAstm(testing.allocator, astm_qty2, fast_opts);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 2), result.placed_items.items.len);
}

test "nestFromAstm open polyline yields NoPieces" {
    // Last point does not repeat first — polyline is open, cutContour skips it.
    const astm_open =
        \\H,ASTM-D6673,1.0,MM,Test,2026-01-01,test
        \\P,RECT,1,Mat,0,0,0,0,0,0,Open
        \\PL,0,0,0,100,0,100,100,0,100
        \\EOF
    ;
    try testing.expectError(
        error.NoPieces,
        nestFromAstm(testing.allocator, astm_open, fast_opts),
    );
}

test "nestFromAstm piece with no cut polyline yields NoPieces" {
    // Only a grain line, no PL record — cutContour returns null.
    const astm_no_cut =
        \\H,ASTM-D6673,1.0,MM,Test,2026-01-01,test
        \\P,RECT,1,Mat,0,0,0,0,0,0,NoCut
        \\G,50,0,50,100
        \\EOF
    ;
    try testing.expectError(
        error.NoPieces,
        nestFromAstm(testing.allocator, astm_no_cut, fast_opts),
    );
}

test "nestFromAstm works without EOF record" {
    // Collector must flush the last piece even when visitEnd is never called.
    const astm_no_eof =
        \\H,ASTM-D6673,1.0,MM,Test,2026-01-01,test
        \\P,RECT,1,Mat,0,0,0,0,0,0,Square
        \\PL,0,0,0,100,0,100,100,0,100,0,0
    ;
    var result = try nestFromAstm(testing.allocator, astm_no_eof, fast_opts);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.placed_items.items.len);
}

test "nestFromAstm multi-piece document places all pieces" {
    const astm_multi =
        \\P,A,1,Mat,0,0,0,0,0,0,
        \\PL,0,0,0,80,0,80,60,0,60,0,0
        \\P,B,1,Mat,0,0,0,0,0,0,
        \\PL,0,0,0,50,0,50,40,0,40,0,0
        \\EOF
    ;
    var result = try nestFromAstm(testing.allocator, astm_multi, fast_opts);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 2), result.placed_items.items.len);
}
