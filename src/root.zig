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

        const verts = try toVec2(allocator, contour.points);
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

// --- Collector (ASTM visitor) ------------------------------------------------

const Collector = struct {
    allocator: std.mem.Allocator,
    pieces: std.ArrayList(astm.Piece),

    fn init(allocator: std.mem.Allocator) Collector {
        return .{ .allocator = allocator, .pieces = .{} };
    }

    fn deinit(self: *Collector) void {
        self.pieces.deinit(self.allocator);
    }

    pub fn visitPiece(self: *Collector, piece: *const astm.Piece) !void {
        try self.pieces.append(self.allocator, piece.*);
    }

    pub fn visitHeader(_: *Collector, _: *const astm.Header) !void {}
    pub fn visitMarker(_: *Collector, _: *const astm.Marker) !void {}
    pub fn visitPolyline(_: *Collector, _: *const astm.Polyline) !void {}
    pub fn visitArc(_: *Collector, _: *const astm.Arc) !void {}
    pub fn visitCircle(_: *Collector, _: *const astm.Circle) !void {}
    pub fn visitNotch(_: *Collector, _: *const astm.Notch) !void {}
    pub fn visitDrillHole(_: *Collector, _: *const astm.DrillHole) !void {}
    pub fn visitText(_: *Collector, _: *const astm.TextAnnotation) !void {}
    pub fn visitGrainLine(_: *Collector, _: *const astm.GrainLine) !void {}
    pub fn visitSeamLine(_: *Collector, _: *const astm.SeamLine) !void {}
    pub fn visitEnd(_: *Collector) !void {}
};
