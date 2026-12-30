# Writing a document as JSON text without JSON.jl, so that it compiles to WebAssembly (see
# "WebAssembly" in `docs/src/validating.md`): a document is turned into a tree of a single
# concrete type, `JSONValue`, by writers generated for each type (`generated/json_writers.jl`,
# by `gen/generate.jl`), and the tree is written by `json_text`. The text is the same, byte
# for byte, as JSON.jl writes for `todict(x)`: the same order of the properties, the same
# numbers and the same escapes.
#
# Natively, two things still go through JSON.jl: numbers of other types than `Int64` and
# `Float64` (e.g. `BigFloat`), whose text JSON.jl writes, and the values of the extra
# properties (`_extra`) that are not plain JSON values. In the WebAssembly build,
# `ext/BeerJSONWasmTargetExt.jl` replaces both with an error, as it does the validation.

using .BeerJSONTypes: AbstractSchemaObject, AbstractSchemaEnum
import JSON

# --- The tree ---

const _NULL, _BOOL, _INT, _FLOAT, _TEXT, _STRING, _ARRAY, _OBJECT =
    0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07

# A JSON value: null, a boolean, a number (an `Int64`, a `Float64`, or the text of a number of
# another type), a string, an array or an object, with its properties in order.
struct JSONValue
    kind::UInt8
    bool::Bool
    int::Int64
    float::Float64
    string::String          # a string, or the text of a number (`_TEXT`)
    array::Vector{JSONValue}
    object::Vector{Pair{String, JSONValue}}
end

const _NO_ARRAY = JSONValue[]
const _NO_OBJECT = Pair{String, JSONValue}[]

_jnull() = JSONValue(_NULL, false, 0, 0.0, "", _NO_ARRAY, _NO_OBJECT)
_jbool(x::Bool) = JSONValue(_BOOL, x, 0, 0.0, "", _NO_ARRAY, _NO_OBJECT)
_jint(x::Int64) = JSONValue(_INT, false, x, 0.0, "", _NO_ARRAY, _NO_OBJECT)
_jfloat(x::Float64) = JSONValue(_FLOAT, false, 0, x, "", _NO_ARRAY, _NO_OBJECT)
_jtext(x::String) = JSONValue(_TEXT, false, 0, 0.0, x, _NO_ARRAY, _NO_OBJECT)
_jstring(x::String) = JSONValue(_STRING, false, 0, 0.0, x, _NO_ARRAY, _NO_OBJECT)
_jarray(a::Vector{JSONValue}) = JSONValue(_ARRAY, false, 0, 0.0, "", a, _NO_OBJECT)
_jobject(o::Vector{Pair{String, JSONValue}}) = JSONValue(_OBJECT, false, 0, 0.0, "", _NO_ARRAY, o)

# --- The values of the fields ---
#
# `_jvalue(x)` is the `JSONValue` of `x`, as `todict` converts it (`_jsto` in the generated
# runtime). The generated structs have a method each, in `generated/json_writers.jl`; the
# methods here are for the values of their fields, chosen by the type of the field when the
# code is compiled.

_jvalue(::Nothing) = _jnull()
_jvalue(x::Bool) = _jbool(x)
_jvalue(x::String) = _jstring(x)
_jvalue(x::AbstractString) = _jstring(String(x))
_jvalue(x::Int64) = _jint(x)
# whole numbers are written without a decimal point, as by `_jsto`
function _jvalue(x::Float64)
    isfinite(x) || _jnotfinite()
    return isinteger(x) && abs(x) < 2.0^53 ? _jint(Int64(x)) : _jfloat(x)
end
# other numbers: their text as JSON.jl writes them (natively only)
_jvalue(x::Real) = _jnumbertext(x)
_jvalue(x::AbstractSchemaEnum) = _jvalue(x.value)
function _jvalue(x::Vector{S}) where {S}
    a = Vector{JSONValue}(undef, length(x))
    for i in eachindex(x)
        a[i] = _jvalue(x[i])
    end
    return _jarray(a)
