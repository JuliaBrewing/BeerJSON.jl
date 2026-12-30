# Reading a document from JSON text without JSON.jl, so that it compiles to WebAssembly (see
# "WebAssembly" in `docs/src/validating.md`): the text is parsed into a `JSONValue` (the
# tree of `src/json.jl`) by a parser of its own, and the tree is read into the generated
# structs by readers generated for each struct (`generated/json_readers.jl`, by
# `gen/generate.jl`), from the same metadata of the structs as `fromdict`.
#
# The document is the same as `fromjson` reads, for the numeric types `Int64` and `Float64`:
# numbers are parsed as JSON.jl parses them (integers as `Int64`, the others with Parsers.jl,
# which JSON.jl uses), and the readers follow the rules of `_jsfrom` in the generated
# runtime (required and unknown properties, conversion of numbers, the option of a union
# chosen as there). The messages of the errors are the same in substance, but don't show
# the values that don't fit.

import Parsers

# --- Parsing ---

_jinvalid(msg::String) = throw(ArgumentError("invalid JSON: " * msg))

# the `JSONValue` of the JSON text `text` (after a byte order mark, if any, as JSON.jl)
function _jparse(text::String)
    b = codeunits(text)
    start = length(b) ≥ 3 && b[1] == 0xef && b[2] == 0xbb && b[3] == 0xbf ? 4 : 1
    v, i = _jparse_value(b, _jskip(b, start))
    _jskip(b, i) > length(b) || _jinvalid("text after the value at byte $i")
    return v
end

_jisspace(c::UInt8) = c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d
function _jskip(b, i::Int)
    while i ≤ length(b) && _jisspace(b[i])
        i += 1
    end
    return i
end

function _jexpect(b, i::Int, word::String)
    w = codeunits(word)
    i + length(w) - 1 ≤ length(b) || _jinvalid("unexpected end of the text")
    for k in eachindex(w)
        b[i + k - 1] == w[k] || _jinvalid("unexpected character at byte $(i + k - 1)")
    end
    return i + length(w)
end

function _jparse_value(b, i::Int)::Tuple{JSONValue, Int}
    i ≤ length(b) || _jinvalid("unexpected end of the text")
    c = b[i]
    if c == UInt8('{')
        return _jparse_object(b, i)
    elseif c == UInt8('[')
        return _jparse_array(b, i)
    elseif c == UInt8('"')
        s, j = _jparse_string(b, i)
        return _jstring(s), j
    elseif c == UInt8('t')
        return _jbool(true), _jexpect(b, i, "true")
    elseif c == UInt8('f')
        return _jbool(false), _jexpect(b, i, "false")
    elseif c == UInt8('n')
        return _jnull(), _jexpect(b, i, "null")
    elseif c == UInt8('-') || _jisdigit(c)
        return _jparse_number(b, i)
    end
    _jinvalid("unexpected character at byte $i")
end

function _jparse_object(b, i::Int)
    entries = Pair{String, JSONValue}[]
    i = _jskip(b, i + 1)
    i ≤ length(b) && b[i] == UInt8('}') && return _jobject(entries), i + 1
    while true
        i ≤ length(b) && b[i] == UInt8('"') || _jinvalid("expected a key at byte $i")
        k, i = _jparse_string(b, i)
        i = _jskip(b, i)
        i ≤ length(b) && b[i] == UInt8(':') || _jinvalid("expected ':' at byte $i")
        v, i = _jparse_value(b, _jskip(b, i + 1))
        push!(entries, k => v)
        i = _jskip(b, i)
        i ≤ length(b) || _jinvalid("unexpected end of the text")
        b[i] == UInt8('}') && return _jobject(entries), i + 1
        b[i] == UInt8(',') || _jinvalid("expected ',' or '}' at byte $i")
        i = _jskip(b, i + 1)
    end
end

function _jparse_array(b, i::Int)
    elements = JSONValue[]
    i = _jskip(b, i + 1)
    i ≤ length(b) && b[i] == UInt8(']') && return _jarray(elements), i + 1
    while true
        v, i = _jparse_value(b, i)
        push!(elements, v)
        i = _jskip(b, i)
        i ≤ length(b) || _jinvalid("unexpected end of the text")
        b[i] == UInt8(']') && return _jarray(elements), i + 1
        b[i] == UInt8(',') || _jinvalid("expected ',' or ']' at byte $i")
        i = _jskip(b, i + 1)
    end
