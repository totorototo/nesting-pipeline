# nesting-pipeline

A Zig application that reads ASTM D6673 garment pattern files and computes an optimized fabric nesting layout.

Built on top of:
- [astm-parser](https://github.com/totorototo/astm-parser) — parses ASTM D6673 files
- [bin-packing-solver](https://github.com/totorototo/bin-packing-solver) — genetic algorithm based strip-packing / nesting engine

## Requirements

- Zig 0.15.2

## Build

```bash
zig build
```

## Usage

```bash
zig build run -- <astm_file> <strip_width>
```

| Argument | Description |
|---|---|
| `astm_file` | Path to an ASTM D6673 `.dxf` / `.ast` file |
| `strip_width` | Fabric roll width (same unit as the file, typically mm) |

Example:

```bash
zig build run -- patterns/shirt.ast 1500
```

Output:

```
Nesting complete. Strip length used: 2341.50
Pieces placed: 24
```

## How it works

1. The ASTM file is parsed with `astm-parser`. Each `Piece` yields:
   - a closed `cut` polyline → `Polygon` vertices
   - an `allowed_rotation` field → `PieceConstraints`
   - a `qty` field → piece is duplicated that many times
2. All pieces are passed to `performNesting` (genetic algorithm, bottom-left-fill placement).
3. The result reports the minimum strip length found and the placed item positions.

### Rotation constraint mapping

| ASTM `AllowedRotation` | Solver `RotationConstraint` |
|---|---|
| `none` | `fixed` — no rotation |
| `rot_180` | `flip_only` — 0° and 180° |
| `rot_90` | `quarter_only` — 0°, 90°, 180°, 270° |
| `free` | `free` — any angle |

## Library API

`src/root.zig` exposes two functions:

```zig
/// Parse an ASTM file and run nesting in one call.
pub fn nestFromAstm(
    allocator: std.mem.Allocator,
    astm_bytes: []const u8,
    options: NestingOptions,
) !solver.NestingResult

/// Nest already-parsed ASTM Pieces.
pub fn nestFromPieces(
    allocator: std.mem.Allocator,
    pieces: []const astm.Piece,
    options: NestingOptions,
) !solver.NestingResult
```

`NestingOptions`:

```zig
pub const NestingOptions = struct {
    strip_width: f32,
    num_cores: usize = 1,
    population_per_core: usize = 20,
    generations: usize = 100,
    grid_resolution: f32 = 5.0,
};
```

The returned `NestingResult` must be freed by the caller with `result.deinit()`.

## Commands

```bash
zig build        # build
zig build run    # build and run (pass args after --)
zig build test   # run tests
```
