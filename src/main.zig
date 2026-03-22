const std = @import("std");
const pipeline = @import("nesting_pipeline");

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
}