end

_jisdigit(c::UInt8) = UInt8('0') ≤ c ≤ UInt8('9')

# a number: an `Int64` when it is an integer that fits, as JSON.jl reads it, and else the
# nearest `Float64`, parsed by Parsers.jl as JSON.jl does (JSON.jl reads the integers that
# don't fit in an `Int64` as `Int128` or `BigInt`, and the numbers out of the range of
# `Float64` as `BigFloat`: the same number in a field of type `Float64`, but not in an
# extra property, where these are `Float64` here)
function _jparse_number(b, i::Int)
    first = i
    integer = true
    i += b[i] == UInt8('-')
    i ≤ length(b) && _jisdigit(b[i]) || _jinvalid("invalid number at byte $first")
    if b[i] == UInt8('0')
        i += 1
        i ≤ length(b) && _jisdigit(b[i]) && _jinvalid("invalid number at byte $first")
    end
    while i ≤ length(b) && _jisdigit(b[i])
        i += 1
    end
    if i ≤ length(b) && b[i] == UInt8('.')
        integer = false
        i += 1
        i ≤ length(b) && _jisdigit(b[i]) || _jinvalid("invalid number at byte $first")
        while i ≤ length(b) && _jisdigit(b[i])
            i += 1
        end
    end
    if i ≤ length(b) && (b[i] == UInt8('e') || b[i] == UInt8('E'))
        integer = false
        i += 1
        i ≤ length(b) && (b[i] == UInt8('+') || b[i] == UInt8('-')) && (i += 1)
        i ≤ length(b) && _jisdigit(b[i]) || _jinvalid("invalid number at byte $first")
        while i ≤ length(b) && _jisdigit(b[i])
            i += 1
        end
    end
    if integer
        n = _jparse_int(b, first, i - 1)
        n === nothing || return _jint(n), i
    end
    x, code = Parsers.parsefloat(Float64, b, first, i - 1)
    return _jfloat(x), i
end

# the integer of the digits `b[first:last]` (with a sign), or `nothing` when it overflows
function _jparse_int(b, first::Int, last::Int)
    negative = b[first] == UInt8('-')
    n = Int64(0)
    for k in (first + negative):last
        d = Int64(b[k] - UInt8('0'))
        if negative
            n < (typemin(Int64) + d) ÷ 10 && return nothing
            n = 10n - d
        else
            n > (typemax(Int64) - d) ÷ 10 && return nothing
            n = 10n + d
        end
    end
    return n
end

function _jhexdigit(c::UInt8)
    UInt8('0') ≤ c ≤ UInt8('9') && return UInt32(c - UInt8('0'))
    UInt8('a') ≤ c ≤ UInt8('f') && return UInt32(c - UInt8('a') + 10)
    UInt8('A') ≤ c ≤ UInt8('F') && return UInt32(c - UInt8('A') + 10)
    _jinvalid("invalid \\u escape")
end
function _jparse_hex4(b, i::Int)
    i + 3 ≤ length(b) || _jinvalid("unexpected end of the text")
    return (_jhexdigit(b[i]) << 12) | (_jhexdigit(b[i + 1]) << 8) | (_jhexdigit(b[i + 2]) << 4) |
           _jhexdigit(b[i + 3])
end

# the UTF-8 bytes of the code point `u`
function _jpush_utf8!(out::Vector{UInt8}, u::UInt32)
    if u < 0x80
        push!(out, u % UInt8)
    elseif u < 0x800
        push!(out, (0xc0 | (u >> 6)) % UInt8, (0x80 | (u & 0x3f)) % UInt8)
    elseif u < 0x10000
        push!(out, (0xe0 | (u >> 12)) % UInt8, (0x80 | ((u >> 6) & 0x3f)) % UInt8,
              (0x80 | (u & 0x3f)) % UInt8)
    else
        push!(out, (0xf0 | (u >> 18)) % UInt8, (0x80 | ((u >> 12) & 0x3f)) % UInt8,
              (0x80 | ((u >> 6) & 0x3f)) % UInt8, (0x80 | (u & 0x3f)) % UInt8)
    end
    return out
end

