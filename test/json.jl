# Writing without JSON.jl (src/json.jl and the generated writers): the text is the one
# JSON.jl writes for `todict(x)`, byte for byte

# the text JSON.jl writes for `x`, as `tojson` did before
reference(x; pretty = false) = JSON.json(todict(x); pretty)

@testset "Writing as JSON.jl, byte for byte" begin
    @testset "Samples" begin
        for T in (BeerJSONParser, BeerJSONParser{BigInt, BigFloat}), file in SAMPLE_FILES
            doc = readjson(T, file)
            for pretty in (false, true)
                @test tojson(doc; pretty) == reference(doc; pretty)
            end
            out = joinpath(mktempdir(), "copy.json")
            writejson(out, doc)
            @test read(out, String) == reference(doc; pretty = true) * "\n"
            @test readjson(T, out) == doc
        end
    end

    @testset "Numbers" begin
        for x in (0.0, -0.0, 1.0, -3.0, 2.0^52, 2.0^53, -2.0^53, 2.0^60, 1.0e22, 1.0e-7, 0.1 + 0.2,
                  1 / 3, 123456789.123, 5.0e-324, floatmax(Float64), -1.5)
            v = VolumeType(unit = "l", value = x)
            @test tojson(v) == reference(v)
        end
        for x in (NaN, Inf, -Inf)
            @test_throws ArgumentError tojson(VolumeType(unit = "l", value = x); validate = false)
        end
        # integers (the `I` fields), and numbers of other types
        step = TimingType(step = typemin(Int64), time = (unit = "min", value = 60))
        @test tojson(step) == reference(step)
        for (I, T) in ((Int32, Float32), (Int128, BigFloat), (BigInt, Rational{BigInt}))
            t = TimingType{I, T}(step = 3, time = (unit = "min", value = 60))
            @test tojson(t) == reference(t)
            for x in (20, 1 // 3, -2.5)
                v = VolumeType{I, T}(unit = "l", value = x)
                @test tojson(v; pretty = true) == reference(v; pretty = true)
            end
        end
    end

    @testset "Strings" begin
        s = String([Char(c) for c in 0:0x7f]) * "é ☃ 🍺 \u2028 / \\ \""
        r = RecipeType(name = s, type = "all grain", author = s, batch_size = (unit = "l", value = 20),
                       efficiency = (brewhouse = (unit = "%", value = 72),),
                       ingredients = (fermentable_additions = [],))
        @test tojson(r; validate = false) == reference(r)
        @test tojson(r; pretty = true, validate = false) == reference(r; pretty = true)
    end

    @testset "Extra properties" begin
        doc = readjson(BeerJSONParser, joinpath(SAMPLES, "real", "SourMash.json"))
        recipe = only(doc.beerjson.recipes)
        f = first(recipe.ingredients.fermentable_additions)
        nested = JSON.parse("""{"b": [1, 2.5, null, {"c": "x"}], "a": {}, "e": []}""")
        extras = [
            Dict{String, Any}("s" => "a\nb", "i" => 42, "f" => 0.5, "w" => 3.0, "t" => true,
                              "n" => nothing, "v" => Any[1, "two", Any[]], "o" => Dict{String, Any}("k" => -1)),
            # values as JSON.jl reads them, and of other types
            Dict{String, Any}("json" => nested, "big" => big"0.1", "int32" => Int32(7),
                              "sym" => :name, "sub" => SubString("abc", 2), "tuple" => (1, "x"),
                              "dict" => Dict("x" => 1.0), "vector" => [1.5, 2.0]),
            # generated values
            Dict{String, Any}("volume" => VolumeType(unit = "l", value = 2), "unit" => VolumeUnitType("l"),
                              "volumes" => [VolumeType(unit = "ml", value = 0.5)]),
            # an extra property with the name of a field replaces its value, as in `todict`
            Dict{String, Any}("name" => "renamed"),
        ]
        for extra in extras
            g = setfields(f; _extra = extra)
            @test tojson(g) == reference(g)
            @test tojson(g; pretty = true) == reference(g; pretty = true)
        end
        # extra properties read from a file
        json = JSON.parse(read(joinpath(SAMPLES, "real", "SourMash.json"), String))
        json["beerjson"]["recipes"][1]["ingredients"]["fermentable_additions"][1]["x_unknown"] =
            JSON.parse("""{"z": [1, {"y": 2.25}], "a": null, "w": 2.0}""")
        withextra = fromjson(BeerJSONParser, JSON.json(json))
        @test !isempty(first(only(withextra.beerjson.recipes).ingredients.fermentable_additions)._extra)
        @test tojson(withextra; pretty = true) == reference(withextra; pretty = true)
    end

    @testset "A writer for each struct" begin
        M = BeerJSON.BeerJSONTypes
        # (without the names made by the compiler, such as `#625#val`)
        structs = [getfield(M, n) for n in names(M; all = true) if !startswith(string(n), "#") &&
                   isdefined(M, n) && (t = getfield(M, n); t isa UnionAll && t <: M.AbstractSchemaObject)]
        @test length(structs) == 60
        for S in structs
            m = which(BeerJSON._jvalue, Tuple{S{Int64, Float64}})
            @test m.sig <: Tuple{typeof(BeerJSON._jvalue), S}
            @test endswith(string(m.file), "json_writers.jl")
        end
        doc = readjson(BeerJSONParser, joinpath(SAMPLES, "generic", "recipes.json"))
        @test (@inferred BeerJSON._jvalue(doc)) isa BeerJSON.JSONValue
    end
end
