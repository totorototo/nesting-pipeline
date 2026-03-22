# CLAUDE.md

See parent `../CLAUDE.md` for full ecosystem context (astm-parser, bin-packing-solver, nesting-pipeline).

## Commands

```bash
zig build                              # build
zig build run -- <astm_file> <strip_width>  # run CLI
zig build test                         # run tests
```

## Structure

- `src/root.zig` — public library API: `nestFromAstm`, `nestFromPieces`, `NestingOptions`
- `src/main.zig` — CLI entry point

## Dependencies

- `astm_parser` — pinned via URL + hash in `build.zig.zon`
- `bin_packing_solver` — local path `../bin-packing-solver`
