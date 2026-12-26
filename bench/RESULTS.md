# File.expand_path benchmarks

This report preserves the comparison made before the FFI fallback was removed.
The current benchmark compares core Ruby with the C extension.

The C extension was fastest on all 13 inputs. Across cases, the median
speedup was **27.21× over core Ruby** and **30.80× over FFI**. These are
medians of the per-case ratios. An application's speedup depends on its mix
of paths.

FFI beat core Ruby on three inputs (`"C:/foo/bar"`, `""` and `"."`).
The largest FFI cost was the 1,024-character path, where core Ruby and C
finished within 8% of each other. For the empty path with no base, FFI
returns `Dir.pwd` directly and came closest to C.

## Results from December 26, 2026

Tested the implementations from commit `a6f5eb3` on Windows ARM64 build 26100.9711 with
Ruby 3.4.5 (`x64-mingw-ucrt`) and ffi 1.17.3. The x64 Ruby runtime ran
under emulation. Timings may differ on native x64 Windows.

Times are **microseconds per call**, lower is better. Each cell reports
the median of five batches of 100,000 calls. The final two columns divide
the respective time by the C extension's time before rounding.

| Arguments to `File.expand_path` | Core Ruby | C | FFI | Core time / C | FFI time / C |
|---|---:|---:|---:|---:|---:|
| `"foo/bar"` | 11.591 | 0.419 | 12.978 | 27.63x | 30.94x |
| `"C:/foo/bar"` | 11.021 | 0.284 | 9.685 | 38.78x | 34.08x |
| `"//foo/bar"` | 0.777 | 0.315 | 9.711 | 2.46x | 30.80x |
| `"foo//bar///"` | 11.731 | 0.440 | 13.625 | 26.65x | 30.96x |
| `"~"` | 25.022 | 0.370 | 34.214 | 67.65x | 92.51x |
| `"~/documents"` | 14.299 | 0.526 | 35.297 | 27.21x | 67.16x |
| `""` | 24.933 | 0.368 | 0.638 | 67.73x | 1.73x |
| `"."` | 24.533 | 0.416 | 11.783 | 59.00x | 28.34x |
| `"", "~"` | 24.495 | 0.576 | 33.663 | 42.53x | 58.45x |
| `"foo", "C:/temp"` | 11.534 | 0.594 | 12.340 | 19.41x | 20.77x |
| `"../a", "C:/temp/xxx"` | 11.520 | 0.610 | 11.789 | 18.89x | 19.33x |
| `"café/日本語", "C:/temp"` | 12.158 | 0.687 | 13.092 | 17.71x | 19.06x |
| `"a" * 1024` | 5.866 | 5.455 | 136.575 | 1.08x | 25.03x |

## Run the benchmarks

To reproduce the three-way comparison, use a checkout of
[commit `288ca75`](https://github.com/djberg96/win32-xpath/tree/288ca75fc7163a0196c92ce1a2049ebdad619ca8).
For the two-way comparison, use the current checkout. From either checkout
on Windows with the development dependencies installed, run

```powershell
bundle exec rake bench
```

The task builds the local extension. The [original benchmark](https://github.com/djberg96/win32-xpath/blob/288ca75fc7163a0196c92ce1a2049ebdad619ca8/bench/bench_win32_xpath.rb) saves
each definition of `File.expand_path` as a bound Ruby method before loading the
next implementation. It loads the C extension and the FFI file directly, checks
that the methods are distinct and verifies that their returned paths agree
for each input. Named-user expansion (`~user`) is excluded because core Ruby
on this Windows installation raised `ArgumentError` for the current account.

Each method gets 100 warm-up calls per case. The benchmark rotates the order
of the three methods between rounds and runs `GC.start` before each timed
batch. It uses a monotonic clock and includes the loop, method dispatch and
any garbage collection during the batch. Loading, compilation and input
construction are outside the timed region.

Set `ITERATIONS` to a positive call count and `ROUNDS` to a positive odd number
to adjust the run. For example, in PowerShell

```powershell
$env:ITERATIONS = '10000'
$env:ROUNDS = '3'
bundle exec rake bench
```
