"""
pandoc as a Julia library, in process, through libpandoc's C ABI: no
`pandoc` executable, no subprocess. Documents are Panir.jl's types.

```julia
using LibPandoc, Panir
import LibPandoc as Pandoc

Pandoc.convert("*hi*"; from = "markdown", to = "html")    # "<p><em>hi</em></p>\\n"
Pandoc.convert("# Report"; to = "docx")                   # bytes
Pandoc.run(["-f", "markdown", "-t", "latex"]; input = "*hi*")
doc = Pandoc.read("Hello *world*")                        # a Panir.Pandoc
Pandoc.write(doc, "rst")

upper(s::Str) = Str(uppercase(s.text))
Pandoc.convert("hi"; to = "html", filters = [upper])      # "<p>HI</p>\\n"
```

- **Options** are pandoc's defaults-file keys, as keywords (`_` for `-`)
  or a `Dict`, and libpandoc's own: `timeout` (seconds) and `untrusted`;
  and this package's directory sandbox, `sandbox = (read = [...], write =
  [...])`: pandoc in libpandoc.wasm, seeing only those directories (the
  README's "Security"; `\$LIBPANDOC_SANDBOX` for `run` and pandocjl).
  Failures throw `PandocError` (of kind `"Timeout"` past the time limit:
  `istimeout(e)`; `"Cancelled"`, stopped by a `CancelToken` given as
  `cancel`: `iscancelled(e)`; in the REPL Ctrl-C stops a call too:
  `InterruptException`);
  pandoc's warnings are logged (`@warn`).
- **Filters** (`filters = [...]`), in order, all in one pandoc run:
  - a Julia function with methods for the nodes to change, walked as
    `Panir.walk!` does, `ctx.conversion` saying how pandoc reads and writes;
    `f => :topdown` (or `:bottomup`) for another order;
  - `RawFilter(f)`, on pandoc's JSON as it is;
  - a Julia filter script (`"foo.jl"`), a wasm filter (`"foo.wasm"` or a
    `WasmFilter`), both in process;
  - pandoc's own: Lua filters, JSON filters (programs), `"citeproc"`.

  Consecutive filters of this process are one exchange with pandoc (Julia
  filters one after another on one parse of the document);
  `separate_filters = true` or `\$LIBPANDOC_SEPARATE_FILTERS=1` makes each
  its own. A filter may call pandoc: `LibPandoc.read(text,
  ctx.conversion)` reads a fragment as the document was read. What a filter
  of this process throws fails the conversion, as a `FilterError` naming
  it (`filters[N]`, from 1).
- `pandocjl` (`LibPandoc.main`) is pandoc's command line with these
  filters in process.
- **Threads:** conversions from different tasks and threads run in
  parallel, on pandoc's own threads (`num_threads`).
"""
module LibPandoc

using Panir: Panir, Conversion, walk!
import JSON
import Libdl
import Downloads
import Tar
import SHA
using CodecZlib: GzipDecompressorStream
import Wasmtime_jll
using PrecompileTools: @setup_workload, @compile_workload

export PandocError, FilterError, RawFilter, WasmFilter, istimeout, CancelToken, cancel!, iscancelled
# used by their module's name (`LibPandoc.convert`: Base has its own `convert`,
# `read`, `run`, `write`). These and the exported names are the package's
# interface; the rest, and every name beginning with `_`, may change.
public convert, read, read_many, read_options, write, run, main, query,
    pandoc_version, pandoc_api_version, input_formats, output_formats, extensions, default_template,
    num_threads, set_num_threads, ScriptFailed

include("library.jl")
include("abi.jl")
include("cancel.jl")
include("api.jl")
include("wasm.jl")
include("filters.jl")
include("scripts.jl")
include("sandbox.jl")
include("cli.jl")

function __init__()
    # what precompiling (its workload) left in these would be stale
    _SYMS[] = nothing
    _WASMTIME[] = nothing
    _clock_reset!()   # (an image's clock thread is not this process's)
    _VERSION[] = nothing
    empty!(_SCRIPTS)
    empty!(_WASM_FILTERS)
    empty!(_MODULES)
    _SANDBOX_LINKER[] = C_NULL
    _ENTRY[] = @cfunction(_callback_entry, Cint, (Ptr{Cvoid}, Ptr{UInt8}, Csize_t, Ptr{UInt8}, Csize_t, Ptr{Cvoid}))
    append!(empty!(_THREAD_LOCKS), [ReentrantLock() for _ in 1:Threads.maxthreadid()])
    atexit(_on_exit)
end

include("precompile.jl")

end
