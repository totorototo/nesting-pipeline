const std = @import("std");
const pipeline = @import("nesting_pipeline");
const solver = @import("bin_packing_solver");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 3) {
        std.debug.print("Usage: nesting_pipeline <astm_file> <strip_width>\n", .{});
        return error.InvalidArgs;
    }

    const path = args[1];
    const strip_width = try std.fmt.parseFloat(f32, args[2]);

    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();
    const bytes = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(bytes);

    var result = try pipeline.nestFromAstm(allocator, bytes, .{
        .strip_width = strip_width,
        .num_cores = try std.Thread.getCpuCount(),
    });
    defer result.deinit();

    std.debug.print("Nesting complete. Strip length used: {d:.2}\n", .{result.final_length});
    std.debug.print("Pieces placed: {d}\n", .{result.placed_items.items.len});

    try pipeline.exportToSVG(result.placed_items.items, result.final_length, strip_width, "output.svg", result.efficiency);
    std.debug.print("Saved to: output.svg\n", .{});

    // Post-placement overlap verification (debug)
    const items = result.placed_items.items;
    var overlap_found = false;
    for (0..items.len) |i| {
        for (i + 1..items.len) |j| {
            const a = items[i];
            const b = items[j];
            // AABB pre-filter
            if (a.pos.x + a.poly.width <= b.pos.x or b.pos.x + b.poly.width <= a.pos.x) continue;
            if (a.pos.y + a.poly.height <= b.pos.y or b.pos.y + b.poly.height <= a.pos.y) continue;
            // Check vertices of A inside B and vice versa
            const a_in_b = vertexInsidePoly(a.poly, a.pos, b.poly, b.pos);
            const b_in_a = vertexInsidePoly(b.poly, b.pos, a.poly, a.pos);
            if (a_in_b or b_in_a) {
                std.debug.print("OVERLAP: piece {d}(rot={d:.0}) and piece {d}(rot={d:.0})\n", .{
                    a.piece_id, a.rotation, b.piece_id, b.rotation,
                });
                std.debug.print("  A pos=({d:.1},{d:.1}) size={d:.1}x{d:.1}\n", .{ a.pos.x, a.pos.y, a.poly.width, a.poly.height });
                std.debug.print("  B pos=({d:.1},{d:.1}) size={d:.1}x{d:.1}\n", .{ b.pos.x, b.pos.y, b.poly.width, b.poly.height });
                overlap_found = true;
            }
        }
    }
    if (!overlap_found) {
        std.debug.print("Overlap check: OK (no vertex-inside-poly overlaps detected)\n", .{});
    }
}

/// Returns true if any vertex of poly_a (at pos_a) is strictly inside poly_b (at pos_b).
fn vertexInsidePoly(poly_a: solver.Polygon, pos_a: solver.Vec2, poly_b: solver.Polygon, pos_b: solver.Vec2) bool {
    for (poly_a.vertices) |v| {
        const abs = solver.Vec2{ .x = v.x + pos_a.x, .y = v.y + pos_a.y };
        const rel = solver.Vec2{ .x = abs.x - pos_b.x, .y = abs.y - pos_b.y };
        if (pointInPoly(rel, poly_b)) return true;
    }
    return false;
}

/// Ray-casting point-in-polygon test. Returns true if point is strictly inside poly.
fn pointInPoly(point: solver.Vec2, poly: solver.Polygon) bool {
    const verts = poly.vertices;
    const n = verts.len;
    var inside = false;
    var prev = n - 1;
    for (0..n) |curr| {
        const vi = verts[curr];
        const vj = verts[prev];
        if ((vi.y > point.y) != (vj.y > point.y)) {
            const x_int = vj.x + (point.y - vj.y) / (vi.y - vj.y) * (vi.x - vj.x);
            if (point.x < x_int) inside = !inside;
        }
        prev = curr;
    }
    return inside;
}
