# Compiles the probes of probes.jl to WebAssembly with WasmTarget.jl, runs them in Node and
# compares them with native Julia. Run with `julia --project=wasm wasm/run.jl [names...]`
# from the root of the repository; it exits with an error if a probe does not compile or
# its result differs, except for the probes marked `gap = true`, known not to compile yet.

using WasmTarget
include("probes.jl")

const BUILD = joinpath(@__DIR__, "build")
mkpath(BUILD)

# the root errors (not cascading) of a rejection, with their first line
function verifier_errors(msg)
    return [m.match for m in eachmatch(r"Verifier error #\d+[^\n]*", msg)
            if !occursin("(cascading", m.match) && !occursin("(same root site", m.match)]
end

function probe(p)
    native = p.f(p.args...)
    t0 = time()
    bytes = try
        WasmTarget.compile([WasmTarget.Entry(p.f, p.types; name = p.name)];
                           config = WasmTarget.Config(exception_mode = :control))
    catch err
        err isa WasmTarget.RejectionError || rethrow()
        err
    end
    t = round(time() - t0; digits = 1)
    if bytes isa WasmTarget.RejectionError
        msg = sprint(showerror, bytes)
        write(joinpath(BUILD, p.name * ".rejection.txt"), msg)
        println("$(p.name): rejected after $t s", p.gap ? " (a known gap)" : "")
        foreach(r -> println("  ", first(r, 300)), verifier_errors(msg))
        return p.gap
    end
    file = joinpath(BUILD, p.name * ".wasm")
    write(file, bytes)
    argsfile = joinpath(BUILD, p.name * ".args.json")
    write(argsfile, "[" * join(map(repr, p.args), ",") * "]")
    out = read(`node $(joinpath(@__DIR__, "run.mjs")) $file $(p.name) $argsfile`, String)
    wasm = parse(Float64, match(r"\"result\":([^}]*)", out).captures[1])
    ok = wasm === native
    println("$(p.name): compiled in $t s, $(length(bytes)) bytes; native $native, wasm $wasm",
            ok ? ", identical" : ", DIFFERENT", ok && p.gap ? " (no longer a gap: set gap = false)" : "")
    return ok
end

names = isempty(ARGS) ? [p.name for p in PROBES] : ARGS
results = [probe(p) for p in PROBES if p.name in names]
all(results) || error("$(count(!, results)) of $(length(results)) probes failed")
