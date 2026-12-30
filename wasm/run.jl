# Compiles the probes of probes.jl to WebAssembly with WasmTarget.jl, runs them in Node and
# compares them with native Julia. Run with `julia --project=wasm wasm/run.jl [names...]`
# from the root of the repository; it exits with an error if a probe does not compile or
# one of its results differs, except for the probes marked `gap = true`, known not to
# compile yet.

include("probes.jl")

const BUILD = joinpath(@__DIR__, "build")
mkpath(BUILD)

# the root errors (not cascading) of a rejection, with their first line
function verifier_errors(msg)
    return [m.match for m in eachmatch(r"Verifier error #\d+[^\n]*", msg)
            if !occursin("(cascading", m.match) && !occursin("(same root site", m.match)]
end

# the arguments of the compiled entry: JavaScript passes strings as host references
_js_types(types) = map(T -> T === String ? WasmTarget.WasmExternRef : T, types)

# an argument as JSON, for the Node runner
_js_arg(a::String) = BeerJSON.JSON.json(a)
_js_arg(a::Real) = repr(a)

function probe(p)
    t0 = time()
    bytes = try
        WasmTarget.compile([WasmTarget.Entry(something(p.js, p.f), _js_types(p.types); name = p.name)];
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
    different = 0
    for args in p.args
        native = p.f(args...)
        write(argsfile, "[" * join(map(_js_arg, args), ",") * "]")
        out = IOBuffer()
        run(pipeline(ignorestatus(`node $(joinpath(@__DIR__, "run.mjs")) $file $(p.name) $argsfile`);
                     stdout = out, stderr = devnull))
        m = match(r"\"result\":([^}]*)", String(take!(out)))
        # (a call that throws in WebAssembly has no result)
        wasm = m === nothing ? "an exception" : parse(Float64, m.captures[1])
        if wasm !== native
            different += 1
            println("  $(p.name): native $native, wasm $wasm for the arguments $(first(repr(args), 80))")
        end
    end
    ok = different == 0
    println("$(p.name): compiled in $t s, $(length(bytes)) bytes; ",
            ok ? "identical to native for the $(length(p.args)) calls" :
                 "DIFFERENT for $different of $(length(p.args)) calls",
            ok && p.gap ? " (no longer a gap: set gap = false)" : "")
    return ok
end

names = isempty(ARGS) ? [p.name for p in PROBES] : ARGS
results = [probe(p) for p in PROBES if p.name in names]
all(results) || error("$(count(!, results)) of $(length(results)) probes failed")