function _jparse_string(b, i::Int)
    out = UInt8[]
    i += 1
    while true
        i ≤ length(b) || _jinvalid("unterminated string")
        c = b[i]
        if c == UInt8('"')
            return String(out), i + 1
        elseif c == UInt8('\\')
            i + 1 ≤ length(b) || _jinvalid("unterminated string")
            e = b[i + 1]
            i += 2
            if e == UInt8('"') || e == UInt8('\\') || e == UInt8('/')
                push!(out, e)
            elseif e == UInt8('b')
                push!(out, 0x08)
            elseif e == UInt8('f')
                push!(out, 0x0c)
            elseif e == UInt8('n')
                push!(out, 0x0a)
            elseif e == UInt8('r')
                push!(out, 0x0d)
            elseif e == UInt8('t')
                push!(out, 0x09)
            elseif e == UInt8('u')
                u = _jparse_hex4(b, i)
                i += 4
                # a surrogate pair
                if 0xd800 ≤ u < 0xdc00 && i + 5 ≤ length(b) && b[i] == UInt8('\\') &&
                   b[i + 1] == UInt8('u')
                    low = _jparse_hex4(b, i + 2)
                    if 0xdc00 ≤ low < 0xe000
                        u = 0x10000 + ((u - 0xd800) << 10) + (low - 0xdc00)
                        i += 6
                    end
                end
                _jpush_utf8!(out, u)
            else
                _jinvalid("invalid escape at byte $(i - 1)")
            end
        elseif c < 0x20
            _jinvalid("control character in a string at byte $i")
        else
            push!(out, c)
            i += 1
        end
    end
end

# --- Reading the tree into the structs ---
#
# `_jread(X, w, c)` is the value of type `X` of the `JSONValue` `w`, or `nothing` when `w`
# doesn't fit `X`, with the reason in `c.msg`: no exception is thrown nor caught, so that
# the options of a union are tried as in WebAssembly. The structs have a method each, in
# `generated/json_readers.jl`, and `_jmismatch(S, w)`, the quick check of an object against
# the struct `S` (`_jsmismatch` in the generated runtime).

mutable struct _JContext
    msg::String
end

# `@_jnew S(x...)`: the struct `S` with the values `x` of its fields, in their order, which
# have the types of the fields (`new`, without its constructor, which would only convert
# them)
macro _jnew(S, args...)
    return Expr(:new, esc(S), map(esc, args)...)
end

_jfail(c::_JContext, msg::String) = (c.msg = msg; nothing)

# what a JSON value is, for the messages
function _jkind(w::JSONValue)
    k = w.kind
    return k == _NULL ? "null" : k == _BOOL ? "a boolean" : k == _INT || k == _FLOAT ? "a number" :
           k == _STRING ? "a string" : k == _ARRAY ? "an array" : "an object"
end

# the index of the property `key` in the object `w` (the last one, as JSON.jl keeps the last
# value of a repeated key), or 0
function _jfind(w::JSONValue, key::String)
    o = w.object
    for i in length(o):-1:1
        o[i].first == key && return i
    end
    return 0
end

_jread(::Type{String}, w::JSONValue, c::_JContext) =
    w.kind == _STRING ? w.string : _jfail(c, "expected a string, got " * _jkind(w))
_jread(::Type{Bool}, w::JSONValue, c::_JContext) =
    w.kind == _BOOL ? w.bool : _jfail(c, "expected a boolean, got " * _jkind(w))
function _jread(::Type{Int64}, w::JSONValue, c::_JContext)
    w.kind == _INT && return w.int
    if w.kind == _FLOAT
        x = w.float
        isinteger(x) || return _jfail(c, "expected an integer, got a number with a fraction")
        -9.223372036854775808e18 ≤ x < 9.223372036854775808e18 ||
            return _jfail(c, "an integer is out of the range of `Int64`")
        return Int64(x)
    end
    return _jfail(c, "expected an integer, got " * _jkind(w))
end
function _jread(::Type{Float64}, w::JSONValue, c::_JContext)
    w.kind == _FLOAT && return w.float
    w.kind == _INT && return Float64(w.int)
    return _jfail(c, "expected a number, got " * _jkind(w))
end
# (the other numeric types are read by `fromjson`)
_jread(::Type{N}, w::JSONValue, c::_JContext) where {N <: Real} =
    throw(ArgumentError("`fromjsontext` reads documents with the numeric types `Int64` and " *
                        "`Float64`; use `fromjson` for `$N`"))

_jread(::Type{E}, w::JSONValue, c::_JContext) where {E <: AbstractSchemaEnum} =
    w.kind == _STRING ? E(w.string) : _jfail(c, "expected a string, got " * _jkind(w))

