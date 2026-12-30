# Regenerate the Julia types of BeerJSON 1.0.1 in `src/generated/` from the schemas in
# `schemas/`, with JSONSchema2Types.jl. Run it from the root of the repository with
#
#     julia --project=gen -e 'using Pkg; Pkg.instantiate()'
#     julia --project=gen gen/generate.jl
#
# The generated code is committed, so that users of BeerJSON.jl don't need
# JSONSchema2Types. Never edit it by hand: change the options here and regenerate.
# `gen/Project.toml` pins the version of JSONSchema2Types used.

using JSONSchema2Types

const ROOT = dirname(@__DIR__)

Base.include(@__MODULE__, joinpath(@__DIR__, "json_writers.jl"))
Base.include(@__MODULE__, joinpath(@__DIR__, "json_readers.jl"))

"""
    generate_beerjson(output = joinpath(ROOT, "src", "generated"))

Generate the module `BeerJSONTypes` into the directory `output`, one file per schema file,
with the checks of the schema in the separate file `validation.jl`, and the writers and
readers of its structs as JSON values in `json_writers.jl` and `json_readers.jl` (see
`gen/json_writers.jl` and `gen/json_readers.jl`), which `BeerJSON.jl` includes. Returns the
path of the main file of the module.
"""
function generate_beerjson(output = joinpath(ROOT, "src", "generated"))
    isdir(output) && rm(output; recursive = true)
    main = generate_module(joinpath(ROOT, "schemas", "beer.json"), output;
        # the module of the package is `BeerJSON`, so the root type can't be named so
        root_name = "BeerJSONParser",
        # the content of the `beerjson` property, otherwise named `BeerJSONParserBeerjson`
        type_names = Dict("#/properties/beerjson" => "BeerJSONContent"),
        module_name = "BeerJSONTypes",
        split = true,
        validation = :separate)
    generate_json_writers(output)
    generate_json_readers(output)
    return main
end

if abspath(PROGRAM_FILE) == @__FILE__
    println(generate_beerjson())
end