end

@noinline _jnotfinite() =
    throw(ArgumentError("a number that is not finite (NaN, Inf or -Inf) cannot be written in JSON"))

_jnumbertext(x::Real) = _jtext(JSON.json(BeerJSONTypes._jsto(x)))

# A value whose type is only known when the document is written: an extra property, or a
# value nested in one. `@_jfree v` is its `JSONValue`: the plain JSON values are tested one
# concrete type at a time, and the others (other numbers, generated structs...) go to
# `_jfree_other`. It is a macro, so that the tests are written
# where the value is read and no function is called with an argument of an abstract type,
# which WebAssembly can't compile (an inlined function would not do: it is recursive).
macro _jfree(x)
    quote
        v = $(esc(x))
        v === nothing ? _jnull() :
        v isa Bool ? _jbool(v) :
        v isa Int64 ? _jint(v) :
        v isa Float64 ? _jvalue(v) :
        v isa String ? _jstring(v) :
        v isa Vector{Any} ? _jfree_array(v) :
        v isa Dict{String, Any} ? _jfree_object(v) :
        v isa JSON.Object{String, Any} ? _jfree_object(v) :
        _jfree_other(v)
    end
end

# The extra properties of a struct, after its fields, in the order of the dictionary (an
# extra property with the name of a field replaces its value, as in `todict`).
function _jextra!(o::Vector{Pair{String, JSONValue}}, extra::Dict{String, Any})
    for (k, x) in extra
        _jset!(o, k, @_jfree x)
    end
    return o
end

function _jset!(o::Vector{Pair{String, JSONValue}}, k::String, v::JSONValue)
    for i in eachindex(o)
        if o[i].first == k
            o[i] = k => v
            return o
        end
    end
    push!(o, k => v)
    return o
end

function _jfree_array(a::Vector{Any})
    out = Vector{JSONValue}(undef, length(a))
    for i in eachindex(a)
        out[i] = @_jfree a[i]
    end
    return _jarray(out)
end

# (the objects read from text, by `fromjson` and `fromjsontext`, are `JSON.Object`s, in the
# order of the text)
function _jfree_object(d::Union{Dict{String, Any}, JSON.Object{String, Any}})
    o = Pair{String, JSONValue}[]
    for (k, x) in d
        _jset!(o, k, @_jfree x)
    end
    return _jobject(o)
end

# (natively: what `_jsto` makes of the value; in the WebAssembly build, an error)
function _jfree_other(v)
    w = BeerJSONTypes._jsto(v)
    if w isa AbstractDict
        o = Pair{String, JSONValue}[]
        for (k, x) in w
            _jset!(o, String(k), @_jfree x)
        end
        return _jobject(o)
    elseif w isa AbstractVector
        return _jarray(JSONValue[@_jfree(x) for x in w])
    elseif w isa Real && !(w isa Bool)
        return w isa Union{Int64, Float64} ? @_jfree(w) : _jtext(JSON.json(w))
    elseif w isa AbstractString
        return _jstring(String(w))
    elseif w === nothing || w isa Bool
        return @_jfree w
    end
    # anything else, as JSON.jl writes it
    return @_jfree JSON.parse(JSON.json(w))
end

# --- Writing the tree ---

"""
    json_text(v::JSONValue; pretty = false) -> String

The JSON text of `v`: as `JSON.json` writes the same value, compact or, with `pretty = true`,
indented by two spaces.
"""
function json_text(v::JSONValue; pretty::Bool = false)
    out = UInt8[]
    _write_value!(out, v, pretty, 0)
    return String(out)
end