function _jread(::Type{Vector{S}}, w::JSONValue, c::_JContext) where {S}
    w.kind == _ARRAY || return _jfail(c, "expected an array, got " * _jkind(w))
    out = Vector{S}(undef, length(w.array))
    for i in eachindex(w.array)
        r = _jread(S, w.array[i], c)
        r === nothing && return nothing
        out[i] = r
    end
    return out
end

# whether the value `w` is one of the values of the enumeration `E`
function _jenumok(::Type{E}, w::JSONValue) where {E <: AbstractSchemaEnum}
    w.kind == _STRING || return false
    for s in BeerJSONTypes._enumvalues(E)
        s == w.string && return true
    end
    return false
end

# a field holding one of several structs: the first option that fits, after the quick
# check of each, as `_jsfromunion` chooses it
function _jread_either(::Type{A}, a::String, ::Type{B}, b::String, w::JSONValue,
                       c::_JContext, name::String) where {A, B}
    msgs = ""
    r1 = _jtry(A, a, w, c)
    r1 === nothing || return r1
    msgs *= c.msg
    r2 = _jtry(B, b, w, c)
    r2 === nothing || return r2
    msgs *= c.msg
    return _jfail(c, "value does not match any of the options of `" * name * "`:" * msgs)
end
function _jread_either(::Type{A}, a::String, ::Type{B}, b::String, ::Type{C}, cc::String,
                       w::JSONValue, c::_JContext, name::String) where {A, B, C}
    msgs = ""
    r1 = _jtry(A, a, w, c)
    r1 === nothing || return r1
    msgs *= c.msg
    r2 = _jtry(B, b, w, c)
    r2 === nothing || return r2
    msgs *= c.msg
    r3 = _jtry(C, cc, w, c)
    r3 === nothing || return r3
    msgs *= c.msg
    return _jfail(c, "value does not match any of the options of `" * name * "`:" * msgs)
end

# an option of a union; on failure, `c.msg` is its line of the message
function _jtry(::Type{A}, a::String, w::JSONValue, c::_JContext) where {A}
    if w.kind == _OBJECT
        m = _jmismatch(A, w)
        m === nothing || return _jfail(c, "\n  `" * a * "`: " * m)
    end
    r = _jread(A, w, c)
    r === nothing && return _jfail(c, "\n  `" * a * "`: " * c.msg)
    return r
end

# The value of an extra property, as JSON.jl parses it: `JSON.Object`s, `Vector{Any}`,
# strings, numbers, booleans and `nothing`.
function _jplain(w::JSONValue)::Any
    k = w.kind
    k == _NULL && return nothing
    k == _BOOL && return w.bool
    k == _INT && return w.int
    k == _FLOAT && return w.float
    k == _STRING && return w.string
    if k == _ARRAY
        a = Vector{Any}(undef, length(w.array))
        for i in eachindex(w.array)
            a[i] = _jplain(w.array[i])
        end
        return a
    end
    return _jplain_object(w)
end
function _jplain_object(w::JSONValue)
    o = JSON.Object{String, Any}()
    for (k, x) in w.object
        o[k] = _jplain(x)
    end
    return o
end

# --- Reading a document ---

"""
    fromjsontext(T, text::AbstractString)

Read the JSON text `text` into a value of the generated struct `T`, as
[`fromjson`](@ref) does, without JSON.jl: this compiles to WebAssembly (see "WebAssembly" in
the page "Validating and writing"). The numbers are read as `Int64` and `Float64`: a type
without its numeric types, such as `BeerJSONParser`, is read as `BeerJSONParser{Int64,
Float64}`, and other numeric types are read by `fromjson`.

```julia
doc = fromjsontext(BeerJSONParser, text)
doc == fromjson(BeerJSONParser, text)    # true
```

Throws a `SchemaValidationError` when the document doesn't fit the types, and an
`ArgumentError` when the text is not JSON.
"""
function fromjsontext(::Type{S}, text::AbstractString) where {S <: AbstractSchemaObject}
    D = _jdefaulttypes(S)
    c = _JContext("")
    r = _jread(D, _jparse(String(text)), c)
    r === nothing && throw(BeerJSONTypes.SchemaValidationError(c.msg))
    return r
end

_jdefaulttypes(::Type{S}) where {S} = S isa UnionAll ? S{Int64, Float64} : S
