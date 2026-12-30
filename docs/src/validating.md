# Validating and writing

The constructors of the types only convert the values to the types of their fields. They
enforce the structure of the schema (the types of the properties, the required properties,
the enumeration types), but not its constraints, such as the values allowed for an
enumeration, or the minimum number of steps of a mash. This keeps them cheap, which matters
for brewing software that converts its own working types to these.

The checks of the constraints are done by `validate`, `violations` and `isvalid`, and before
writing.

```@example validating
using BeerJSON

file = joinpath(pkgdir(BeerJSON), "test", "samples", "converted", "Kolsh.json")
doc = readjson(BeerJSONParser, file)
isvalid(doc)
```

A unit that is not one of BeerJSON is accepted by the constructor...

```@example validating
v = VolumeType(unit = "litre", value = 20)
```

...but it is not valid:

```@example validating
isvalid(v)
```

```@example validating
foreach(println, violations(v))
```

`violations` lists the problems found in a value and in the values nested in it, with their
locations:

```@example validating
recipe = only(doc.beerjson.recipes)
bad = setfields(doc; beerjson = setfields(doc.beerjson;
    recipes = [setfields(recipe; batch_size = v)]))
foreach(println, violations(bad))
```

`validate(x)` returns `x` if it is valid, and else throws a `SchemaValidationError` listing
the problems:

```@example validating
try
    validate(bad)
catch e
    showerror(stdout, e)
end
```

## Writing

`writejson(file, x)` and `tojson(x)` validate before writing, so invalid documents are not
written:

```@example validating
try
    tojson(bad)
catch e
    showerror(stdout, e)
end
```

Valid documents are written with the same content as they were read:

```@example validating
using JSON

JSON.parse(tojson(doc)) == JSON.parse(read(file, String))
```

```julia
writejson("Kolsh-copy.json", doc)
```

The validation can be skipped with `validate = false`, as in `tojson(bad; validate = false)`.

Reading is not validated, as it would slow it down: use `validate(readjson(BeerJSONParser, file))`
for that.

## WebAssembly

Reading a document from text and writing one compile to WebAssembly with
[WasmTarget.jl](https://github.com/GroupTherapyOrg/WasmTarget.jl), so that brewing software
running in the browser can open and save BeerJSON files, given and taken as text by the page:

```julia
doc = fromjsontext(BeerJSONParser, text)
text = tojson(doc; pretty = true, validate = false)
```

`fromjsontext` reads the document that `fromjson` reads, with the numeric types `Int64` and
`Float64` (`BeerJSONParser{Int64, Float64}`), without JSON.jl: the text is parsed into a tree
of a single concrete type (numbers as JSON.jl parses them, with Parsers.jl), and the tree is
read by a reader generated for each struct (in `src/generated/json_readers.jl`, by
`gen/generate.jl`, from the same description of the structs as `fromdict`), which reads the
properties one by one into the types of the fields. It follows the rules of `fromjson`:
required and unknown properties, numbers converted to the types of the fields, the option of
a union chosen in the same order, extra properties kept as `JSON.Object`s (in the order of
the text), and the values of enumerations not checked until validation. The messages of its
errors say the same, without the values that don't fit. Natively, it gives the same document
as `fromjson`, which is still the way to read with other numeric types.

The text is written without JSON.jl: the document is turned into a tree of a single concrete
type by a writer generated for each struct (in `src/generated/json_writers.jl`, by
`gen/generate.jl`), which reads its fields one by one, and the tree is written by a serializer
of its own. It is the same text, byte for byte, that JSON.jl writes for `todict(doc)`, and
`tojson` and `writejson` use it natively too.

What stays native, and on JSON.jl:

- reading with `readjson`, `fromjson` and `fromdict` (`fromjsontext` reads in WebAssembly),
  validation (`validate`, `violations`,
  `isvalid`, and so the default `validate = true` of `tojson` and `writejson`), and `todict`;
- numbers of other types than `Int64` and `Float64` (`BeerJSONParser{BigInt, BigFloat}`, ...),
  whose text JSON.jl writes;
- extra properties (the properties that the schema doesn't describe, kept in the field
  `_extra` of some types) with values other than `nothing`, booleans, `Int64`, `Float64`,
  strings, and `Vector{Any}`, `Dict{String, Any}` and `JSON.Object{String, Any}` of those
  (which are the values read from text);
- `tojson` of values that are not generated structs, such as vectors of them.

With WasmTarget.jl loaded, the extension `BeerJSONWasmTargetExt` turns these, on the path of
`tojson`, into errors of the WebAssembly build (validation into "write with
`validate = false`"); natively nothing changes.

Documents can be built in WebAssembly too, with the keyword constructors of the types given
values of the types of their fields, such as `VolumeType{Int64, Float64}(unit =
VolumeUnitType("l"), value = 20.0)`. The folder `wasm/` of the repository builds documents
so and writes them with `tojson`, reads the sample documents with `fromjsontext`, runs them
in Node and compares them with native Julia (see `wasm/README.md`).

## Formats

Strings with a `format` in the schema, such as dates, are checked too. JSON Schema treats
`format` as an annotation by default, so these checks can be turned off with
`check_formats!(false)` (and back on with `check_formats!(true)`).
