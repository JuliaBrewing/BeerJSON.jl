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

Writing a document compiles to WebAssembly with
[WasmTarget.jl](https://github.com/GroupTherapyOrg/WasmTarget.jl), so that brewing software
running in the browser can save its documents as BeerJSON:

```julia
text = tojson(doc; pretty = true, validate = false)
```

The text is written without JSON.jl: the document is turned into a tree of a single concrete
type by a writer generated for each struct (in `src/generated/json_writers.jl`, by
`gen/generate.jl`), which reads its fields one by one, and the tree is written by a serializer
of its own. It is the same text, byte for byte, that JSON.jl writes for `todict(doc)`, and
`tojson` and `writejson` use it natively too.

What stays native, and on JSON.jl:

- reading (`readjson`, `fromjson`, `fromdict`), validation (`validate`, `violations`,
  `isvalid`, and so the default `validate = true` of `tojson` and `writejson`), and `todict`;
- numbers of other types than `Int64` and `Float64` (`BeerJSONParser{BigInt, BigFloat}`, ...),
  whose text JSON.jl writes;
- extra properties (the properties that the schema doesn't describe, kept in the field
  `_extra` of some types) with values other than `nothing`, booleans, `Int64`, `Float64`,
  strings, and `Vector{Any}` and `Dict{String, Any}` of those, such as the objects read by
  JSON.jl;
- `tojson` of values that are not generated structs, such as vectors of them.

With WasmTarget.jl loaded, the extension `BeerJSONWasmTargetExt` turns these, on the path of
`tojson`, into errors of the WebAssembly build (validation into "write with
`validate = false`"); natively nothing changes.

The keyword constructors of the 15 types with extra properties don't compile to WebAssembly
yet, as they copy the extra properties through values of type `Any`: `FermentableAdditionType`,
`HopAdditionType`, `CultureAdditionType`, `MiscellaneousAdditionType`, `WaterAdditionType`,
`FermentableType`, `VarietyInformation`, `CultureInformation`, `MiscellaneousType`,
`WaterBase`, `OilContentType`, `StyleType`, `RecipeStyleType`, `IBUEstimateType` and
`EquipmentItemType`. The folder `wasm/` of the repository
compiles documents written with `tojson`, runs them in Node and compares them with native
Julia (see `wasm/README.md`).

## Formats

Strings with a `format` in the schema, such as dates, are checked too. JSON Schema treats
`format` as an annotation by default, so these checks can be turned off with
`check_formats!(false)` (and back on with `check_formats!(true)`).