function _write_value!(out::Vector{UInt8}, v::JSONValue, pretty::Bool, depth::Int)
    k = v.kind
    if k == _NULL
        _write_bytes!(out, "null")
    elseif k == _BOOL
        _write_bytes!(out, v.bool ? "true" : "false")
    elseif k == _INT
        _write_int!(out, v.int)
    elseif k == _FLOAT
        _write_float!(out, v.float)
    elseif k == _TEXT
        _write_bytes!(out, v.string)
    elseif k == _STRING
        _write_string!(out, v.string)
    elseif k == _ARRAY
        push!(out, UInt8('['))
        first = true
        for x in v.array
            first || push!(out, UInt8(','))
            first = false
            _write_newline!(out, pretty, depth + 1)
            _write_value!(out, x, pretty, depth + 1)
        end
        first || _write_newline!(out, pretty, depth)
        push!(out, UInt8(']'))
    else
        push!(out, UInt8('{'))
        first = true
        for (key, x) in v.object
            first || push!(out, UInt8(','))
            first = false
            _write_newline!(out, pretty, depth + 1)
            _write_string!(out, key)
            push!(out, UInt8(':'))
            pretty && push!(out, UInt8(' '))
            _write_value!(out, x, pretty, depth + 1)
        end
        first || _write_newline!(out, pretty, depth)
        push!(out, UInt8('}'))
    end
    return out
end

function _write_bytes!(out::Vector{UInt8}, s::String)
    for c in codeunits(s)
        push!(out, c)
    end
    return out
end

function _write_newline!(out::Vector{UInt8}, pretty::Bool, depth::Int)
    pretty || return out
    push!(out, UInt8('\n'))
    for _ in 1:(2depth)
        push!(out, UInt8(' '))
    end
    return out
end

function _write_int!(out::Vector{UInt8}, n::Int64)
    n < 0 && push!(out, UInt8('-'))
    u = n % UInt64
    return _write_digits!(out, n < 0 ? -u : u)
end
function _write_digits!(out::Vector{UInt8}, u::UInt64)
    u ≥ 10 && _write_digits!(out, u ÷ 10)
    push!(out, UInt8('0') + (u % 10) % UInt8)
    return out
end

# the shortest text that reads back as the same number, as JSON.jl writes it (Ryū)
function _write_float!(out::Vector{UInt8}, x::Float64)
    n = length(out)
    resize!(out, n + Base.Ryu.neededdigits(Float64))
    pos = Base.Ryu.writeshortest(out, n + 1, x)
    resize!(out, pos - 1)
    return out
end

const _HEX = codeunits("0123456789abcdef")

# the escapes of JSON.jl: the quote, the backslash and the control characters (DEL included);
# the other characters are written as they are, in UTF-8
function _write_string!(out::Vector{UInt8}, s::String)
    push!(out, UInt8('"'))
    for c in codeunits(s)
        if c == UInt8('"') || c == UInt8('\\')
            push!(out, UInt8('\\'), c)
        elseif c == 0x08
            push!(out, UInt8('\\'), UInt8('b'))
        elseif c == 0x0c
            push!(out, UInt8('\\'), UInt8('f'))
        elseif c == 0x0a
            push!(out, UInt8('\\'), UInt8('n'))
        elseif c == 0x0d
            push!(out, UInt8('\\'), UInt8('r'))
        elseif c == 0x09
            push!(out, UInt8('\\'), UInt8('t'))
        elseif c < 0x20 || c == 0x7f
            push!(out, UInt8('\\'), UInt8('u'), UInt8('0'), UInt8('0'),
                  _HEX[(c >> 4) + 1], _HEX[(c & 0x0f) + 1])
        else
            push!(out, c)
        end
    end
    push!(out, UInt8('"'))
    return out
end

# --- Writing a document ---

# the validation before writing (natively; in the WebAssembly build, an error)
_validate_before_writing(x) = BeerJSONTypes._jsvalidatebeforewrite(x)

# `tojson` of a generated struct, and so `writejson`, which calls it: the text is written
# from the `JSONValue` of `x` (the method of the generated runtime, for any value, goes
# through JSON.jl)
function BeerJSONTypes.tojson(x::AbstractSchemaObject; pretty::Bool = false,
                              validate::Bool = BeerJSONTypes._jsvalidatedefault())
    validate && _validate_before_writing(x)
    return json_text(_jvalue(x); pretty)
end
