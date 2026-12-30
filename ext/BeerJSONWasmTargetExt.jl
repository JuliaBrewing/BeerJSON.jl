# Loaded with WasmTarget.jl: replaces, in the WebAssembly build only, what goes through
# JSON.jl or dynamic dispatch on the path of writing a document (see "WebAssembly" in
# `docs/src/validating.md`). The native methods are untouched.
module BeerJSONWasmTargetExt

using BeerJSON, WasmTarget

# the validation before writing, which reads the validator at run time: in this build,
# documents are written with `validate = false`
WasmTarget.@wasm_overlay function BeerJSON._validate_before_writing(x)
    @inline
    throw(ArgumentError("the WebAssembly build of BeerJSON.jl can't validate: write with `validate = false`"))
end

# the values of the extra properties that are not plain JSON values (`nothing`, booleans,
# `Int64`, `Float64`, strings, and `Vector{Any}`, `Dict{String, Any}` and
# `JSON.Object{String, Any}` of those), which go through JSON.jl natively
WasmTarget.@wasm_overlay function BeerJSON._jfree_other(v)
    @inline
    throw(ArgumentError("the WebAssembly build of BeerJSON.jl writes extra properties with plain JSON values only"))
end

end
